#![allow(deprecated)]
//! 两步验证（TOTP）：一个账号可以有多个验证器（每台手机各扫一个），登录时任一个的验证码都认，丢了一台只删那一台。
//!
//! 管理员与普通用户各一张表（`admin_totp` / `user_totp`）。新验证器先放在账号行的 `totp_pending`，验证码对了才落表。
//! 账号行的 `totp_secret` 仍保存第一个验证器（`totp_enabled` = 有没有验证器）：服务器退回旧版本时，旧代码照样能用它登录。

use crate::state::St;
use r2d2_sqlite::rusqlite::{params, Connection, OptionalExtension};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Owner {
    Admin(i64),
    User(i64),
}

#[derive(Clone, Debug, serde::Serialize)]
pub struct Authenticator {
    pub id: i64,
    pub name: String,
    pub created_at: i64,
    /// 0 = 还没用来登录过
    pub last_used_at: i64,
}

impl Owner {
    fn id(self) -> i64 {
        match self {
            Owner::Admin(i) | Owner::User(i) => i,
        }
    }
    fn table(self) -> &'static str {
        match self {
            Owner::Admin(_) => "admin_totp",
            Owner::User(_) => "user_totp",
        }
    }
    fn col(self) -> &'static str {
        match self {
            Owner::Admin(_) => "admin_id",
            Owner::User(_) => "user_id",
        }
    }
    fn owners(self) -> &'static str {
        match self {
            Owner::Admin(_) => "admins",
            Owner::User(_) => "users",
        }
    }
    /// 封存密钥用的标签（与以前存在账号行里的一样，迁移时原样搬过来）
    pub fn label(self) -> &'static str {
        match self {
            Owner::Admin(_) => "admin-totp",
            Owner::User(_) => "user-totp",
        }
    }
    fn pending_label(self) -> &'static str {
        match self {
            Owner::Admin(_) => "admin-totp-pending",
            Owner::User(_) => "user-totp-pending",
        }
    }
}

/// 验证器名字：去掉首尾空白、最长 40 个字
pub fn clean_name(s: Option<&str>) -> String {
    s.unwrap_or("").trim().chars().filter(|c| !c.is_control()).take(40).collect()
}

/// 账号行的 `totp_secret` / `totp_enabled` 跟着验证器表走（第一个验证器的密钥；有没有验证器）
pub fn sync_owner(c: &Connection, o: Owner) -> r2d2_sqlite::rusqlite::Result<()> {
    c.execute(
        &format!(
            "UPDATE {owners} SET
               totp_secret = (SELECT secret FROM {t} WHERE {col} = ?1 ORDER BY id LIMIT 1),
               totp_enabled = (SELECT COUNT(*) > 0 FROM {t} WHERE {col} = ?1)
             WHERE id = ?1",
            owners = o.owners(),
            t = o.table(),
            col = o.col()
        ),
        params![o.id()],
    )?;
    Ok(())
}

pub async fn list(st: &St, o: Owner) -> anyhow::Result<Vec<Authenticator>> {
    st.db
        .call(move |c| {
            let mut q = c.prepare(&format!("SELECT id, name, created_at, last_used_at FROM {} WHERE {} = ?1 ORDER BY id", o.table(), o.col()))?;
            let rows = q
                .query_map(params![o.id()], |r| Ok(Authenticator { id: r.get(0)?, name: r.get(1)?, created_at: r.get(2)?, last_used_at: r.get(3)? }))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(rows)
        })
        .await
}

pub async fn count(st: &St, o: Owner) -> anyhow::Result<i64> {
    st.db.call(move |c| c.query_row(&format!("SELECT COUNT(*) FROM {} WHERE {} = ?1", o.table(), o.col()), params![o.id()], |r| r.get(0))).await
}

