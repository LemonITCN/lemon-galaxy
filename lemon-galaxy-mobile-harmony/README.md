# LemonGalaxy 鸿蒙端（HarmonyOS NEXT，手机与平板）

ArkTS + ArkUI 原生应用（状态管理 V2），界面与安卓 / iOS 端同一套设计（iOS 26 风格）。内核是同一份 Rust（`lemon-galaxy-common-rust/galaxy-ffi`），
uniffi 不支持 ArkTS，所以另有一层 NAPI 适配：`native/galaxy-ohos`（napi-ohos），产物 `libgalaxy.so`。

## 目录

| 路径 | 内容 |
| --- | --- |
| `native/galaxy-ohos/` | 内核适配层（Rust）：把 galaxy-ffi 当 Rust 库调用，用 napi-ohos 导出账号、设备、终端、远程画面给 ArkTS；远程画面帧直接送鸿蒙 AVCodec 硬件解码器画到 XComponent 表面（`decoder.rs`），不经 ArkTS；终端用内核的 vt100 屏幕模型，ArkTS 取快照用 Canvas 画。单独的 Cargo 工作区（不进仓库根工作区，别的端编内核不受影响） |
| `entry/src/main/cpp/types/libgalaxy/index.d.ts` | 适配层的 ArkTS 类型 |
| `entry/src/main/ets/` | 界面：`model/`（账号、偏好、会话）、`views/`（登录、主机、远程桌面、终端、设置）、`components/`（列表行、卡片、导航栏、标签栏、按钮、键条等）、`theme/`（颜色字号与安卓同值、Lucide 图标路径） |
| `scripts/` | `build.sh` 一键出包、`build-native.sh` 编内核、`dev-run.sh` 开发时编译安装、`sync-strings.py` 文案、`gen-icons.py` 图标、`shot.sh` 设备截屏 |

文案：主体直接取安卓端 `strings.xml`（名字不变），鸿蒙独有的写在 `scripts/strings-harmony.json`，改了跑 `python3 scripts/sync-strings.py`。
图标：Lucide 线描路径与系统字形（`python3 scripts/gen-icons.py` 从安卓 `ui/icons/Lucide.kt`、`Glyph.kt` 生成 `theme/Lucide.ets`，与安卓同名首字母小写），`components/Icon.ets` 用 Shape + Path 画。

## 构建

需要 DevEco Studio（自带 SDK、hvigor、ohpm、hdc，不用加 PATH，见 `scripts/env.sh`）与 Rust 目标：

```bash
rustup target add aarch64-unknown-linux-ohos
```

签名（装真机必须）：用 DevEco Studio 打开本目录，File > Project Structure > Project > Signing Configs 勾选「Automatically generate signature」（华为账号）。
它会把签名写进 `build-profile.json5`：把其中 `signingConfigs[0]` 的 `type` 与 `material` 挪到本目录的 `signing.local.json`（不入库）：

```json
{ "type": "HarmonyOS", "material": { "certpath": "...", "keyAlias": "debugKey", "keyPassword": "...", "profile": "...", "signAlg": "SHA256withECDSA", "storeFile": "...", "storePassword": "..." } }
```

再把 `build-profile.json5` 的 `signingConfigs` 恢复成 `[]`。构建时 `hvigorfile.ts` 读这个文件注入签名（CI 可用环境变量 `LEMONGALAXY_OHOS_SIGNING` 指向同格式文件）。

一键出包（内核 → 文案 → 依赖 → HAP，产物在 `out/`）：

```bash
scripts/build.sh release
```

装到 hdc 连着的设备并打开：

```bash
scripts/build.sh debug --install
```

只改了 ArkTS 时：

```bash
scripts/dev-run.sh
```

开发辅助：`hdc shell aa start -a EntryAbility -b cn.lemonit.galaxy --pb lg.phone true` 在平板上用 390×844 的手机尺寸框显示（核对手机布局），`false` 恢复。
日志：`hdc shell hilog -x | grep A04C47`（适配层），内核日志在应用沙箱 `files/core/logs/core.log`：

```bash
hdc file recv -b cn.lemonit.galaxy /data/storage/el2/base/haps/entry/files/core/logs/core.log .
```

CI（`.github/workflows/build.yml` 的「鸿蒙内核适配层」）只用开源 OpenHarmony SDK 编 `libgalaxy.so`，保证内核改动不会把鸿蒙编坏；
HAP 需要 HarmonyOS SDK（华为账号下载，没有官方的 CI 镜像）和开发者签名，在本机出包。

## 功能与分期

第一期（已做）：
- 登录（账号密码、扫码填服务器、两步验证码、首次登录设新密码），恢复登录
- 主机：设备列表（在线排前、搜索、全部 / 收藏、离线变灰）、SSH 主机、设备详情（手机底部面板 / 平板右栏）、收藏、远程开机
- 远程桌面：硬件解码（H.264 / H.265）、触控与鼠标两种操作方式（与安卓 / iOS 同一套手势）、捏合缩放、本地画光标、右缘菜单（键盘、操作方式、显示器、快捷键、画质、收起、断开）、外接键盘直通、手机上自动横屏
- 终端：设备终端与 SSH 终端、Canvas 自绘（256 色 / 真彩色、全角字）、上下滑看历史、特殊键条（esc tab ctrl alt 方向 回车 粘贴 …）、字号加减
- 会话：全屏层，收起后手机有会话胶囊、平板侧栏有会话分组（长按关闭）
- 设置（三端同一结构）：账号卡 + 两步验证卡 + 分组行，二级页 账号与安全（修改密码、扫码登录其他设备、两步验证多个验证器、退出登录）/ 外观 / 终端 / 语言 / 远程桌面 / AI 助手 / 隐私与权限（应用锁）/ 关于；平板左右分栏
- 扫一扫确认其他设备的扫码登录（系统扫码界面，不需要相机权限）
- 应用锁（面容 / 指纹 / 锁屏密码），内核本地存储加密（ChaCha20-Poly1305，密钥在关键资产存储）

后续：文件（浏览、上传下载、编辑）、AI 助手、凭据 / 片段 / 端口映射、远程桌面的剪贴板与虚拟屏、终端选中复制、远程录像与声音（内核的声音播放在 Linux 系平台是空实现，鸿蒙要接 OHAudio）。
