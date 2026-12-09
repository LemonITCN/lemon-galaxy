//! 加密库全部条目（JSON 读写）、临时协助连接、RDP 地址准备、两步验证确认。
//!
//! 条目以 JSON 在 ArkTS 与内核之间往返，形状（字段驼峰）：
//! {"id","folderId","sort","updatedAt","data":{"type":"sshHost",...该类型字段}}
//! type：folder / deviceMeta / sshHost / rdpHost / credential / snippet / knownHost / preferences / portForward；
//! SSH 认证 auth：{"type":"password","password"} / {"type":"privateKey","credentialId"} / {"type":"agent"} / {"type":"interactive"}。
//! 没有值的可选字段写 null；保存时缺的字段按空值处理（字符串 ""、数组 []、布尔 false、数字 0、可选 null）。
//! ArkTS 侧类型见 index.d.ts「A1 加密库与协助」一段。

use crate::client::Client;
use crate::session::Peer;
use crate::{core_err, other_err, CoreResult};
use galaxy_ffi as g;
use napi_derive_ohos::napi;
use serde_json::{json, Map, Value};

// ---------------- 内核 → JSON ----------------

fn auth_json(a: &g::SshAuth) -> Value {
    match a {
        g::SshAuth::Password { password } => json!({ "type": "password", "password": password }),
        g::SshAuth::PrivateKey { credential_id } => json!({ "type": "privateKey", "credentialId": credential_id }),
        g::SshAuth::Agent => json!({ "type": "agent" }),
        g::SshAuth::Interactive => json!({ "type": "interactive" }),
    }
}

fn data_json(d: &g::VaultData) -> Value {
    use g::VaultData as D;
    match d {
        D::Folder { name, color, expanded } => json!({ "type": "folder", "name": name, "color": color, "expanded": expanded }),
        D::DeviceMeta { device_id, alias, tags, note, favorite } => {
            json!({ "type": "deviceMeta", "deviceId": device_id, "alias": alias, "tags": tags, "note": note, "favorite": favorite })
        }
        D::SshHost { label, host, port, username, auth, jump_device_id, jump_host_id, tags, note, favorite, terminal_theme } => json!({
            "type": "sshHost",
            "label": label,
            "host": host,
            "port": port,
            "username": username,
            "auth": auth_json(auth),
            "jumpDeviceId": jump_device_id,
            "jumpHostId": jump_host_id,
            "tags": tags,
            "note": note,
            "favorite": favorite,
            "terminalTheme": terminal_theme,
        }),
        D::RdpHost { label, host, port, username, password, domain, jump_device_id, tags, note, favorite } => json!({
            "type": "rdpHost",
            "label": label,
            "host": host,
            "port": port,
            "username": username,
            "password": password,
            "domain": domain,
            "jumpDeviceId": jump_device_id,
            "tags": tags,
            "note": note,
            "favorite": favorite,
        }),
        D::Credential { label, username, password, private_key, passphrase } => json!({
            "type": "credential",
            "label": label,
            "username": username,
            "password": password,
            "privateKey": private_key,
            "passphrase": passphrase,
        }),
        D::Snippet { label, command, tags } => json!({ "type": "snippet", "label": label, "command": command, "tags": tags }),
        D::KnownHost { host, port, key_type, fingerprint } => json!({ "type": "knownHost", "host": host, "port": port, "keyType": key_type, "fingerprint": fingerprint }),
        D::Preferences { json } => json!({ "type": "preferences", "json": json }),
        D::PortForward { label, via_device_id, via_ssh_host_id, local_port, remote_host, remote_port, auto_start, note } => json!({
            "type": "portForward",
            "label": label,
            "viaDeviceId": via_device_id,
            "viaSshHostId": via_ssh_host_id,
            "localPort": local_port,
            "remoteHost": remote_host,
            "remotePort": remote_port,
            "autoStart": auto_start,
            "note": note,
        }),
    }
}

