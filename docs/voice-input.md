# 远程桌面的语音输入

手机端远程桌面里常驻一个悬浮话筒：按住说话，松手后识别结果进屏幕上方的确认卡片，可以改字、再按住话筒接着说（接在后面），
点「发送」才作为 `InputEvent::Text` 输入到被控机当前的输入框；「取消」丢掉。说话时上滑约 50dp 松手取消这一段。
全部在本机识别，声音不上传、不调任何收费接口。

| | iOS | 安卓 |
|---|---|---|
| 识别 | 系统：iOS 26 起 SpeechAnalyzer + DictationTranscriber（本机，自带标点），更早的系统 SFSpeechRecognizer（支持时强制本机） | sherpa-onnx 流式模型（国产手机上系统识别大多不可用） |
| 模型 | 系统第一次用时从苹果下载 | 第一次按住话筒时下载（见下），约 170 MB |
| 界面 | `App/UI/Remote/VoicePad.swift`、`App/Support/VoiceInput.swift` | `ui/remote/VoicePad.kt`、`app/voice/` |

两端交互一致：悬浮话筒与悬浮鼠标按键同样式（竖条，上面拖动把手、下面话筒键），整块屏幕都能拖、离屏幕边缘 6dp，默认在右下
（比例位置 x=1、y=0.8，记在本机设置里）；工具面板里「语音输入」开关，默认打开；只能查看的连接不显示。
按下立即有反馈（震动、话筒高亮），不等录音设备与识别器：录音马上开始，识别器还没加载好时声音先排队，加载完按顺序补上。

## 安卓的识别模型

- 库：`lemon-galaxy-mobile-android/vendor/sherpa-onnx/`（sherpa-onnx v2.0.3，onnxruntime 静态链接，Apache-2.0）。
- 模型：X-ASR 流式中英文 Zipformer transducer，480 ms 分块，int8，自带标点
  （上游包 `sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05`，k2-fsa/sherpa-onnx 的 asr-models 发布）。
  用到 4 个文件：`tokens.txt`、`joiner.int8.onnx`、`decoder.onnx`、`encoder.int8.onnx`，共 169 MB。
  Mac 上用上游 test_wavs 试过：中英混说、标点都对，两线程实时率约 0.05；手机上还要真机确认速度。
  没选更小的：2023 年的 small 双语模型没有标点（没实测识别率）；2025 年的 zh 系列名字上只做中文，不适合中英混说。
- 停顿 1.2 秒切一句（端点检测），一句最长 20 秒；松手时补 0.8 秒静音把最后几个字吐出来。
- 模型在 `noBackupFilesDir/voice-models/<模型 ID>/`，不进云备份。离开远程桌面时释放内存（约 200 MB），回来再加载（1～2 秒，显示话筒时就预先加载）。

## 模型从哪里下

清单（模型 ID、文件名、大小、SHA-256）写死在 `galaxy-proto/src/voice.rs`，客户端与服务器共用。下载在 Rust 内核里
（`galaxy-client::voice_model::ensure`，ffi `download_voice_model`），与自动更新共用断点续传：

1. 先问自己的服务器 `GET /api/v1/voice-models/<模型 ID>/<文件>`（要登录）；
2. 服务器连不上、没有这个文件（404）或校验不对，这个和后面的文件改从官网取：
   `https://product.lemonit.cn/lemon-galaxy/voice-models/<模型 ID>/<文件>`（不带登录令牌）；
3. 每个文件下完核对 SHA-256，不对删掉报错；全部通过后在目录里写 `.ready`（内容是模型 ID）。之后只看 `.ready` 与文件大小。

`LEMON_GALAXY_UPDATE_PORTAL=off` 时客户端与服务器都不去官网（与自动更新一致）。服务器与官网都只是转发，换不了模型内容。

### 服务器上的文件

放在服务器数据目录 `voice-models/<模型 ID>/` 下（文件名同上）。两种来法：

- 自动：手机来要而服务器没有时，服务器回 404（手机改从官网取），同时在后台从官网逐个下载、按清单核对 SHA-256，下次就有了。
  同一个模型同时只补一个，失败后 10 分钟内不再试。
- 手动（服务器也连不上官网的内网）：从上游包解出上面 4 个文件放进去。大小不对的文件当没有。

### 官网上的文件

官网（lemon-product-portal）目录 `lemon-galaxy/voice-models/xasr-zh-en-punct-480ms-int8-20260605/` 下放 4 个文件：

| 文件 | 字节 | SHA-256 |
|---|---|---|
| tokens.txt | 58806 | b818a60878b9aae978cbb8ad594acbd403d76d1af2e31ef4197c84e2dbdba27c |
| joiner.int8.onnx | 2581422 | aedb7fa697b2ab43f20499826fff7c997eea7d67db77be97769aeeeb726e63b3 |
| decoder.onnx | 11309084 | a1cbc9eac2d5e3fb6617a218c67ad6daaa7f4e0fd225f08b2c22ab0413c8c257 |
| encoder.int8.onnx | 155278641 | 908596dcc137a73b95be908ca55e88caa1b3dbbe8027c171615f4b0609c5eb1e |

取法：下上游包（GitHub k2-fsa/sherpa-onnx 发布 `asr-models`，包的 SHA-256
`fa5f63d618e5a01526e275a358bb7772e403f84808a4769fba52cffd8160bf74`），解开后取这 4 个文件。官网要支持 Range（续传）。

换模型：在 `voice.rs` 加一项并改 `DEFAULT_MODEL`（新 ID 新目录，旧手机上的旧目录可删），官网放新目录，
安卓 `SherpaEngine` 的文件名与配置跟着改。

## 权限

- 安卓：`RECORD_AUDIO`。第一次按住话筒时弹系统权限框（这一下不录音）；拒绝后提示去系统设置开。设置 → 系统权限里有「麦克风」一行。
- iOS：麦克风、（iOS 26 以下）语音识别。
