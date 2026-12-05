//! 主服务器与从服务器（中转节点）之间的协议，见 docs/protocol.md 6.2。
//!
//! 从服务器只做中转与地址探测，不存账号与设备。加入：主服务器管理员生成一次性加入码，从服务器带着加入码、
//! 自己的节点公钥与证书指纹调 `POST /api/v1/nodes/join`，拿到节点编号。之后从服务器一直连着主服务器的
//! `/api/v1/nodes/ws`（JSON 文本帧，`t` 区分类型），用节点私钥签主服务器给的随机数认证；主服务器经它登记、撤销中转对。

use serde::{Deserialize, Serialize};

/// 签名认证用的域分隔
pub const NODE_AUTH_DOMAIN: &[u8] = b"lemon-galaxy/node-auth/v1";

/// `POST /api/v1/nodes/join` 请求
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct JoinReq {
    pub code: String,
    #[serde(with = "crate::b64")]
    pub pubkey: Vec<u8>,
    /// 对外的主机名或 IP；空时主服务器用这次请求的来源 IP
    #[serde(default)]
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    #[serde(default)]
    pub version: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct JoinResp {
    pub node_id: u32,
    pub name: String,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum NodeMsg {
    /// 主 → 从：连上后先发随机数
    Hello {
        #[serde(with = "crate::b64")]
        nonce: Vec<u8>,
    },
    /// 从 → 主：节点私钥签 `nonce`；顺便报自己的版本、端口与指纹（重新部署换了证书、端口时跟着更新）
    Auth {
        node_id: u32,
        #[serde(with = "crate::b64")]
        signature: Vec<u8>,
        version: String,
        port: u16,
        fingerprint: String,
        /// 对外的主机名；空表示用主服务器看到的来源 IP
        #[serde(default)]
        host: String,
    },
    /// 主 → 从：认证通过，附中转设置
    Ready {
        name: String,
        relay_enabled: bool,
        relay_session_kbps: u64,
    },
    /// 主 → 从：中转设置变了
    Settings {
        relay_enabled: bool,
        relay_session_kbps: u64,
    },
    /// 主 → 从：登记一对中转令牌（两端各一个，16 字节）
    RelayCreate {
        conn_id: crate::ConnId,
        #[serde(with = "crate::b64")]
        token_a: Vec<u8>,
        #[serde(with = "crate::b64")]
        token_b: Vec<u8>,
    },
    /// 从 → 主：登记好了（主服务器等到这个才把节点交给两端）
    RelayCreated {
        conn_id: crate::ConnId,
    },
    /// 主 → 从：连接结束，撤掉这对令牌
    RelayRemove {
        conn_id: crate::ConnId,
    },
    /// 从 → 主：每分钟报一次（中转对数、这一分钟转发的字节数）
    Stats {
        pairs: u32,
        bytes: u64,
    },
    /// 主 → 从：节点被删除、停用或加入作废，断开且不要再连
    Revoked {
        message: String,
    },
}

impl NodeMsg {
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).expect("json")
    }
    pub fn from_json(s: &str) -> Option<Self> {
        serde_json::from_str(s).ok()
    }
}
