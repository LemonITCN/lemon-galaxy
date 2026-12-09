//! SQLite 单文件数据库（WAL）。所有访问经由阻塞线程池，避免卡住异步运行时。

use r2d2_sqlite::rusqlite::{self, Connection, OptionalExtension};
use r2d2_sqlite::SqliteConnectionManager;
use std::path::Path;

pub type Pool = r2d2::Pool<SqliteConnectionManager>;

/// 老数据库补列（新建的库在 SCHEMA 里已经有）。
fn migrate(c: &Connection) -> rusqlite::Result<()> {
    let has = |table: &str, col: &str| -> rusqlite::Result<bool> {
        let mut st = c.prepare(&format!("PRAGMA table_info({table})"))?;
        let names = st.query_map([], |r| r.get::<_, String>(1))?.collect::<Result<Vec<_>, _>>()?;
        Ok(names.iter().any(|n| n == col))
    };
    if !has("devices", "macs")? {
        c.execute_batch("ALTER TABLE devices ADD COLUMN macs TEXT NOT NULL DEFAULT ''")?;
    }
    if !has("devices", "relay_node")? {
        c.execute_batch("ALTER TABLE devices ADD COLUMN relay_node INTEGER NOT NULL DEFAULT -1")?;
    }
    if !has("devices", "update_channel")? {
        c.execute_batch("ALTER TABLE devices ADD COLUMN update_channel TEXT NOT NULL DEFAULT ''")?;
    }
    // 两步验证改成一个账号多个验证器（totp.rs）：待定的新密钥另放一列，已绑定的密钥搬进验证器表（只搬一次）
    for t in ["admins", "users"] {
        if !has(t, "totp_pending")? {
            c.execute_batch(&format!("ALTER TABLE {t} ADD COLUMN totp_pending BLOB"))?;
        }
    }
    let moved: Option<String> = c.query_row("SELECT value FROM meta WHERE key = 'totp_multi'", [], |r| r.get(0)).optional()?;
    if moved.is_none() {
        c.execute_batch(
            "BEGIN;
             INSERT INTO admin_totp(admin_id, name, secret, created_at, last_used_at)
               SELECT id, '', totp_secret, created_at, 0 FROM admins WHERE totp_enabled = 1 AND totp_secret IS NOT NULL;
             UPDATE admins SET totp_pending = totp_secret, totp_secret = NULL WHERE totp_enabled = 0 AND totp_secret IS NOT NULL;
             INSERT INTO user_totp(user_id, name, secret, created_at, last_used_at)
               SELECT id, '', totp_secret, created_at, 0 FROM users WHERE totp_enabled = 1 AND totp_secret IS NOT NULL;
             UPDATE users SET totp_pending = totp_secret, totp_secret = NULL WHERE totp_enabled = 0 AND totp_secret IS NOT NULL;
             INSERT INTO meta(key, value) VALUES('totp_multi', '1');
             COMMIT;",
        )?;
    }
    drop_builtin_ai(c, &has)?;
    Ok(())
}

/// 自带 AI 智能体已移除（2026-12）：删掉大模型供应商（含加密的 API Key）、授权、用量三张表，
/// 用户表的 AI 开关与额度列，每日统计的 AI 用量列。按「表 / 列还在不在」判断，已删过的库再跑什么也不做；
/// 确实删了东西才 VACUUM 一次，把旧页里残留的 API Key 密文从文件里抹掉。审计日志里的 ai.* 记录保留。
fn drop_builtin_ai(c: &Connection, has: &dyn Fn(&str, &str) -> rusqlite::Result<bool>) -> rusqlite::Result<()> {
    let mut sql = String::new();
    for t in ["ai_usage", "ai_grants", "ai_providers"] {
        let exists: bool = c.query_row("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1)", [t], |r| r.get(0))?;
        if exists {
            // 表上的索引随表一起删
            sql.push_str(&format!("DROP TABLE {t};\n"));
        }
    }
    for (t, col) in [
        ("users", "ai_enabled"),
        ("users", "ai_max_mode"),
        ("users", "ai_daily_token_limit"),
        ("users", "ai_monthly_token_limit"),
        ("daily_stats", "ai_tokens"),
    ] {
        // 这些列上没有索引和约束，bundled SQLite（3.35+）可以直接 DROP COLUMN
        if has(t, col)? {
            sql.push_str(&format!("ALTER TABLE {t} DROP COLUMN {col};\n"));
        }
    }
    if sql.is_empty() {
        return Ok(());
    }
    c.execute_batch(&format!("BEGIN;\n{sql}COMMIT;"))?;
    // VACUUM 不能在事务里；之后把 WAL 清空，旧帧里的密文也不留
    c.execute_batch("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")?;
    Ok(())
}

