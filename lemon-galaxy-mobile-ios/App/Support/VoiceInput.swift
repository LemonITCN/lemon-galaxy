import Foundation
import AVFoundation
import Speech

/// 悬浮输入的语音识别：全部在本机识别，不经过 LemonGalaxy 服务器、不调任何收费云接口。
///   iOS 26 起：系统 SpeechAnalyzer + DictationTranscriber（系统键盘听写用的同一套本机模型，自带标点）；
///              语言模型第一次用时由系统从苹果下载，之后离线可用。
///   iOS 16～25：SFSpeechRecognizer，设备支持本机识别时强制本机（requiresOnDeviceRecognition），
///              不支持的老设备才由系统走苹果的识别服务（同样不收费）。
/// 用法：按下 begin()（立刻开始录音，识别器准备好之前的声音先攒着），松手 finish() 拿到整段文字，上滑 cancel()。
@MainActor
final class VoiceInput: ObservableObject {
    static let shared = VoiceInput()

    enum Phase: Equatable { case idle, listening, finishing }

    enum Failure: LocalizedError {
        case micDenied, speechDenied, unsupported, audio(String), recognizer(String)
        var errorDescription: String? {
            switch self {
            case .micDenied: return "mic"
            case .speechDenied: return "speech"
            case .unsupported: return "unsupported"
            case .audio(let m), .recognizer(let m): return m
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    /// 已经定下来的文字
    @Published private(set) var finalized = ""
    /// 还在变的尾巴（说话过程中的猜测）
    @Published private(set) var volatile = ""
    /// 输入音量 0～1（界面画声波）
    @Published private(set) var level: Float = 0
    /// 正在下载 / 准备系统语音模型（第一次用）
    @Published private(set) var preparingModel = false

    var text: String { finalized + volatile }

    private let engine = AVAudioEngine()
    private var backend: VoiceBackend?
    /// 识别器准备好之前录到的声音
    private let feeder = BufferFeeder()
    private var startTask: Task<Void, Never>?
    private var startError: Error?
    private var preparedLocaleId: String?

    /// 识别用的语言：跟系统首选语言（中文用户就是中文；中文模型也认得夹杂的常见英文）
    static var locale: Locale {
        Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
    }

    // MARK: 准备

    /// 显示悬浮输入时预先装好语音模型，第一次按住说话不用等
    func prepare() async {
        let loc = Self.locale
        guard preparedLocaleId != loc.identifier else { return }
        if #available(iOS 26, *) {
            do {
                try await DictationBackend.installAssets(locale: loc) { [weak self] busy in
                    Task { @MainActor in self?.preparingModel = busy }
                }
                preparedLocaleId = loc.identifier
            } catch {
                // 预热失败不提示，按下说话时再报
            }
        } else {
            preparedLocaleId = loc.identifier
        }
    }

    // MARK: 按住说话

    /// 按下：立刻进入「正在听」（界面马上有反应），权限、音频会话、录音和识别器都在后台接着准备；
    /// 准备好之前录到的声音先攒着，不会丢开头。失败（没权限、不支持）时回到空闲并回调 onFailure。
    func begin(onFailure: @escaping @MainActor (Error) -> Void) {
        guard phase == .idle else { return }
        finalized = ""
        volatile = ""
        startError = nil
        feeder.reset()
        phase = .listening
        let loc = Self.locale
        let feeder = self.feeder
        startTask = Task { [weak self] in
            do {
                try await Self.ensureMic()
                if #unavailable(iOS 26) { try await Self.requestSpeech() }
                // 准备期间（比如弹权限询问时）已经松手或取消：不再开录音
                guard let self, self.phase == .listening else { return }
                try self.startAudio()
                let b = try await Self.makeBackend(locale: loc) { [weak self] fin, vol in
                    Task { @MainActor in
                        guard let self else { return }
                        self.finalized = fin
                        self.volatile = vol
                    }
                } preparing: { [weak self] busy in
                    Task { @MainActor in self?.preparingModel = busy }
                }
                self.backend = b
                feeder.attach(b)
            } catch {
                guard let self else { return }
                self.startError = error
                if self.phase == .listening {
                    self.stopAudio()
                    self.reset()
                    onFailure(error)
                }
            }
        }
    }

    /// 松手：停止录音，等识别器把最后一段定下来，返回整段文字（去掉首尾空白）
    func finish() async throws -> String {
        guard phase == .listening else { return "" }
        phase = .finishing
        stopAudio()
        await startTask?.value
        defer { reset() }
        if let e = startError { throw e }
        guard let backend else { return "" }
        let (fin, vol) = await backend.finish()
        let all = (fin + vol).trimmingCharacters(in: .whitespacesAndNewlines)
        return all
    }

    /// 上滑取消：丢掉这段
    func cancel() {
        guard phase != .idle else { return }
        stopAudio()
        let task = startTask
        Task { [weak self] in
            await task?.value
            await MainActor.run {
                self?.backend?.cancel()
                self?.reset()
            }
        }
        phase = .finishing
    }

    private func reset() {
        backend = nil
        startTask = nil
        feeder.reset()
        phase = .idle
        level = 0
        finalized = ""
        volatile = ""
    }

    // MARK: 录音

    private func startAudio() throws {
        do {
            try RemoteAudioSession.beginRecording()
            let input = engine.inputNode
            let fmt = input.outputFormat(forBus: 0)
            guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw Failure.audio("no input") }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: fmt, block: Self.tapBlock(feeder: feeder) { [weak self] lv in
                Task { @MainActor in self?.level = lv }
            })
            engine.prepare()
            try engine.start()
        } catch let e as Failure {
            RemoteAudioSession.endRecording()
            throw e
        } catch {
            RemoteAudioSession.endRecording()
            throw Failure.audio(error.localizedDescription)
        }
    }