fn entry_json(e: &g::VaultEntry) -> Value {
    json!({ "id": e.id, "folderId": e.folder_id, "sort": e.sort, "updatedAt": e.updated_at, "data": data_json(&e.data) })
}

// ---------------- JSON → 内核 ----------------

fn s(m: &Map<String, Value>, k: &str) -> String {
    m.get(k).and_then(Value::as_str).unwrap_or_default().to_string()
}

fn os(m: &Map<String, Value>, k: &str) -> Option<String> {
    m.get(k).and_then(Value::as_str).map(str::to_string)
}

fn b(m: &Map<String, Value>, k: &str) -> bool {
    m.get(k).and_then(Value::as_bool).unwrap_or(false)
}

fn n(m: &Map<String, Value>, k: &str) -> i64 {
    m.get(k).and_then(|v| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64))).unwrap_or(0)
}

fn port(m: &Map<String, Value>, k: &str) -> CoreResult<u16> {
    let p = n(m, k);
    u16::try_from(p).map_err(|_| other_err(format!("端口 {p} 不对")))
}

fn tags(m: &Map<String, Value>, k: &str) -> Vec<String> {
    m.get(k).and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).map(str::to_string).collect()).unwrap_or_default()
}

fn parse_auth(v: Option<&Value>) -> CoreResult<g::SshAuth> {
    let Some(m) = v.and_then(Value::as_object) else {
        return Ok(g::SshAuth::Password { password: None });
    };
    Ok(match s(m, "type").as_str() {
        "password" | "" => g::SshAuth::Password { password: os(m, "password") },
        "privateKey" => g::SshAuth::PrivateKey { credential_id: s(m, "credentialId") },
        "agent" => g::SshAuth::Agent,
        "interactive" => g::SshAuth::Interactive,
        t => return Err(other_err(format!("不认识的 SSH 认证方式：{t}"))),
    })
}

fn parse_data(v: &Value) -> CoreResult<g::VaultData> {
    use g::VaultData as D;
    let m = v.as_object().ok_or_else(|| other_err("条目缺少 data"))?;
    Ok(match s(m, "type").as_str() {
        "folder" => D::Folder { name: s(m, "name"), color: os(m, "color"), expanded: b(m, "expanded") },
        "deviceMeta" => D::DeviceMeta { device_id: s(m, "deviceId"), alias: os(m, "alias"), tags: tags(m, "tags"), note: s(m, "note"), favorite: b(m, "favorite") },
        "sshHost" => D::SshHost {
            label: s(m, "label"),
            host: s(m, "host"),
            port: port(m, "port")?,
            username: s(m, "username"),
            auth: parse_auth(m.get("auth"))?,
            jump_device_id: os(m, "jumpDeviceId"),
            jump_host_id: os(m, "jumpHostId"),
            tags: tags(m, "tags"),
            note: s(m, "note"),
            favorite: b(m, "favorite"),
            terminal_theme: os(m, "terminalTheme"),
        },
        "rdpHost" => D::RdpHost {
            label: s(m, "label"),
            host: s(m, "host"),
            port: port(m, "port")?,
            username: s(m, "username"),
            password: os(m, "password"),
            domain: os(m, "domain"),
            jump_device_id: os(m, "jumpDeviceId"),
            tags: tags(m, "tags"),
            note: s(m, "note"),
            favorite: b(m, "favorite"),
        },
        "credential" => D::Credential { label: s(m, "label"), username: s(m, "username"), password: os(m, "password"), private_key: os(m, "privateKey"), passphrase: os(m, "passphrase") },
        "snippet" => D::Snippet { label: s(m, "label"), command: s(m, "command"), tags: tags(m, "tags") },
        "knownHost" => D::KnownHost { host: s(m, "host"), port: port(m, "port")?, key_type: s(m, "keyType"), fingerprint: s(m, "fingerprint") },
        "preferences" => D::Preferences { json: s(m, "json") },
        "portForward" => D::PortForward {
            label: s(m, "label"),
            via_device_id: os(m, "viaDeviceId"),
            via_ssh_host_id: os(m, "viaSshHostId"),
            local_port: port(m, "localPort")?,
            remote_host: s(m, "remoteHost"),
            remote_port: port(m, "remotePort")?,
            auto_start: b(m, "autoStart"),
            note: s(m, "note"),
        },
        t => return Err(other_err(format!("不认识的加密库条目类型：{t}"))),
    })
}