#[derive(Clone)]
pub struct Db {
    pool: Pool,
}

const SCHEMA: &str = r#"
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE TABLE IF NOT EXISTS admins (
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  totp_secret BLOB,
  totp_enabled INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  last_login_at INTEGER NOT NULL DEFAULT 0
);

-- 两步验证的验证器（一个账号可以有多个，见 totp.rs）；secret 用服务器密钥封存
CREATE TABLE IF NOT EXISTS admin_totp (
  id INTEGER PRIMARY KEY,
  admin_id INTEGER NOT NULL REFERENCES admins(id) ON DELETE CASCADE,
  name TEXT NOT NULL DEFAULT '',
  secret BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS admin_totp_owner ON admin_totp(admin_id);

CREATE TABLE IF NOT EXISTS admin_sessions (
  token_hash BLOB PRIMARY KEY,
  admin_id INTEGER NOT NULL,
  csrf TEXT NOT NULL,
  stage TEXT NOT NULL,
  ip TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  display_name TEXT NOT NULL DEFAULT '',
  note TEXT NOT NULL DEFAULT '',
  disabled INTEGER NOT NULL DEFAULT 0,
  must_change_password INTEGER NOT NULL DEFAULT 1,
  opaque_record BLOB NOT NULL,
  totp_secret BLOB,
  totp_enabled INTEGER NOT NULL DEFAULT 0,
  require_totp INTEGER NOT NULL DEFAULT 0,
  account_epoch INTEGER NOT NULL DEFAULT 1,
  account_pubkey BLOB,
  wrapped_secrets BLOB,
  wrapped_nonce BLOB,
  revocations BLOB,
  revocations_sig BLOB,
  failed_logins INTEGER NOT NULL DEFAULT 0,
  locked_until INTEGER NOT NULL DEFAULT 0,
  vault_version INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  last_login_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS user_totp (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  name TEXT NOT NULL DEFAULT '',
  secret BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS user_totp_owner ON user_totp(user_id);

CREATE TABLE IF NOT EXISTS devices (
  id BLOB PRIMARY KEY,
  pubkey BLOB NOT NULL,
  kind TEXT NOT NULL,
  platform TEXT NOT NULL,
  os_version TEXT NOT NULL DEFAULT '',
  arch TEXT NOT NULL DEFAULT '',
  hostname TEXT NOT NULL DEFAULT '',
  app_version TEXT NOT NULL DEFAULT '',
  last_seen_at INTEGER NOT NULL DEFAULT 0,
  last_ip TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  macs TEXT NOT NULL DEFAULT '',
  -- 更新通道「组件/平台/架构」，被控端每次连上信令时报
  update_channel TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS device_accounts (
  device_id BLOB NOT NULL,
  user_id INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending',
  cert BLOB,
  cert_sig BLOB,
  added_at INTEGER NOT NULL,
  PRIMARY KEY (device_id, user_id)
);
CREATE INDEX IF NOT EXISTS device_accounts_user ON device_accounts(user_id);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash BLOB PRIMARY KEY,
  user_id INTEGER NOT NULL,
  device_id BLOB NOT NULL,
  restricted INTEGER NOT NULL DEFAULT 0,
  ip TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS sessions_user ON sessions(user_id);

CREATE TABLE IF NOT EXISTS vault_items (
  user_id INTEGER NOT NULL,
  id TEXT NOT NULL,
  kind TEXT NOT NULL,
  ciphertext BLOB NOT NULL,
  nonce BLOB NOT NULL,
  version INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS vault_items_ver ON vault_items(user_id, version);

CREATE TABLE IF NOT EXISTS audit (
  id INTEGER PRIMARY KEY,
  at INTEGER NOT NULL,
  actor_type TEXT NOT NULL,
  actor_id TEXT NOT NULL DEFAULT '',
  actor_name TEXT NOT NULL DEFAULT '',
  action TEXT NOT NULL,
  target_type TEXT NOT NULL DEFAULT '',
  target_id TEXT NOT NULL DEFAULT '',
  target_name TEXT NOT NULL DEFAULT '',
  ip TEXT NOT NULL DEFAULT '',
  detail TEXT NOT NULL DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS audit_at ON audit(at);

CREATE TABLE IF NOT EXISTS daily_stats (
  day TEXT PRIMARY KEY,
  connections INTEGER NOT NULL DEFAULT 0,
  relay_bytes INTEGER NOT NULL DEFAULT 0,
  logins INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);

-- 中转节点（从服务器，见 node.rs）。主服务器自己是 0，不在表里
CREATE TABLE IF NOT EXISTS relay_nodes (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    pubkey BLOB NOT NULL UNIQUE,
    host TEXT NOT NULL DEFAULT '',
    port INTEGER NOT NULL DEFAULT 0,
    fingerprint TEXT NOT NULL DEFAULT '',
    version TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    last_seen_at INTEGER NOT NULL DEFAULT 0,
    relay_bytes INTEGER NOT NULL DEFAULT 0
);
-- 一次性加入码（只存哈希）
CREATE TABLE IF NOT EXISTS node_invites (
    code_hash BLOB PRIMARY KEY,
    name TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS update_packages (
  id INTEGER PRIMARY KEY,
  component TEXT NOT NULL,
  platform TEXT NOT NULL,
  arch TEXT NOT NULL,
  version TEXT NOT NULL,
  file_name TEXT NOT NULL,
  size INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  signature TEXT NOT NULL DEFAULT '',
  signature_ok INTEGER NOT NULL DEFAULT 0,
  source TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
"#;

impl Db {
    pub fn open(path: &Path) -> anyhow::Result<Self> {
        // 先用单个连接切到 WAL 并建表，避免连接池并发初始化时互相锁住
        {
            let c = Connection::open(path)?;
            c.execute_batch("PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL;")?;
            c.execute_batch(SCHEMA)?;
            migrate(&c)?;
        }
        let manager = SqliteConnectionManager::file(path).with_init(|c| {
            c.execute_batch(
                "PRAGMA busy_timeout = 5000;
                 PRAGMA synchronous = NORMAL;
                 PRAGMA foreign_keys = ON;
                 PRAGMA temp_store = MEMORY;",
            )
        });
        let pool = r2d2::Pool::builder().max_size(8).build(manager)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600));
        }
        Ok(Self { pool })
    }

    /// 在阻塞线程池里执行数据库操作。
    pub async fn call<F, T>(&self, f: F) -> anyhow::Result<T>
    where
        F: FnOnce(&mut Connection) -> rusqlite::Result<T> + Send + 'static,
        T: Send + 'static,
    {
        let pool = self.pool.clone();
        tokio::task::spawn_blocking(move || -> anyhow::Result<T> {
            let mut c = pool.get()?;
            Ok(f(&mut c)?)
        })
        .await?
    }

    /// 同步版本（启动时、命令行用）。
    pub fn call_sync<F, T>(&self, f: F) -> anyhow::Result<T>
    where
        F: FnOnce(&mut Connection) -> rusqlite::Result<T>,
    {
        let mut c = self.pool.get()?;
        Ok(f(&mut c)?)
    }

    pub fn file_size(path: &Path) -> u64 {
        let mut total = std::fs::metadata(path).map(|m| m.len()).unwrap_or(0);
        for ext in ["-wal", "-shm"] {
            let p = format!("{}{}", path.display(), ext);
            total += std::fs::metadata(p).map(|m| m.len()).unwrap_or(0);
        }
        total
    }
}


#[cfg(test)]
mod tests {
    use super::*;
    use r2d2_sqlite::rusqlite::params;

    /// 老库（一个账号一个密钥存在账号行里）升级：已绑定的搬进验证器表、账号行留着同一份（退回旧版本照样能登录），
    /// 没确认的待定密钥挪到 totp_pending；只搬一次，之后新加的待定密钥不会被当成已绑定的
    #[test]
    fn totp_moves_to_authenticator_table_once() {
        let dir = std::env::temp_dir().join(format!("lg-db-totp-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("old.db");
        {
            let c = Connection::open(&path).unwrap();
            // 老版本的库：没有验证器表、没有 totp_pending 列
            c.execute_batch(SCHEMA).unwrap();
            c.execute_batch("DROP TABLE admin_totp; DROP TABLE user_totp;").unwrap();
            c.execute("INSERT INTO admins(id, username, password_hash, totp_secret, totp_enabled, created_at) VALUES(1, 'a', 'h', x'0102', 1, 5)", []).unwrap();
            c.execute("INSERT INTO admins(id, username, password_hash, totp_secret, totp_enabled, created_at) VALUES(2, 'b', 'h', x'0909', 0, 6)", []).unwrap();
            c.execute("INSERT INTO users(id, username, opaque_record, totp_secret, totp_enabled, created_at) VALUES(7, 'u', x'00', x'0304', 1, 8)", []).unwrap();
        }
        let db = Db::open(&path).unwrap();
        let (n, secret, mirror, enabled): (i64, Vec<u8>, Vec<u8>, i64) = db
            .call_sync(|c| {
                c.query_row(
                    "SELECT (SELECT COUNT(*) FROM admin_totp WHERE admin_id = 1), (SELECT secret FROM admin_totp WHERE admin_id = 1), totp_secret, totp_enabled FROM admins WHERE id = 1",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )
            })
            .unwrap();
        assert_eq!((n, secret.as_slice(), mirror.as_slice(), enabled), (1, &[1u8, 2][..], &[1u8, 2][..], 1));
        let (pending, old): (Option<Vec<u8>>, Option<Vec<u8>>) =
            db.call_sync(|c| c.query_row("SELECT totp_pending, totp_secret FROM admins WHERE id = 2", [], |r| Ok((r.get(0)?, r.get(1)?)))).unwrap();
        assert_eq!((pending.as_deref(), old), (Some(&[9u8, 9][..]), None), "没确认的待定密钥挪到 totp_pending");
        let u: i64 = db.call_sync(|c| c.query_row("SELECT COUNT(*) FROM user_totp WHERE user_id = 7", [], |r| r.get(0))).unwrap();
        assert_eq!(u, 1);
        // 再打开一次不重复搬；之后又开始添加的待定密钥不受影响
        db.call_sync(|c| c.execute("UPDATE admins SET totp_pending = x'0505' WHERE id = 1", params![])).unwrap();
        drop(db);
        let db = Db::open(&path).unwrap();
        let (n, pending): (i64, Option<Vec<u8>>) = db
            .call_sync(|c| c.query_row("SELECT (SELECT COUNT(*) FROM admin_totp WHERE admin_id = 1), totp_pending FROM admins WHERE id = 1", [], |r| Ok((r.get(0)?, r.get(1)?))))
            .unwrap();
        assert_eq!((n, pending.as_deref()), (1, Some(&[5u8, 5][..])));
        drop(db);
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// 老库（带自带 AI 的三张表、用户 AI 列、每日 AI 用量列，且都有数据）升级：表和列都删掉，其它数据原样；
    /// 再打开一次（已删过的库）不出错、数据不变
    #[test]
    fn builtin_ai_tables_and_columns_dropped() {
        let dir = std::env::temp_dir().join(format!("lg-db-ai-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("old.db");
        {
            let c = Connection::open(&path).unwrap();
            c.execute_batch("PRAGMA journal_mode = WAL;").unwrap();
            c.execute_batch(SCHEMA).unwrap();
            // 补回老版本才有的部分（与移除前的 SCHEMA 一致）
            c.execute_batch(
                "ALTER TABLE users ADD COLUMN ai_enabled INTEGER NOT NULL DEFAULT 1;
                 ALTER TABLE users ADD COLUMN ai_max_mode TEXT NOT NULL DEFAULT 'confirm_dangerous';
                 ALTER TABLE users ADD COLUMN ai_daily_token_limit INTEGER NOT NULL DEFAULT 0;
                 ALTER TABLE users ADD COLUMN ai_monthly_token_limit INTEGER NOT NULL DEFAULT 0;
                 ALTER TABLE daily_stats ADD COLUMN ai_tokens INTEGER NOT NULL DEFAULT 0;
                 CREATE TABLE ai_providers (id INTEGER PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, base_url TEXT NOT NULL,
                   api_key_enc BLOB, enabled INTEGER NOT NULL DEFAULT 1, models_json TEXT NOT NULL DEFAULT '[]',
                   models_updated_at INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL);
                 CREATE TABLE ai_grants (user_id INTEGER NOT NULL, provider_id INTEGER NOT NULL, models_json TEXT NOT NULL, PRIMARY KEY (user_id, provider_id));
                 CREATE TABLE ai_usage (id INTEGER PRIMARY KEY, at INTEGER NOT NULL, user_id INTEGER NOT NULL, device_id TEXT NOT NULL DEFAULT '',
                   provider_id INTEGER NOT NULL, model TEXT NOT NULL, prompt_tokens INTEGER NOT NULL, completion_tokens INTEGER NOT NULL);
                 CREATE INDEX ai_usage_at ON ai_usage(at);
                 CREATE INDEX ai_usage_user ON ai_usage(user_id, at);
                 INSERT INTO users(id, username, display_name, opaque_record, require_totp, ai_enabled, ai_max_mode, ai_daily_token_limit, created_at)
                   VALUES(3, 'alice', 'Alice', x'aa', 1, 0, 'full_trust', 5000, 11);
                 INSERT INTO daily_stats(day, connections, relay_bytes, ai_tokens, logins) VALUES('2026-12-01', 4, 1024, 777, 2);
                 INSERT INTO ai_providers(id, name, kind, base_url, api_key_enc, created_at) VALUES(1, 'P', 'opencode_go', 'https://x', x'deadbeefcafe', 1);
                 INSERT INTO ai_grants VALUES(3, 1, '[\"*\"]');
                 INSERT INTO ai_usage(at, user_id, provider_id, model, prompt_tokens, completion_tokens) VALUES(1, 3, 1, 'm', 10, 20);
                 INSERT INTO audit(at, actor_type, action, target_type, target_id, target_name) VALUES(9, 'admin', 'ai.provider_create', 'ai_provider', '1', 'P');",
            )
            .unwrap();
        }
        let check = |db: &Db| {
            db.call_sync(|c| {
                let tables: i64 = c.query_row("SELECT COUNT(*) FROM sqlite_master WHERE substr(name, 1, 3) = 'ai_'", [], |r| r.get(0))?;
                assert_eq!(tables, 0, "AI 表和索引都删掉");
                for t in ["users", "daily_stats"] {
                    let mut st = c.prepare(&format!("PRAGMA table_info({t})"))?;
                    let cols = st.query_map([], |r| r.get::<_, String>(1))?.collect::<Result<Vec<_>, _>>()?;
                    assert!(!cols.iter().any(|n| n.starts_with("ai_")), "{t} 还有 AI 列：{cols:?}");
                }
                let u: (String, String, i64, i64) = c.query_row(
                    "SELECT username, display_name, require_totp, created_at FROM users WHERE id = 3",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )?;
                assert_eq!(u, ("alice".into(), "Alice".into(), 1, 11));
                let d: (i64, i64, i64) =
                    c.query_row("SELECT connections, relay_bytes, logins FROM daily_stats WHERE day = '2026-12-01'", [], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
                assert_eq!(d, (4, 1024, 2));
                let a: String = c.query_row("SELECT action FROM audit WHERE at = 9", [], |r| r.get(0))?;
                assert_eq!(a, "ai.provider_create", "审计里的 ai.* 记录保留");
                // 删列后照常写入
                c.execute("INSERT INTO users(username, opaque_record, created_at) VALUES('bob', x'bb', 12)", [])?;
                c.execute("DELETE FROM users WHERE username = 'bob'", [])?;
                Ok(())
            })
            .unwrap();
        };
        let db = Db::open(&path).unwrap();
        check(&db);
        drop(db);
        // API Key 密文不再留在库文件里（VACUUM + 清空 WAL）
        let mut raw = std::fs::read(&path).unwrap();
        raw.extend(std::fs::read(dir.join("old.db-wal")).unwrap_or_default());
        assert!(!raw.windows(6).any(|w| w == [0xde, 0xad, 0xbe, 0xef, 0xca, 0xfe]), "库文件里还有旧 API Key 密文");
        let db = Db::open(&path).unwrap();
        check(&db);
        drop(db);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