    private func stopAudio() {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        RemoteAudioSession.endRecording()
        level = 0
    }

    /// 录音回调在音频线程上跑：在非隔离的地方生成，免得闭包继承主线程隔离、运行时断言崩溃
    nonisolated private static func tapBlock(feeder: BufferFeeder, level: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        { buf, _ in
            feeder.push(buf)
            level(rms(buf))
        }
    }

    nonisolated private static func rms(_ b: AVAudioPCMBuffer) -> Float {
        guard let ch = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        let n = Int(b.frameLength)
        for i in 0..<n { sum += ch[i] * ch[i] }
        let db = 20 * log10(max(sqrt(sum / Float(n)), 1e-6))
        // -50 dB 以下当安静，-10 dB 以上当满
        return min(max((db + 50) / 40, 0), 1)
    }

    // MARK: 权限

    /// 已经允许时不走异步询问（省掉一次线程往返，按下即录）
    static func ensureMic() async throws {
        if #available(iOS 17, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return
            case .denied: throw Failure.micDenied
            default: break
            }
        } else {
            switch AVAudioSession.sharedInstance().recordPermission {
            case .granted: return
            case .denied: throw Failure.micDenied
            default: break
            }
        }
        try await requestMic()
    }

    static func requestMic() async throws {
        let ok: Bool
        if #available(iOS 17, *) {
            ok = await AVAudioApplication.requestRecordPermission()
        } else {
            ok = await withCheckedContinuation { c in
                AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
            }
        }
        if !ok { throw Failure.micDenied }
    }

    static func requestSpeech() async throws {
        let s: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        if s != .authorized { throw Failure.speechDenied }
    }

    // MARK: 识别器

    nonisolated private static func makeBackend(locale: Locale,
                                                onUpdate: @escaping @Sendable (String, String) -> Void,
                                                preparing: @escaping @Sendable (Bool) -> Void) async throws -> VoiceBackend {
        if #available(iOS 26, *) {
            return try await DictationBackend.make(locale: locale, onUpdate: onUpdate, preparing: preparing)
        }
        return try LegacyBackend(locale: locale, onUpdate: onUpdate)
    }
}

/// 一种识别器：喂声音、结束拿结果、取消
protocol VoiceBackend: AnyObject, Sendable {
    /// 在录音线程上调用
    func append(_ buffer: AVAudioPCMBuffer)
    /// 声音结束，等最后结果：（定下来的，还在变的）
    func finish() async -> (String, String)
    func cancel()
}

/// 录音线程与识别器之间：识别器还没建好时先攒着，建好后按顺序补发
final class BufferFeeder: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [AVAudioPCMBuffer] = []
    private var target: VoiceBackend?

    func push(_ b: AVAudioPCMBuffer) {
        // tap 给的缓冲区会被复用，要拷一份
        guard let copy = b.copy() as? AVAudioPCMBuffer else { return }
        lock.lock()
        if let t = target {
            lock.unlock()
            t.append(copy)
            return
        }
        // 最多攒约 30 秒（48 kHz、2048 帧一块）
        if pending.count < 700 { pending.append(copy) }
        lock.unlock()
    }

    func attach(_ t: VoiceBackend) {
        lock.lock()
        let backlog = pending
        pending.removeAll()
        target = t
        // 补发时持锁，保证新来的声音排在后面
        for b in backlog { t.append(b) }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        pending.removeAll()
        target = nil
        lock.unlock()
    }
}

/// 把录音格式转成识别器要的格式（采样率 / 声道 / 位深）
final class PcmConverter {
    let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(output: AVAudioFormat) { self.output = output }

