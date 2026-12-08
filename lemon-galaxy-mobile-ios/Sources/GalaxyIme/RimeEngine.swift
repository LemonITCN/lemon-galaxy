// 中文输入引擎：librime（中州韵）的 Swift 封装。
//
// 方案与预编好的词库在本模块资源 Rime/（scripts/gen-rime-data.py 生成）：
//   lemon_pinyin 全拼 · lemon_t9 九宫格 · lemon_dp_* 六种双拼
// 用户词频（选过的词往前排）写在 Application Support/LemonGalaxy/Rime。
// librime 不是线程安全的：所有调用都在同一个串行队列里（RimeEngine.queue），界面拿结果回主线程。
import Foundation
import Librime

/// 一次按键后的输入状态
public struct ImeState: Equatable, Sendable {
    /// 正在输入的编码（已分好音节，如「ni hao」；九宫格是数字）
    public var preedit: String = ""
    /// 候选词（从第一个起，最多取 limit 个）
    public var candidates: [String] = []
    /// 候选后面的注释（九宫格时是拼音）
    public var comments: [String] = []
    /// 这次按键上屏的文字（没有为空）
    public var commit: String = ""
    public var composing: Bool { !preedit.isEmpty }
    public init() {}
}

/// Rime 方案
public enum RimeSchema: String, CaseIterable, Sendable {
    case pinyin = "lemon_pinyin"
    case t9 = "lemon_t9"
    case ziranma = "lemon_dp_ziranma"
    case flypy = "lemon_dp_flypy"
    case mspy = "lemon_dp_mspy"
    case sogou = "lemon_dp_sogou"
    case abc = "lemon_dp_abc"
    case pyjj = "lemon_dp_pyjj"

    /// 双拼布局（设置里选）
    public static let doublePinyin: [RimeSchema] = [.ziranma, .flypy, .mspy, .sogou, .abc, .pyjj]
}

/// X11 键码（Rime 用的）
public enum RimeKey {
    public static let backspace: Int32 = 0xff08
    public static let enter: Int32 = 0xff0d
    public static let escape: Int32 = 0xff1b
    public static let left: Int32 = 0xff51
    public static let right: Int32 = 0xff53
    public static let pageUp: Int32 = 0xff55
    public static let pageDown: Int32 = 0xff56
    public static let space: Int32 = 0x20
}

public final class RimeEngine: @unchecked Sendable {
    public static let shared = RimeEngine()
    /// 所有 librime 调用都在这里串行跑
    public let queue = DispatchQueue(label: "cn.lemonit.galaxy.rime", qos: .userInitiated)

    private var api: UnsafeMutablePointer<RimeApi>?
    private var session: RimeSessionId = 0
    private var schema: RimeSchema?
    private var started = false
    /// 取候选的上限（候选栏展开时也就看这么多）
    public var limit = 60

    private init() {}

    /// 方案和词库所在目录（只读，随 App 带）
    public static var sharedDataDir: URL { Bundle.module.resourceURL!.appendingPathComponent("Rime") }

