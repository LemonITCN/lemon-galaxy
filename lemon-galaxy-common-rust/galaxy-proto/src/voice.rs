//! 手机端语音输入用的本机识别模型（sherpa-onnx，Apache-2.0）。
//!
//! 模型第一次用时下载：先问自己的服务器（`/api/v1/voice-models/<模型>/<文件>`），连不上或没有再从官网
//! （[`PORTAL_BASE`]`<模型>/<文件>`）取。每个文件的大小与 SHA-256 写死在这里（客户端与服务器同一份），
//! 服务器与官网都只是转发，谁也换不了模型内容；服务器缺文件时自己从官网补（同样按这里核对）。
//! 换模型 = 在 [`MODELS`] 里加一项、改 [`DEFAULT_MODEL`]，文件放到官网目录（docs/voice-input.md）。

/// 官网上放模型的目录（下面每个模型一个子目录，里面是解开的模型文件）
pub const PORTAL_BASE: &str = "https://product.lemonit.cn/lemon-galaxy/voice-models/";
/// 服务器上的下载路径前缀（后接 `<模型>/<文件>`）
pub const SERVER_PATH: &str = "/api/v1/voice-models/";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ModelFile {
    pub name: &'static str,
    pub size: u64,
    pub sha256: &'static str,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VoiceModel {
    /// 目录名（服务器、官网、手机上都用它）
    pub id: &'static str,
    pub files: &'static [ModelFile],
}

impl VoiceModel {
    pub fn total_size(&self) -> u64 {
        self.files.iter().map(|f| f.size).sum()
    }

    pub fn file(&self, name: &str) -> Option<&'static ModelFile> {
        self.files.iter().find(|f| f.name == name)
    }
}

/// 流式中英文 Zipformer transducer（X-ASR，480 ms 分块，int8，自带标点），
/// 上游包 sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05（k2-fsa/sherpa-onnx asr-models 发布）。
pub const XASR_ZH_EN_480MS: VoiceModel = VoiceModel {
    id: "xasr-zh-en-punct-480ms-int8-20260605",
    files: XASR_FILES,
};

/// 小文件在前：下载时先探出服务器有没有，再下大文件
const XASR_FILES: &[ModelFile] = &[
    ModelFile { name: "tokens.txt", size: 58_806, sha256: "b818a60878b9aae978cbb8ad594acbd403d76d1af2e31ef4197c84e2dbdba27c" },
    ModelFile { name: "joiner.int8.onnx", size: 2_581_422, sha256: "aedb7fa697b2ab43f20499826fff7c997eea7d67db77be97769aeeeb726e63b3" },
    ModelFile { name: "decoder.onnx", size: 11_309_084, sha256: "a1cbc9eac2d5e3fb6617a218c67ad6daaa7f4e0fd225f08b2c22ab0413c8c257" },
    ModelFile { name: "encoder.int8.onnx", size: 155_278_641, sha256: "908596dcc137a73b95be908ca55e88caa1b3dbbe8027c171615f4b0609c5eb1e" },
];

pub const MODELS: &[VoiceModel] = &[XASR_ZH_EN_480MS];

/// 手机端现在用的模型
pub const DEFAULT_MODEL: &str = XASR_ZH_EN_480MS.id;

pub fn model(id: &str) -> Option<&'static VoiceModel> {
    MODELS.iter().find(|m| m.id == id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn table_is_sane() {
        assert!(model(DEFAULT_MODEL).is_some());
        for m in MODELS {
            assert!(m.id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '.'), "{}", m.id);
            assert!(!m.files.is_empty());
            for f in m.files {
                assert!(f.size > 0, "{}", f.name);
                assert_eq!(f.sha256.len(), 64, "{}", f.name);
                assert!(f.sha256.chars().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()), "{}", f.name);
                // 文件名只能是一段：不让请求借文件名跳出模型目录
                assert!(!f.name.contains('/') && !f.name.contains('\\') && !f.name.starts_with('.'), "{}", f.name);
            }
        }
        assert!(model("../etc").is_none());
        assert!(XASR_ZH_EN_480MS.file("tokens.txt").is_some());
        assert!(XASR_ZH_EN_480MS.file("../tokens.txt").is_none());
        assert!(PORTAL_BASE.ends_with('/') && SERVER_PATH.ends_with('/'));
    }
}