    func convert(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if b.format == output { return b }
        if converter == nil || converter?.inputFormat != b.format {
            converter = AVAudioConverter(from: b.format, to: output)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = output.sampleRate / b.format.sampleRate
        let cap = AVAudioFrameCount((Double(b.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        let st = converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return b
        }
        if st == .error || out.frameLength == 0 { return nil }
        return out
    }
}

// MARK: - iOS 26+：SpeechAnalyzer + DictationTranscriber

@available(iOS 26, *)
final class DictationBackend: VoiceBackend, @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let converter: PcmConverter
    private var results: Task<(String, String), Never>?
    private let lock = NSLock()
    private var ended = false

    private init(analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat) {
        self.analyzer = analyzer
        self.input = input
        self.converter = PcmConverter(output: format)
    }

    static func transcriber(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                             reportingOptions: [.volatileResults], attributeOptions: [])
    }

    static func supported(_ locale: Locale) async throws -> Locale {
        if let l = await DictationTranscriber.supportedLocale(equivalentTo: locale) { return l }
        // 首选语言不支持时退回简体中文
        if let l = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN")) { return l }
        throw VoiceInput.Failure.unsupported
    }

    /// 装系统语音模型（已装好时直接返回）
    static func installAssets(locale: Locale, preparing: @escaping @Sendable (Bool) -> Void) async throws {
        let loc = try await supported(locale)
        let t = transcriber(loc)
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            preparing(true)
            defer { preparing(false) }
            try await req.downloadAndInstall()
        }
    }

    static func make(locale: Locale,
                     onUpdate: @escaping @Sendable (String, String) -> Void,
                     preparing: @escaping @Sendable (Bool) -> Void) async throws -> DictationBackend {
        let loc = try await supported(locale)
        let t = transcriber(loc)
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            preparing(true)
            defer { preparing(false) }
            try await req.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
            throw VoiceInput.Failure.unsupported
        }
        let analyzer = SpeechAnalyzer(modules: [t])
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        let b = DictationBackend(analyzer: analyzer, input: cont, format: format)
        b.results = Task {
            var fin = ""
            var vol = ""
            do {
                for try await r in t.results {
                    let s = String(r.text.characters)
                    if r.isFinal {
                        fin += s
                        vol = ""
                    } else {
                        vol = s
                    }
                    onUpdate(fin, vol)
                }
            } catch {}
            return (fin, vol)
        }
        try await analyzer.prepareToAnalyze(in: format)
        try await analyzer.start(inputSequence: stream)
        return b
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !ended, let out = converter.convert(buffer) else { return }
        input.yield(AnalyzerInput(buffer: out))
    }

    private func end() {
        lock.lock()
        ended = true
        lock.unlock()
        input.finish()
    }

    func finish() async -> (String, String) {
        end()
        // 最多等 5 秒，识别器卡住也不让界面一直转圈
        let analyzer = self.analyzer
        let fin = Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await analyzer.cancelAndFinishNow()
        }
        _ = await fin.value
        timeout.cancel()
        return await results?.value ?? ("", "")
    }

    func cancel() {
        end()
        let analyzer = self.analyzer
        Task { await analyzer.cancelAndFinishNow() }
        results?.cancel()
    }
}

// MARK: - iOS 16～25：SFSpeechRecognizer

final class LegacyBackend: VoiceBackend, @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var latest = ""
    private var done: CheckedContinuation<Void, Never>?
    private var isDone = false

    init(locale: Locale, onUpdate: @escaping @Sendable (String, String) -> Void) throws {
        guard let r = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              r.isAvailable else { throw VoiceInput.Failure.unsupported }
        recognizer = r
        request.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        task = r.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let s = result.bestTranscription.formattedString
                self.lock.lock()
                self.latest = s
                self.lock.unlock()
                if result.isFinal { onUpdate(s, "") } else { onUpdate("", s) }
            }
            if error != nil || result?.isFinal == true { self.markDone() }
        }
    }

    private func markDone() {
        lock.lock()
        isDone = true
        let c = done
        done = nil
        lock.unlock()
        c?.resume()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }

    func finish() async -> (String, String) {
        request.endAudio()
        let timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            self?.markDone()
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waitDone(c)
        }
        timeout.cancel()
        return (readLatest(), "")
    }

    private func waitDone(_ c: CheckedContinuation<Void, Never>) {
        lock.lock()
        if isDone {
            lock.unlock()
            c.resume()
        } else {
            done = c
            lock.unlock()
        }
    }

    private func readLatest() -> String {
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    func cancel() {
        task?.cancel()
        markDone()
    }
}