/// 验证码对哪一个验证器有效（顺便记下它的最近使用时间）；都不对返回 None
pub async fn check(st: &St, o: Owner, account: &str, code: &str) -> anyhow::Result<Option<i64>> {
    let rows: Vec<(i64, Vec<u8>)> = st
        .db
        .call(move |c| {
            let mut q = c.prepare(&format!("SELECT id, secret FROM {} WHERE {} = ?1 ORDER BY id", o.table(), o.col()))?;
            let rows = q.query_map(params![o.id()], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<Result<Vec<_>, _>>()?;
            Ok(rows)
        })
        .await?;
    let hit = rows.iter().find_map(|(id, enc)| {
        let secret = st.keys.open(enc, o.label())?;
        crate::admin::totp_ok(&secret, account, code).then_some(*id)
    });
    if let Some(id) = hit {
        let now = galaxy_proto::now_ms();
        st.db.call(move |c| c.execute(&format!("UPDATE {} SET last_used_at = ?1 WHERE id = ?2", o.table()), params![now, id])).await?;
    }
    Ok(hit)
}

/// 开始添加一个验证器：生成新密钥放进待定（再调一次就换一个），返回 (密钥 Base32, otpauth 地址)
pub async fn begin(st: &St, o: Owner, account: &str) -> anyhow::Result<(String, String)> {
    let secret = totp_rs::Secret::generate_secret().to_bytes().map_err(|e| anyhow::anyhow!("{e:?}"))?;
    let t = crate::admin::totp(&secret, account)?;
    let enc = st.keys.seal(&secret, o.pending_label());
    st.db.call(move |c| c.execute(&format!("UPDATE {} SET totp_pending = ?1 WHERE id = ?2", o.owners()), params![enc, o.id()])).await?;
    Ok((t.get_secret_base32(), t.get_url()))
}

/// 用待定密钥的验证码确认添加；对了就落表（返回新验证器 id），不对或没有待定的返回 None
pub async fn finish(st: &St, o: Owner, account: &str, code: &str, name: String) -> anyhow::Result<Option<i64>> {
    let enc: Option<Vec<u8>> = st
        .db
        .call(move |c| c.query_row(&format!("SELECT totp_pending FROM {} WHERE id = ?1", o.owners()), params![o.id()], |r| r.get(0)).optional())
        .await?
        .flatten();
    let Some(secret) = enc.as_deref().and_then(|b| st.keys.open(b, o.pending_label())) else { return Ok(None) };
    if !crate::admin::totp_ok(&secret, account, code) {
        return Ok(None);
    }
    let sealed = st.keys.seal(&secret, o.label());
    let now = galaxy_proto::now_ms();
    let id = st
        .db
        .call(move |c| {
            let tx = c.transaction()?;
            tx.execute(
                &format!("INSERT INTO {}({}, name, secret, created_at, last_used_at) VALUES(?1, ?2, ?3, ?4, ?4)", o.table(), o.col()),
                params![o.id(), name, sealed, now],
            )?;
            let id = tx.last_insert_rowid();
            tx.execute(&format!("UPDATE {} SET totp_pending = NULL WHERE id = ?1", o.owners()), params![o.id()])?;
            sync_owner(&tx, o)?;
            tx.commit()?;
            Ok(id)
        })
        .await?;
    Ok(Some(id))
}

/// 删掉一个验证器（只能删自己的）；返回删掉了没有
pub async fn remove(st: &St, o: Owner, id: i64) -> anyhow::Result<bool> {
    st.db
        .call(move |c| {
            let tx = c.transaction()?;
            let n = tx.execute(&format!("DELETE FROM {} WHERE id = ?1 AND {} = ?2", o.table(), o.col()), params![id, o.id()])?;
            sync_owner(&tx, o)?;
            tx.commit()?;
            Ok(n > 0)
        })
        .await
}

/// 清掉全部验证器（关闭两步验证、管理员重置）
pub fn clear_sync(c: &Connection, o: Owner) -> r2d2_sqlite::rusqlite::Result<()> {
    c.execute(&format!("DELETE FROM {} WHERE {} = ?1", o.table(), o.col()), params![o.id()])?;
    c.execute(&format!("UPDATE {} SET totp_pending = NULL WHERE id = ?1", o.owners()), params![o.id()])?;
    sync_owner(c, o)
}

pub async fn clear(st: &St, o: Owner) -> anyhow::Result<()> {
    st.db.call(move |c| clear_sync(c, o)).await
}

/// 管理两步验证（添加 / 删除）时核对验证码的频率限制：每个账号 5 分钟 10 次
pub fn rate_ok(st: &St, o: Owner) -> bool {
    st.rate.check(&format!("totp-manage:{}:{}", o.owners(), o.id()), 10, 300)
}