fn parse_entry(text: &str) -> CoreResult<g::VaultEntry> {
    let v: Value = serde_json::from_str(text).map_err(|e| other_err(format!("条目 JSON 解析失败：{e}")))?;
    let m = v.as_object().ok_or_else(|| other_err("条目不是 JSON 对象"))?;
    let data = parse_data(m.get("data").unwrap_or(&Value::Null))?;
    Ok(g::VaultEntry { id: s(m, "id"), folder_id: os(m, "folderId"), sort: n(m, "sort"), data, updated_at: 0 })
}

// ---------------- 导出 ----------------

#[napi(object)]
pub struct RdpTargetJs {
    pub label: String,
    /// 远程桌面客户端要连的地址与端口（经设备转发时是 127.0.0.1 上的临时端口）
    pub host: String,
    pub port: u32,
    pub username: String,
    pub domain: Option<String>,
    pub password: Option<String>,
    /// 经设备转发时为真；用完调 closeRdp(forwardId)
    pub forwarded: bool,
    pub forward_id: String,
}

#[napi]
impl Client {
    /// 加密库全部条目（JSON 数组字符串，形状见文件头）。离线时是缓存。
    #[napi]
    pub fn vault_entries(&self) -> String {
        Value::Array(self.inner.vault().iter().map(entry_json).collect()).to_string()
    }

    /// 保存一个条目（id 为空串则新建），返回保存后的条目 JSON（含新 id）。
    #[napi]
    pub async fn vault_save(&self, entry_json_text: String) -> CoreResult<String> {
        let entry = parse_entry(&entry_json_text)?;
        let saved = self.inner.vault_save(entry).await.map_err(core_err)?;
        Ok(entry_json(&saved).to_string())
    }

    #[napi]
    pub async fn vault_delete(&self, id: String) -> CoreResult<()> {
        self.inner.vault_delete(id).await.map_err(core_err)
    }

    /// 临时协助：用对方给的设备码与验证码连上（不在设备列表里的设备）。
    #[napi]
    pub async fn connect_assist(&self, device_code: String, verification_code: String) -> CoreResult<Peer> {
        let s = self.inner.connect_assist(device_code, verification_code).await.map_err(core_err)?;
        Ok(Peer::wrap(s))
    }

    /// 准备连接加密库里的 RDP 主机：设了经由设备时在本机开端口转发。鸿蒙没有系统 RDP 客户端，界面目前不调。
    #[napi]
    pub async fn open_rdp(&self, host_id: String) -> CoreResult<RdpTargetJs> {
        let t = self.inner.open_rdp(host_id).await.map_err(core_err)?;
        Ok(RdpTargetJs {
            label: t.label,
            host: t.host,
            port: t.port as u32,
            username: t.username,
            domain: t.domain,
            password: t.password,
            forwarded: t.forwarded,
            forward_id: t.forward_id,
        })
    }

    /// 关掉 openRdp 开的端口转发。
    #[napi]
    pub fn close_rdp(&self, forward_id: String) {
        self.inner.close_rdp(forward_id)
    }

    /// 两步验证：totpSetup 之后用验证器里的 6 位码确认开启。
    #[napi]
    pub async fn totp_verify(&self, code: String) -> CoreResult<()> {
        self.inner.totp_verify(code).await.map_err(core_err)
    }
}