    /// 用户数据目录：用户词频、编译出的方案配置
    public static var userDataDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LemonGalaxy/Rime", isDirectory: true)
    }

    /// 启动引擎（首次要部署：把方案配置编译到用户目录，约零点几秒；词库是预编好的直接用）。只在 queue 上调用
    private func startIfNeeded() -> Bool {
        if started { return session != 0 }
        started = true
        guard let api = rime_get_api() else { return false }
        self.api = api
        let user = Self.userDataDir
        try? FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)

        var traits = RimeTraits()
        traits.data_size = Int32(MemoryLayout<RimeTraits>.size - MemoryLayout<Int32>.size)
        let values: [String] = [Self.sharedDataDir.path, user.path, "LemonGalaxy", "lemongalaxy", "1", "rime.lemongalaxy", ""]
        let strings: [UnsafeMutablePointer<CChar>?] = values.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        traits.shared_data_dir = UnsafePointer(strings[0])
        traits.user_data_dir = UnsafePointer(strings[1])
        traits.distribution_name = UnsafePointer(strings[2])
        traits.distribution_code_name = UnsafePointer(strings[3])
        traits.distribution_version = UnsafePointer(strings[4])
        traits.app_name = UnsafePointer(strings[5])
        traits.log_dir = UnsafePointer(strings[6])
        traits.min_log_level = 2

        api.pointee.setup(&traits)
        api.pointee.initialize(&traits)
        if api.pointee.start_maintenance(0) != 0 {
            api.pointee.join_maintenance_thread()
        }
        session = api.pointee.create_session()
        return session != 0
    }

    /// 预热：后台把引擎起起来（键盘第一次弹出前调用，免得第一个字卡顿）
    public func warmUp(_ schema: RimeSchema) {
        queue.async { _ = self.select(schema) }
    }

    @discardableResult
    private func select(_ schema: RimeSchema) -> Bool {
        guard startIfNeeded(), let api else { return false }
        if self.schema == schema { return true }
        let ok = schema.rawValue.withCString { api.pointee.select_schema(session, $0) } != 0
        if ok { self.schema = schema }
        return ok
    }

    // MARK: 同步接口（只在 queue 上调用；测试直接用）

    /// 按一个键（字母、数字、标点用 ASCII 码，其他用 RimeKey）
    public func processKeySync(_ key: Int32, schema: RimeSchema) -> (handled: Bool, state: ImeState) {
        guard select(schema), let api else { return (false, ImeState()) }
        let handled = api.pointee.process_key(session, key, 0) != 0
        return (handled, readState())
    }

    /// 选第 index 个候选（从 0 起，跨页）
    public func selectSync(_ index: Int) -> ImeState {
        guard let api, session != 0 else { return ImeState() }
        _ = api.pointee.select_candidate(session, index)
        return readState()
    }

    /// 清掉正在输入的
    public func clearSync() -> ImeState {
        guard let api, session != 0 else { return ImeState() }
        api.pointee.clear_composition(session)
        return readState()
    }

    /// 一串编码直接替换当前输入（测试、九宫格选拼音用）
    public func setInputSync(_ input: String, schema: RimeSchema) -> ImeState {
        guard select(schema), let api else { return ImeState() }
        _ = input.withCString { api.pointee.set_input(session, $0) }
        return readState()
    }

    private func readState() -> ImeState {
        var state = ImeState()
        guard let api else { return state }
        var commit = RimeCommit()
        commit.data_size = Int32(MemoryLayout<RimeCommit>.size - MemoryLayout<Int32>.size)
        if api.pointee.get_commit(session, &commit) != 0 {
            if let text = commit.text { state.commit = String(cString: text) }
            _ = api.pointee.free_commit(&commit)
        }
        var ctx = RimeContext()
        ctx.data_size = Int32(MemoryLayout<RimeContext>.size - MemoryLayout<Int32>.size)
        if api.pointee.get_context(session, &ctx) != 0 {
            if let p = ctx.composition.preedit { state.preedit = String(cString: p) }
            _ = api.pointee.free_context(&ctx)
        }
        guard state.composing else { return state }
        var it = RimeCandidateListIterator()
        if api.pointee.candidate_list_begin(session, &it) != 0 {
            while state.candidates.count < limit, api.pointee.candidate_list_next(&it) != 0 {
                state.candidates.append(it.candidate.text.map { String(cString: $0) } ?? "")
                state.comments.append(it.candidate.comment.map { String(cString: $0) } ?? "")
            }
            api.pointee.candidate_list_end(&it)
        }
        return state
    }

    // MARK: 异步接口（界面用，结果回主线程）

    public func processKey(_ key: Int32, schema: RimeSchema, done: @escaping @MainActor (Bool, ImeState) -> Void) {
        queue.async {
            let r = self.processKeySync(key, schema: schema)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(r.handled, r.state) } }
        }
    }

    public func select(_ index: Int, done: @escaping @MainActor (ImeState) -> Void) {
        queue.async {
            let s = self.selectSync(index)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(s) } }
        }
    }

    public func clear(done: @escaping @MainActor (ImeState) -> Void) {
        queue.async {
            let s = self.clearSync()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(s) } }
        }
    }
}
