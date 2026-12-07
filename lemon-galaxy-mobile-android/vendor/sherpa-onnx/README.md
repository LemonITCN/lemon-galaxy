# sherpa-onnx 安卓库（语音输入的本机识别）

来源：<https://github.com/k2-fsa/sherpa-onnx> 发布 `v2.0.3` 的 `sherpa-onnx-static-link-onnxruntime-2.0.3.aar`
（原文件 SHA-256 `7744a3a8f08f017d59c2d8ed8d9b700345561f5abe9f4e06dc6eaef3a0b977b4`）。Apache License 2.0，见同目录 `LICENSE`。
onnxruntime 静态链接在 `libsherpa-onnx-jni.so` 里（MIT）。

## 改动

- 去掉 `jni/x86/`（本工程只出 arm64-v8a、armeabi-v7a、x86_64，与 Rust 内核一致），其余文件原样重新打包成
  `sherpa-onnx-2.0.3.aar`（SHA-256 `990cbd4f22ced92e20771cbd40d1601bcca98bd18e923eb187cbb907735c6435`）。

## 为什么随仓库提供

Maven Central 上没有；JitPack 版本落后。从 GitHub 发布页在国内直接下载很慢，放仓库里本机、CI 构建都不依赖外网。

## 升级

1. 从发布页下 `sherpa-onnx-static-link-onnxruntime-<版本>.aar`，解开后删掉 `jni/x86`，重新打包，文件名改成新版本号；
2. 改 `app/build.gradle.kts` 里的文件名、本说明里的版本与 SHA-256；
3. 识别模型的格式随上游演进，换库后在真机上按住说话试一遍（模型清单在 `galaxy-proto/src/voice.rs`）。
