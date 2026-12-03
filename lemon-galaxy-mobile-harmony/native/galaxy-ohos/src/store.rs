//! 内核的本地安全存储（登录令牌、设备密钥、加密库密钥等）。
//! 鸿蒙上：每个键一个文件，放在应用沙箱 el2 目录（随锁屏密码加密），内容再用 ChaCha20-Poly1305 加密；
//! 32 字节密钥由 ArkTS 从关键资产存储（Asset Store Kit，HUKS 保护）取出传进来，不落在文件里。

use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};
use galaxy_ffi::SecureStore;
use rand::RngCore;
use std::path::PathBuf;

pub struct FileStore {
    dir: PathBuf,
    cipher: ChaCha20Poly1305,
}

impl FileStore {
    pub fn new(dir: String, key: &[u8]) -> Result<Self, String> {
        if key.len() != 32 {
            return Err("存储密钥长度不对".into());
        }
        let dir = PathBuf::from(dir);
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        Ok(Self { dir, cipher: ChaCha20Poly1305::new(Key::from_slice(key)) })
    }

    fn path(&self, key: &str) -> PathBuf {
        self.dir.join(format!("{}.bin", hex::encode(key.as_bytes())))
    }
}

impl SecureStore for FileStore {
    fn get(&self, key: String) -> Option<Vec<u8>> {
        let raw = std::fs::read(self.path(&key)).ok()?;
        if raw.len() < 12 {
            return None;
        }
        let (nonce, ct) = raw.split_at(12);
        // 键名作为附加数据：文件被换名也解不开
        self.cipher
            .decrypt(Nonce::from_slice(nonce), chacha20poly1305::aead::Payload { msg: ct, aad: key.as_bytes() })
            .ok()
    }

    fn set(&self, key: String, value: Vec<u8>) {
        let mut nonce = [0u8; 12];
        rand::thread_rng().fill_bytes(&mut nonce);
        let Ok(ct) = self.cipher.encrypt(Nonce::from_slice(&nonce), chacha20poly1305::aead::Payload { msg: &value, aad: key.as_bytes() }) else { return };
        let mut out = nonce.to_vec();
        out.extend_from_slice(&ct);
        let path = self.path(&key);
        let tmp = path.with_extension("tmp");
        if std::fs::write(&tmp, &out).is_ok() {
            let _ = std::fs::rename(&tmp, &path);
        }
    }

    fn remove(&self, key: String) {
        let _ = std::fs::remove_file(self.path(&key));
    }
}
