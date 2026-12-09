# sherpa-onnx（鸿蒙）

语音输入用的离线流式识别库，与安卓同一套模型（X-ASR 中英文 480ms int8 流式 transducer，模型由内核下载，见 galaxy-proto/src/voice.rs）。

- 文件：`sherpa_onnx-v2.0.1.har`
- 来源：https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.1/sherpa_onnx-v2.0.1.har
- SHA-256：`141ee0e1a175688bc27280a9cb9e4ca19c74bbdff92eb821240749b6348deb5a`
- 许可：Apache-2.0（见 LICENSE）

为什么是 2.0.1 而不是安卓的 2.0.3：上游从 2.0.2 起鸿蒙 .har 编译失败（ForcedAlignment.ets 触发 ArkTS 严格检查），官方只发到 2.0.1。两版的流式 zipformer transducer 运行时没有差别，同一份模型可用。上游修好后换成与安卓同版本：下载新 .har、替换本目录文件、更新本文件的版本与 SHA-256、改 entry/oh-package.json5 的依赖路径。

包内带 arm64-v8a 与 x86_64，entry/build-profile.json5 的 abiFilters 只打 arm64-v8a。
