//! 工具执行引擎（docs/ai-agent.md 第 4–7 节）。只在主控端运行，供 MCP 使用（docs/mcp.md）。
//!
//! 外部智能体每调用一个工具：确认目标 → 判定风险与档位 → 需要时等用户确认 → 执行 →
//! 结果遮蔽敏感信息、截断后交回调用方。

use crate::redact::redact;
use crate::risk::{self, Decision, Risk, ShellKind};
use galaxy_proto::peer::{DisplayInfo, FileEntry, ImageData, InputEvent, MouseButton, Origin};
use galaxy_proto::{AiMode, Platform};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{oneshot, watch};

pub type BoxFut<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

// ---------------- 对外接口 ----------------

#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum TargetKind {
    Device,
    SshHost,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TargetInfo {
    pub id: String,
    pub name: String,
    pub kind: TargetKind,
    pub platform: Platform,
    pub os: String,
    pub user: String,
    pub shell: String,
    pub gui: bool,
    /// 被控端机主给的 AI 上限
    pub ai_cap: AiMode,
    /// 支持应用操作（docs/computer-use.md）
    #[serde(default)]
    pub computer_use: bool,
}

#[derive(Clone, Debug, Default)]
pub struct CmdResult {
    pub code: Option<i32>,
    pub stdout: String,
    pub stderr: String,
    pub timed_out: bool,
    pub truncated: bool,
    pub duration_ms: u64,
}

/// 工具执行（由主控端的会话实现）。
pub trait Executor: Send + Sync {
    fn targets(&self) -> Vec<TargetInfo>;
    #[allow(clippy::too_many_arguments)]
    fn run_command(&self, target: &str, cmd: &str, cwd: Option<String>, timeout_s: u64, shell: Option<String>, origin: Origin, on_out: Box<dyn Fn(&str) + Send + Sync>, cancel: watch::Receiver<bool>) -> BoxFut<'_, anyhow::Result<CmdResult>>;
    fn read_file(&self, target: &str, path: &str, max_bytes: u64) -> BoxFut<'_, anyhow::Result<Vec<u8>>>;
    fn exists(&self, target: &str, path: &str) -> BoxFut<'_, anyhow::Result<bool>>;
    fn write_file(&self, target: &str, path: &str, data: Vec<u8>, expect_sha256: Option<Vec<u8>>, origin: Origin) -> BoxFut<'_, anyhow::Result<Option<String>>>;
    fn list_dir(&self, target: &str, path: &str) -> BoxFut<'_, anyhow::Result<Vec<FileEntry>>>;
    fn search(&self, target: &str, root: &str, pattern: &str, content: bool) -> BoxFut<'_, anyhow::Result<Vec<FileEntry>>>;
    fn displays(&self, target: &str) -> BoxFut<'_, anyhow::Result<Vec<DisplayInfo>>>;
    fn screenshot(&self, target: &str, display: u32, max_w: u32, max_h: u32) -> BoxFut<'_, anyhow::Result<ImageData>>;
    fn ui_tree(&self, target: &str, display: u32, max_nodes: u32) -> BoxFut<'_, anyhow::Result<String>>;
    fn inject(&self, target: &str, display: u32, events: Vec<InputEvent>, origin: Origin) -> BoxFut<'_, anyhow::Result<()>>;
    fn terminal_open(&self, target: &str, origin: Origin) -> BoxFut<'_, anyhow::Result<String>>;
    fn terminal_send(&self, term: &str, data: Vec<u8>) -> BoxFut<'_, anyhow::Result<()>>;
    fn terminal_read(&self, term: &str) -> BoxFut<'_, anyhow::Result<String>>;
    fn terminal_close(&self, term: &str) -> BoxFut<'_, anyhow::Result<()>>;
    /// 应用操作（docs/computer-use.md）：请求 JSON → (给智能体的文字, 可选窗口截图)
    fn computer_use(&self, _target: &str, _request: String, _origin: Origin) -> BoxFut<'_, anyhow::Result<(String, Option<ImageData>)>> {
        Box::pin(async { anyhow::bail!("这个目标不支持应用操作") })
    }
}

/// 账号里的设备或 SSH 主机（未连接的也列出）。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CatalogItem {
    pub id: String,
    pub name: String,
    pub kind: TargetKind,
    pub platform: Platform,
    pub online: bool,
    /// 给智能体看的补充信息（分组、地址、系统等）
    pub detail: String,
}

/// 账号里的资源：可查询、可按需连接（主控端实现）。不必先选设备，用到时再连。
pub trait Workspace: Send + Sync {
    fn catalog(&self) -> BoxFut<'_, anyhow::Result<Vec<CatalogItem>>>;
    /// 账号数据查询，`kind` 为 snippets / port_forwards / activity，返回给智能体看的文字
    fn query(&self, kind: &str, limit: u32) -> BoxFut<'_, anyhow::Result<String>>;
    /// 连上目标并加入执行器（已连接时直接返回）
    fn connect(&self, target: &str) -> BoxFut<'_, anyhow::Result<()>>;
    /// 远程开机：经同一网络里在线的设备给目标发唤醒包，返回说明文字。
    fn wake(&self, _target: &str) -> BoxFut<'_, anyhow::Result<String>> {
        Box::pin(async { anyhow::bail!("这个客户端不支持远程开机") })
    }
}

/// 外部智能体（MCP 客户端）调用一个工具的结果。
#[derive(Clone, Debug)]
pub struct ExternalResult {
    pub text: String,
    pub image: Option<ImageData>,
    pub is_error: bool,
}

/// 本机与目标之间传文件的上限（整个读进内存）
pub const TRANSFER_MAX: u64 = 256 * 1024 * 1024;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub enum ApprovalDecision {
    AllowOnce,
    AllowSimilar,
    Deny { reason: Option<String> },
    EditAndRun { command: String },
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ToolCallView {
    pub call_id: String,
    pub tool: String,
    pub target_id: String,
    pub target_name: String,
    pub summary: String,
    pub detail: String,
    pub risk: Risk,
    pub risk_reasons: Vec<String>,
    pub model_reason: String,
    pub image: Option<ImageData>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ToolResultView {
    pub ok: bool,
    pub summary: String,
    pub output: String,
    pub image: Option<ImageData>,
    pub denied: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum AgentEvent {
    ToolProposed { call: ToolCallView, needs_approval: bool },
    ToolStarted { call_id: String },
    ToolOutput { call_id: String, text: String },
    ToolFinished { call_id: String, result: ToolResultView },
    SecretRequested { request_id: String, prompt: String, target_id: String },
    Status { running: bool, step: u32 },
    ModeChanged { mode: AiMode, effective: AiMode, until_ms: Option<i64> },
    Error { message: String },
}

pub trait AgentUi: Send + Sync {
    fn event(&self, e: AgentEvent);
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AgentConfig {
    /// 写进 `Origin::Ai` 的会话标识（MCP 为 mcp-<客户端>-<随机>）
    pub conversation_id: String,
    pub mode: AiMode,
    pub trust_minutes: Option<u32>,
}

/// 界面显示用的调用记录。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum AgentMessage {
    Tool { call: ToolCallView, result: Option<ToolResultView> },
}

// ---------------- 实现 ----------------

struct State {
    history: Vec<AgentMessage>,
    mode: AiMode,
    prev_mode: AiMode,
    trust_until: Option<i64>,
    allow_similar: HashSet<String>,
    approvals: HashMap<String, oneshot::Sender<ApprovalDecision>>,
    secrets: HashMap<String, oneshot::Sender<String>>,
    terminals: HashMap<String, String>,
    last_shot: HashMap<String, (u32, u32, u32, u32, u32)>, // target -> (display, img_w, img_h, real_w, real_h)
    /// 最近一次截图 / 读控件树的屏幕，鼠标键盘操作落在这块屏幕上
    last_display: HashMap<String, u32>,
    /// 用户同意过的目标：直接可用，不再单独确认
    authorized: HashSet<String>,
    catalog: Vec<CatalogItem>,
    /// 本对话里用户允许 AI 操作的应用（target + 小写应用名）
    allowed_apps: HashSet<String>,
    /// 正在进行的外部调用（MCP）数
    external_calls: u32,
}

pub struct Agent {
    cfg: AgentConfig,
    exec: Arc<dyn Executor>,
    ws: Option<Arc<dyn Workspace>>,
    ui: Arc<dyn AgentUi>,
    st: Mutex<State>,
    stop_tx: watch::Sender<bool>,
}

/// 外部调用的收尾：正常结束只减计数；中途被丢弃（客户端断开）时先撤销挂着的确认。
struct ExternalGuard {
    agent: Arc<Agent>,
    id: String,
    done: bool,
}

impl Drop for ExternalGuard {
    fn drop(&mut self) {
        if !self.done {
            self.agent.cancel_external(&self.id);
        }
        let last = {
            let mut s = self.agent.st.lock();
            s.external_calls = s.external_calls.saturating_sub(1);
            s.external_calls == 0
        };
        if last {
            self.agent.ui.event(AgentEvent::Status { running: false, step: 0 });
        }
    }
}

fn new_id() -> String {
    uuid::Uuid::new_v4().simple().to_string()[..12].to_string()
}

impl Agent {
    pub fn new(cfg: AgentConfig, exec: Arc<dyn Executor>, ws: Option<Arc<dyn Workspace>>, ui: Arc<dyn AgentUi>) -> Arc<Self> {
        let (stop_tx, _) = watch::channel(false);
        let mode = cfg.mode;
        let trust_until = if mode == AiMode::FullTrust { cfg.trust_minutes.map(|m| galaxy_proto::now_ms() + m as i64 * 60_000) } else { None };
        Arc::new(Self {
            cfg,
            exec,
            ws,
            ui,
            st: Mutex::new(State {
                history: vec![],
                mode,
                prev_mode: AiMode::ConfirmDangerous,
                trust_until,
                allow_similar: HashSet::new(),
                approvals: HashMap::new(),
                secrets: HashMap::new(),
                terminals: HashMap::new(),
                last_shot: HashMap::new(),
                last_display: HashMap::new(),
                authorized: HashSet::new(),
                catalog: vec![],
                allowed_apps: HashSet::new(),
                external_calls: 0,
            }),
            stop_tx,
        })
    }

    pub fn id(&self) -> String {
        self.cfg.conversation_id.clone()
    }

    pub fn messages(&self) -> Vec<AgentMessage> {
        self.st.lock().history.clone()
    }

    /// 当前对用户生效的档位（考虑完全信任时限）。
    fn current_mode(&self) -> AiMode {
        let mut s = self.st.lock();
        if let Some(until) = s.trust_until {
            if galaxy_proto::now_ms() > until {
                s.mode = s.prev_mode;
                s.trust_until = None;
                let m = s.mode;
                drop(s);
                self.ui.event(AgentEvent::ModeChanged { mode: m, effective: m, until_ms: None });
                return m;
            }
        }
        s.mode
    }

    pub fn set_mode(&self, mode: AiMode, trust_minutes: Option<u32>) {
        let until = {
            let mut s = self.st.lock();
            if mode == AiMode::FullTrust && s.mode != AiMode::FullTrust {
                s.prev_mode = s.mode;
            }
            s.mode = mode;
            s.trust_until = if mode == AiMode::FullTrust { trust_minutes.map(|m| galaxy_proto::now_ms() + m as i64 * 60_000) } else { None };
            s.trust_until
        };
        self.ui.event(AgentEvent::ModeChanged { mode, effective: mode, until_ms: until });
    }

    pub fn stop(&self) {
        let _ = self.stop_tx.send(true);
        let mut s = self.st.lock();
        for (_, tx) in s.approvals.drain() {
            let _ = tx.send(ApprovalDecision::Deny { reason: Some("用户停止了任务".into()) });
        }
        s.secrets.clear();
    }

    pub fn decide(&self, call_id: &str, d: ApprovalDecision) {
        if let Some(tx) = self.st.lock().approvals.remove(call_id) {
            let _ = tx.send(d);
        }
    }

    pub fn provide_secret(&self, request_id: &str, secret: String) {
        if let Some(tx) = self.st.lock().secrets.remove(request_id) {
            let _ = tx.send(secret);
        }
    }

    async fn refresh_catalog(&self) {
        if let Some(ws) = &self.ws {
            if let Ok(c) = ws.catalog().await {
                self.st.lock().catalog = c;
            }
        }
    }

    /// 外部智能体（MCP 客户端）调用一个工具：走目标确认、风险判定、档位与确认卡片。
    /// 可以并发；调用方丢弃这个 future（客户端断开）即取消，挂着的确认随之撤销。
    pub async fn call_external(self: &Arc<Self>, name: &str, args: Value) -> ExternalResult {
        let id = new_id();
        let first = {
            let mut s = self.st.lock();
            s.external_calls += 1;
            s.external_calls == 1
        };
        if first {
            // 界面点过「停止」后，新的调用照常进行
            let _ = self.stop_tx.send(false);
            self.ui.event(AgentEvent::Status { running: true, step: 0 });
        }
        let mut guard = ExternalGuard { agent: self.clone(), id: id.clone(), done: false };
        let args = if args.is_object() { args } else { json!({}) };
        let (text, image) = self.handle_tool(&id, name, &args.to_string()).await;
        guard.done = true;
        drop(guard);
        let is_error = match self.result_ok(&id) {
            Some(ok) => !ok,
            None => name != "wait",
        };
        self.trim_history(500);
        let (red, n) = redact(&text);
        let mut text = truncate(&red, 64 * 1024);
        if n > 0 {
            text.push_str(&format!("\n[已遮蔽 {n} 处敏感信息]"));
        }
        ExternalResult { text, image, is_error }
    }

    fn result_ok(&self, id: &str) -> Option<bool> {
        self.st.lock().history.iter().rev().find_map(|m| match m {
            AgentMessage::Tool { call, result } if call.call_id == id => Some(result.as_ref().map(|r| r.ok).unwrap_or(false)),
            _ => None,
        })
    }

    /// 界面记录只留最近若干条
    fn trim_history(&self, keep: usize) {
        let mut s = self.st.lock();
        let n = s.history.len();
        if n > keep {
            s.history.drain(..n - keep);
        }
    }

    /// 外部调用被取消（客户端断开）：撤销这一步挂着的确认，界面上的卡片标成已取消。
    fn cancel_external(&self, id: &str) {
        let pending: Vec<String> = {
            let mut s = self.st.lock();
            let keys: Vec<String> = s.approvals.keys().filter(|k| k.as_str() == id || k.starts_with(&format!("{id}-"))).cloned().collect();
            for k in &keys {
                s.approvals.remove(k);
            }
            s.history
                .iter()
                .filter_map(|m| match m {
                    AgentMessage::Tool { call, result: None } if call.call_id == id || call.call_id.starts_with(&format!("{id}-")) => Some(call.call_id.clone()),
                    _ => None,
                })
                .collect()
        };
        for cid in pending {
            self.finish_tool(&cid, ToolResultView { ok: false, summary: "调用方已取消".into(), output: String::new(), image: None, denied: true });
        }
    }

    fn target(&self, id: &str) -> Option<TargetInfo> {
        let all = self.exec.targets();
        if all.len() == 1 && id.is_empty() {
            return all.into_iter().next();
        }
        all.into_iter().find(|t| t.id == id || t.name == id)
    }

    fn origin(&self, step_id: &str) -> Origin {
        Origin::Ai { conversation: self.cfg.conversation_id.clone(), step: step_id.bytes().fold(0u32, |a, b| a.wrapping_mul(31).wrapping_add(b as u32)) }
    }

    /// 判定 → 必要时确认 → 执行。返回交给调用方的文字与可选的截图。
    async fn handle_tool(self: &Arc<Self>, id: &str, name: &str, args_s: &str) -> (String, Option<ImageData>) {
        let mut args: Value = match serde_json::from_str(args_s) {
            Ok(v) => v,
            Err(e) => return (format!("参数不是合法 JSON：{e}"), None),
        };
        let model_reason = args["reason"].as_str().unwrap_or("").to_string();
        let self_risk = match args["risk"].as_str() {
            Some("high") => Risk::Dangerous,
            Some("medium") => Risk::Normal,
            _ => Risk::Read,
        };

        // 不需要目标设备的工具
        match name {
            "wait" => {
                let s = args["seconds"].as_f64().unwrap_or(1.0).clamp(0.1, 30.0);
                tokio::time::sleep(Duration::from_secs_f64(s)).await;
                return (format!("已等待 {s} 秒"), None);
            }
            "list_devices" | "list_snippets" | "list_port_forwards" | "recent_activity" if self.ws.is_some() => {
                return (self.account_tool(id, name, &args).await, None);
            }
            "wake_device" if self.ws.is_some() => return (self.wake_tool(id, &args).await, None),
            _ => {}
        }

        let tid = args["target"].as_str().unwrap_or("").to_string();
        let target = match self.target(&tid) {
            Some(t) => t,
            None if self.ws.is_some() => match self.ensure_target(id, &tid, &model_reason).await {
                Ok(t) => t,
                Err(msg) => return (msg, None),
            },
            None => return (format!("找不到目标设备 {tid}，可用的 target：{}", self.exec.targets().iter().map(|t| t.id.clone()).collect::<Vec<_>>().join(", ")), None),
        };

        // 风险判定
        let shell_kind = if target.platform == Platform::Windows { if args["shell"].as_str() == Some("cmd") { ShellKind::Cmd } else { ShellKind::PowerShell } } else { ShellKind::Posix };
        let (mut assess, summary, detail) = match name {
            "run_command" => {
                let c = args["command"].as_str().unwrap_or("").to_string();
                (risk::assess_command(&c, shell_kind), c.clone(), c)
            }
            "system_info" => (risk::Assessment { level: Risk::Read, reasons: vec![], commands: vec![] }, "查看系统概况".into(), String::new()),
            n if n.starts_with("app_") => {
                let app = args["app"].as_str().unwrap_or("").to_string();
                let mut a = match n {
                    "app_list" | "app_state" => risk::Assessment { level: Risk::Read, reasons: vec![], commands: vec![] },
                    "app_click" => risk::assess_click(args["target_label"].as_str()),
                    "app_key" => risk::assess_keys(args["key"].as_str().unwrap_or("")),
                    _ => risk::Assessment { level: Risk::Normal, reasons: vec![], commands: vec![] },
                };
                if let Some(why) = risk::forbidden_app(&app) {
                    a.level = Risk::Forbidden;
                    a.reasons.push(why);
                }
                let el = args["element"].as_u64().map(|e| format!(" [{e}]")).unwrap_or_default();
                let pos = if args["x"].is_number() { format!(" ({}, {})", args["x"], args["y"]) } else { String::new() };
                let summary = match n {
                    "app_list" => "查看正在运行的应用".to_string(),
                    "app_state" => format!("查看「{app}」的界面"),
                    "app_click" => format!("在「{app}」点击{el}{pos}{}", args["target_label"].as_str().filter(|l| !l.is_empty()).map(|l| format!("「{l}」")).unwrap_or_default()),
                    "app_set_value" => format!("在「{app}」填写{el}"),
                    "app_type" => format!("在「{app}」输入文字（{} 个字符）", args["text"].as_str().unwrap_or("").chars().count()),
                    "app_key" => format!("在「{app}」按 {}", args["key"].as_str().unwrap_or("")),
                    "app_scroll" => format!("在「{app}」{}滚动", match args["direction"].as_str() { Some("up") => "向上", Some("left") => "向左", Some("right") => "向右", _ => "向下" }),
                    "app_action" => format!("在「{app}」执行 {}{el}", args["name"].as_str().unwrap_or("")),
                    _ => format!("启动「{app}」"),
                };
                let detail = match n {
                    "app_type" => truncate(args["text"].as_str().unwrap_or(""), 500),
                    "app_set_value" => truncate(args["value"].as_str().unwrap_or(""), 500),
                    _ => String::new(),
                };
                (a, summary, detail)
            }
            "read_file" | "list_dir" | "search_files" | "terminal_read" | "screenshot" | "ui_tree" | "terminal_close" => {
                let p = args["path"].as_str().or(args["root"].as_str()).unwrap_or("").to_string();
                let a = if name == "read_file" { risk::assess_file(risk::FileAction::Read, &p) } else { risk::Assessment { level: Risk::Read, reasons: vec![], commands: vec![] } };
                (a, format!("{name} {p}").trim().to_string(), p)
            }
            "write_file" | "edit_file" => {
                let p = args["path"].as_str().unwrap_or("").to_string();
                let exists = self.exec.exists(&target.id, &p).await.unwrap_or(false);
                let det = if name == "edit_file" {
                    format!("--- 原文\n{}\n+++ 改为\n{}", args["old_text"].as_str().unwrap_or(""), args["new_text"].as_str().unwrap_or(""))
                } else {
                    truncate(args["content"].as_str().unwrap_or(""), 4000)
                };
                (risk::assess_file(risk::FileAction::Write { exists }, &p), format!("{} {p}", if name == "edit_file" { "修改" } else { "写入" }), det)
            }
            "terminal_open" => (risk::Assessment { level: Risk::Normal, reasons: vec![], commands: vec![] }, "打开交互式终端".into(), String::new()),
            "list_displays" => (risk::Assessment { level: Risk::Read, reasons: vec![], commands: vec![] }, "查看屏幕列表".into(), String::new()),
            "upload_file" => {
                let p = args["path"].as_str().unwrap_or("").to_string();
                let local = args["local_path"].as_str().unwrap_or("").to_string();
                let exists = self.exec.exists(&target.id, &p).await.unwrap_or(false);
                (risk::assess_file(risk::FileAction::Write { exists }, &p), format!("上传本机 {local} → {p}"), local)
            }
            "download_file" => {
                let p = args["path"].as_str().unwrap_or("").to_string();
                let local = args["local_path"].as_str().unwrap_or("").to_string();
                let mut a = risk::assess_file(risk::FileAction::Read, &p);
                if a.level < Risk::Forbidden && expand_local(&local).map(|x| x.exists()).unwrap_or(false) {
                    a.level = a.level.max(Risk::Dangerous);
                    a.reasons.push("会覆盖本机上已有的文件".into());
                }
                (a, format!("下载 {p} → 本机 {local}"), p)
            }
            "terminal_send" => {
                let k = args["keys"].as_str().unwrap_or("").to_string();
                // 发到交互终端的文字按命令判定
                let line = k.replace("<Enter>", "\n");
                let a = risk::assess_command(line.trim(), shell_kind);
                (risk::Assessment { level: a.level.max(Risk::Normal), ..a }, format!("终端输入：{k}"), k)
            }
            "mouse" => {
                let label = args["target_label"].as_str();
                let act = args["action"].as_str().unwrap_or("click");
                (risk::assess_click(label), format!("鼠标 {act} ({}, {}){}", args["x"], args["y"], label.map(|l| format!("「{l}」")).unwrap_or_default()), String::new())
            }
            "keyboard" => {
                if let Some(k) = args["key"].as_str() {
                    (risk::assess_keys(k), format!("按键 {k}"), String::new())
                } else {
                    let t = args["type"].as_str().unwrap_or("");
                    (risk::Assessment { level: Risk::Normal, reasons: vec![], commands: vec![] }, format!("输入文字（{} 个字符）", t.chars().count()), truncate(t, 500))
                }
            }
            "request_secret" => (risk::Assessment { level: Risk::Normal, reasons: vec![], commands: vec![] }, format!("请求输入密码：{}", args["prompt"].as_str().unwrap_or("")), String::new()),
            other => return (format!("不支持的工具 {other}"), None),
        };
        // 模型自评只能往高调
        if self_risk > assess.level && assess.level < Risk::Forbidden {
            assess.level = self_risk.max(assess.level);
            assess.reasons.push("模型自评风险较高".into());
        }

        // 按应用授权：本对话第一次操作某个应用先问（完全信任档不问）
        if name.starts_with("app_") && name != "app_list" && assess.level != Risk::Forbidden {
            let app = args["app"].as_str().unwrap_or("").trim().to_lowercase();
            if !app.is_empty() {
                if let Err(msg) = self.ensure_app(id, &target, &app, args["app"].as_str().unwrap_or(""), &model_reason).await {
                    return (msg, None);
                }
            }
        }
        let user_mode = self.current_mode();
        let effective = AiMode::strictest(&[user_mode, target.ai_cap]);
        let similar_key = format!("{name}:{}:{}", target.id, assess.commands.first().and_then(|c| c.first()).cloned().unwrap_or_default());
        let mut decision = risk::decide(effective, assess.level);
        if decision == Decision::Ask && self.st.lock().allow_similar.contains(&similar_key) {
            decision = Decision::Allow;
        }
        let view = ToolCallView {
            call_id: id.to_string(),
            tool: name.to_string(),
            target_id: target.id.clone(),
            target_name: target.name.clone(),
            summary: summary.clone(),
            detail: detail.clone(),
            risk: assess.level,
            risk_reasons: assess.reasons.clone(),
            model_reason: model_reason.clone(),
            image: None,
        };
        self.st.lock().history.push(AgentMessage::Tool { call: view.clone(), result: None });

        match decision {
            Decision::Deny(why) => {
                self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: false });
                let r = ToolResultView { ok: false, summary: format!("已拒绝：{why}"), output: String::new(), image: None, denied: true };
                self.finish_tool(id, r.clone());
                return (format!("被拒绝：{why}"), None);
            }
            Decision::Ask => {
                // 先登记再通知界面：界面可能在回调里立刻作答
                let (tx, rx) = oneshot::channel();
                self.st.lock().approvals.insert(id.to_string(), tx);
                self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: true });
                match self.wait(rx).await {
                    Some(ApprovalDecision::AllowOnce) => {}
                    Some(ApprovalDecision::AllowSimilar) => {
                        self.st.lock().allow_similar.insert(similar_key);
                    }
                    Some(ApprovalDecision::EditAndRun { command }) if name == "run_command" => {
                        let a2 = risk::assess_command(&command, shell_kind);
                        if a2.level == Risk::Forbidden {
                            let r = ToolResultView { ok: false, summary: "修改后的命令属于绝对禁止的操作".into(), output: String::new(), image: None, denied: true };
                            self.finish_tool(id, r);
                            return ("被拒绝：修改后的命令属于绝对禁止的操作".into(), None);
                        }
                        args["command"] = json!(command);
                    }
                    Some(ApprovalDecision::Deny { reason }) => {
                        let why = reason.unwrap_or_default();
                        let r = ToolResultView { ok: false, summary: "用户拒绝".into(), output: why.clone(), image: None, denied: true };
                        self.finish_tool(id, r);
                        return (if why.is_empty() { "用户拒绝了这一步".into() } else { format!("用户拒绝了这一步，理由：{why}") }, None);
                    }
                    _ => {
                        let r = ToolResultView { ok: false, summary: "未获准执行".into(), output: String::new(), image: None, denied: true };
                        self.finish_tool(id, r);
                        return ("用户没有批准（任务已停止）".into(), None);
                    }
                }
            }
            Decision::Allow => {
                self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: false });
            }
        }

        self.ui.event(AgentEvent::ToolStarted { call_id: id.to_string() });
        let res = self.execute(id, name, &args, &target).await;
        match res {
            Ok((text, img, summary)) => {
                let r = ToolResultView { ok: true, summary, output: truncate(&text, 64 * 1024), image: img.clone(), denied: false };
                self.finish_tool(id, r);
                (text, img)
            }
            Err(e) => {
                let msg = e.to_string();
                let r = ToolResultView { ok: false, summary: msg.clone(), output: String::new(), image: None, denied: msg.contains("禁止") || msg.contains("只读") };
                self.finish_tool(id, r);
                (format!("执行失败：{msg}"), None)
            }
        }
    }

    /// 远程开机：只读档拒绝，其余档直接发（唤醒包不改变任何数据）。
    async fn wake_tool(&self, id: &str, args: &Value) -> String {
        let tid = args["target"].as_str().unwrap_or("").to_string();
        let name = self.st.lock().catalog.iter().find(|c| c.id == tid || c.name == tid).map(|c| c.name.clone()).unwrap_or_else(|| tid.clone());
        let view = ToolCallView { call_id: id.to_string(), tool: "wake_device".into(), target_id: tid.clone(), target_name: name.clone(), summary: format!("远程开机 {name}"), detail: String::new(), risk: Risk::Normal, risk_reasons: vec![], model_reason: args["reason"].as_str().unwrap_or("").to_string(), image: None };
        self.st.lock().history.push(AgentMessage::Tool { call: view.clone(), result: None });
        self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: false });
        if matches!(self.current_mode(), AiMode::Off | AiMode::ReadOnly) {
            self.finish_tool(id, ToolResultView { ok: false, summary: "已拒绝：当前为只读模式".into(), output: String::new(), image: None, denied: true });
            return "被拒绝：当前为只读模式".into();
        }
        self.ui.event(AgentEvent::ToolStarted { call_id: id.to_string() });
        let Some(ws) = self.ws.clone() else { return "不支持".into() };
        match ws.wake(&tid).await {
            Ok(t) => {
                self.finish_tool(id, ToolResultView { ok: true, summary: "已发送唤醒包".into(), output: t.clone(), image: None, denied: false });
                t
            }
            Err(e) => {
                let msg = e.to_string();
                self.finish_tool(id, ToolResultView { ok: false, summary: msg.clone(), output: String::new(), image: None, denied: false });
                format!("远程开机失败：{msg}")
            }
        }
    }

    /// 账号数据查询（只读，不需要确认）。界面上也显示成一张工具卡片。
    async fn account_tool(&self, id: &str, name: &str, args: &Value) -> String {
        let summary = match name {
            "list_devices" => "查看设备与主机",
            "list_snippets" => "查看命令片段",
            "list_port_forwards" => "查看端口映射",
            _ => "查看连接记录",
        };
        let view = ToolCallView { call_id: id.to_string(), tool: name.to_string(), target_id: String::new(), target_name: String::new(), summary: summary.into(), detail: String::new(), risk: Risk::Read, risk_reasons: vec![], model_reason: args["reason"].as_str().unwrap_or("").to_string(), image: None };
        self.st.lock().history.push(AgentMessage::Tool { call: view.clone(), result: None });
        self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: false });
        self.ui.event(AgentEvent::ToolStarted { call_id: id.to_string() });
        let Some(ws) = self.ws.clone() else { return "不支持".into() };
        let r: anyhow::Result<(String, String)> = async {
            match name {
                "list_devices" => {
                    let c = ws.catalog().await?;
                    let connected: HashSet<String> = self.exec.targets().into_iter().map(|t| t.id).collect();
                    let mut out = String::new();
                    for x in &c {
                        out.push_str(&format!(
                            "id={}\t{}\t{}\t{}\t{}{}{}\n",
                            x.id,
                            x.name,
                            match x.kind { TargetKind::Device => "设备", TargetKind::SshHost => "SSH 主机" },
                            x.platform.as_str(),
                            if x.online { "在线" } else { "离线" },
                            if connected.contains(&x.id) { "\t已连接" } else { "" },
                            if x.detail.is_empty() { String::new() } else { format!("\t{}", x.detail) }
                        ));
                    }
                    let n = c.len();
                    self.st.lock().catalog = c;
                    Ok((if out.is_empty() { "账号里还没有设备或主机".into() } else { out }, format!("{n} 项")))
                }
                _ => {
                    let kind = match name { "list_snippets" => "snippets", "list_port_forwards" => "port_forwards", _ => "activity" };
                    let limit = args["limit"].as_u64().unwrap_or(50).clamp(1, 200) as u32;
                    let t = ws.query(kind, limit).await?;
                    let n = t.lines().filter(|l| !l.trim().is_empty()).count();
                    Ok((if t.trim().is_empty() { "（没有记录）".into() } else { t }, format!("{n} 条")))
                }
            }
        }
        .await;
        match r {
            Ok((text, summary)) => {
                self.finish_tool(id, ToolResultView { ok: true, summary, output: truncate(&text, 64 * 1024), image: None, denied: false });
                text
            }
            Err(e) => {
                let msg = e.to_string();
                self.finish_tool(id, ToolResultView { ok: false, summary: msg.clone(), output: String::new(), image: None, denied: false });
                format!("查询失败：{msg}")
            }
        }
    }

    /// 本对话第一次操作某个应用：请用户同意（完全信任档直接放行）。
    async fn ensure_app(&self, call_id: &str, target: &TargetInfo, key: &str, app: &str, model_reason: &str) -> Result<(), String> {
        let k = format!("{}:{key}", target.id);
        let effective = AiMode::strictest(&[self.current_mode(), target.ai_cap]);
        if self.st.lock().allowed_apps.contains(&k) || effective == AiMode::FullTrust {
            return Ok(());
        }
        if matches!(effective, AiMode::Off) {
            return Err("当前档位不允许 AI 操作".into());
        }
        let use_id = format!("{call_id}-app");
        let view = ToolCallView {
            call_id: use_id.clone(),
            tool: "use_app".into(),
            target_id: target.id.clone(),
            target_name: target.name.clone(),
            summary: format!("AI 想操作「{app}」"),
            detail: format!("允许后，本对话里 AI 可以读取「{app}」的界面并在里面点击、输入（不会占用你的鼠标键盘）"),
            risk: Risk::Normal,
            risk_reasons: vec!["本对话第一次操作这个应用".into()],
            model_reason: model_reason.to_string(),
            image: None,
        };
        self.st.lock().history.push(AgentMessage::Tool { call: view.clone(), result: None });
        // 先登记再通知界面：界面可能在回调里立刻作答
        let (tx, rx) = oneshot::channel();
        self.st.lock().approvals.insert(use_id.clone(), tx);
        self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: true });
        match self.wait(rx).await {
            Some(ApprovalDecision::Deny { reason }) => {
                let why = reason.unwrap_or_default();
                self.finish_tool(&use_id, ToolResultView { ok: false, summary: "用户拒绝".into(), output: why.clone(), image: None, denied: true });
                Err(if why.is_empty() { format!("用户不同意操作「{app}」") } else { format!("用户不同意操作「{app}」，理由：{why}") })
            }
            Some(_) => {
                self.st.lock().allowed_apps.insert(k);
                self.finish_tool(&use_id, ToolResultView { ok: true, summary: "已允许".into(), output: String::new(), image: None, denied: false });
                Ok(())
            }
            None => {
                self.finish_tool(&use_id, ToolResultView { ok: false, summary: "未获准".into(), output: String::new(), image: None, denied: true });
                Err("用户没有批准（任务已停止）".into())
            }
        }
    }

    /// 设备还没连上：在账号里找到它，没被用户引用过的先请用户同意，然后连接。
    async fn ensure_target(&self, call_id: &str, tid: &str, model_reason: &str) -> Result<TargetInfo, String> {
        let find = |c: &[CatalogItem]| c.iter().find(|x| x.id == tid || x.name == tid || x.name.eq_ignore_ascii_case(tid)).cloned();
        let mut item = find(&self.st.lock().catalog);
        if item.is_none() {
            self.refresh_catalog().await;
            item = find(&self.st.lock().catalog);
        }
        let Some(item) = item else {
            return Err(format!("找不到设备或主机「{tid}」，先用 list_devices 查看可用的 id"));
        };
        let use_id = format!("{call_id}-use");
        let authorized = self.st.lock().authorized.contains(&item.id);
        let effective = self.current_mode();
        let needs = !authorized && effective != AiMode::FullTrust;
        let view = ToolCallView {
            call_id: use_id.clone(),
            tool: "use_target".into(),
            target_id: item.id.clone(),
            target_name: item.name.clone(),
            summary: format!("连接 {}", item.name),
            detail: item.detail.clone(),
            risk: Risk::Read,
            risk_reasons: if needs { vec!["对话里没有引用这台设备".into()] } else { vec![] },
            model_reason: model_reason.to_string(),
            image: None,
        };
        self.st.lock().history.push(AgentMessage::Tool { call: view.clone(), result: None });
        let rx = if needs {
            let (tx, rx) = oneshot::channel();
            self.st.lock().approvals.insert(use_id.clone(), tx);
            Some(rx)
        } else {
            None
        };
        // 先登记再通知界面：界面可能在回调里立刻作答
        self.ui.event(AgentEvent::ToolProposed { call: view, needs_approval: needs });
        if needs {
            match self.wait(rx.expect("rx")).await {
                Some(ApprovalDecision::AllowOnce) | Some(ApprovalDecision::AllowSimilar) | Some(ApprovalDecision::EditAndRun { .. }) => {}
                Some(ApprovalDecision::Deny { reason }) => {
                    let why = reason.unwrap_or_default();
                    self.finish_tool(&use_id, ToolResultView { ok: false, summary: "用户拒绝".into(), output: why.clone(), image: None, denied: true });
                    return Err(if why.is_empty() { format!("用户不同意使用「{}」", item.name) } else { format!("用户不同意使用「{}」，理由：{why}", item.name) });
                }
                None => {
                    self.finish_tool(&use_id, ToolResultView { ok: false, summary: "未获准".into(), output: String::new(), image: None, denied: true });
                    return Err("用户没有批准（任务已停止）".into());
                }
            }
            self.st.lock().authorized.insert(item.id.clone());
        }
        self.ui.event(AgentEvent::ToolStarted { call_id: use_id.clone() });
        let ws = self.ws.clone().expect("ws");
        if let Err(e) = ws.connect(&item.id).await {
            let msg = e.to_string();
            self.finish_tool(&use_id, ToolResultView { ok: false, summary: msg.clone(), output: String::new(), image: None, denied: false });
            return Err(format!("连接「{}」失败：{msg}", item.name));
        }
        match self.target(&item.id) {
            Some(t) => {
                self.finish_tool(&use_id, ToolResultView { ok: true, summary: "已连接".into(), output: String::new(), image: None, denied: false });
                Ok(t)
            }
            None => {
                self.finish_tool(&use_id, ToolResultView { ok: false, summary: "连接后没有找到目标".into(), output: String::new(), image: None, denied: false });
                Err(format!("连接「{}」失败", item.name))
            }
        }
    }

    fn finish_tool(&self, id: &str, r: ToolResultView) {
        {
            let mut s = self.st.lock();
            for AgentMessage::Tool { call, result } in s.history.iter_mut().rev() {
                if call.call_id == id {
                    *result = Some(r.clone());
                    break;
                }
            }
        }
        self.ui.event(AgentEvent::ToolFinished { call_id: id.to_string(), result: r });
    }

    async fn wait<T>(&self, rx: oneshot::Receiver<T>) -> Option<T> {
        let mut stop = self.stop_tx.subscribe();
        tokio::select! {
            r = rx => r.ok(),
            _ = async { loop { if *stop.borrow() { break; } if stop.changed().await.is_err() { futures::future::pending::<()>().await; } } } => None,
        }
    }

    async fn execute(self: &Arc<Self>, id: &str, name: &str, a: &Value, t: &TargetInfo) -> anyhow::Result<(String, Option<ImageData>, String)> {
        let origin = self.origin(id);
        let s = |k: &str| a[k].as_str().unwrap_or("").to_string();
        match name {
            n if n.starts_with("app_") => {
                let action = match n {
                    "app_list" => "list_apps",
                    "app_state" => "get_app_state",
                    "app_click" => "click",
                    "app_set_value" => "set_value",
                    "app_type" => "type_text",
                    "app_key" => "press_key",
                    "app_scroll" => "scroll",
                    "app_action" => "perform_action",
                    _ => "open_app",
                };
                let mut req = serde_json::Map::new();
                req.insert("action".into(), json!(action));
                for k in ["app", "window", "max_nodes", "element", "x", "y", "count", "button", "value", "text", "replace", "key", "direction", "pages", "name"] {
                    if !a[k].is_null() {
                        req.insert(k.into(), a[k].clone());
                    }
                }
                let (text, img) = self.exec.computer_use(&t.id, Value::Object(req).to_string(), origin).await?;
                if let Some(err) = text.strip_prefix("错误：") {
                    anyhow::bail!("{err}");
                }
                let summary = text.lines().next().unwrap_or("").chars().take(80).collect::<String>();
                Ok((text, img, summary))
            }
            "list_displays" => {
                let ds = self.exec.displays(&t.id).await?;
                let mut out = String::new();
                for d in &ds {
                    out.push_str(&format!("display={}\t{}\t{}x{}\t缩放 {}{}{}\n", d.id, d.name, d.width, d.height, d.scale, if d.primary { "\t主屏" } else { "" }, if d.is_virtual { "\t虚拟屏" } else { "" }));
                }
                let n = ds.len();
                Ok((if out.is_empty() { "没有可用的屏幕（可能没有图形界面）".into() } else { out }, None, format!("{n} 块屏幕")))
            }
            "upload_file" => {
                let local = expand_local(&s("local_path")).ok_or_else(|| anyhow::anyhow!("local_path 要写本机的绝对路径"))?;
                let meta = tokio::fs::metadata(&local).await.map_err(|e| anyhow::anyhow!("读不到本机文件 {}：{e}", local.display()))?;
                anyhow::ensure!(meta.is_file(), "{} 不是文件", local.display());
                anyhow::ensure!(meta.len() <= TRANSFER_MAX, "文件 {} 字节，超过单次上限 {} MB", meta.len(), TRANSFER_MAX >> 20);
                let data = tokio::fs::read(&local).await?;
                let n = data.len();
                let backup = self.exec.write_file(&t.id, &s("path"), data, None, origin).await?;
                let note = backup.map(|b| format!("（原文件已备份到 {b}）")).unwrap_or_default();
                Ok((format!("已上传 {n} 字节到 {}{note}", s("path")), None, format!("{n} 字节")))
            }
            "download_file" => {
                let local = expand_local(&s("local_path")).ok_or_else(|| anyhow::anyhow!("local_path 要写本机的绝对路径"))?;
                let data = self.exec.read_file(&t.id, &s("path"), TRANSFER_MAX + 1).await?;
                anyhow::ensure!((data.len() as u64) <= TRANSFER_MAX, "文件超过单次上限 {} MB", TRANSFER_MAX >> 20);
                if let Some(dir) = local.parent() {
                    tokio::fs::create_dir_all(dir).await?;
                }
                let n = data.len();
                tokio::fs::write(&local, data).await.map_err(|e| anyhow::anyhow!("写不了本机文件 {}：{e}", local.display()))?;
                Ok((format!("已下载 {n} 字节到本机 {}", local.display()), None, format!("{n} 字节")))
            }
            "system_info" => {
                let (script, shell) = if t.platform == Platform::Windows { (SYSINFO_WIN, Some("powershell.exe".to_string())) } else { (SYSINFO_POSIX, None) };
                let r = self.exec.run_command(&t.id, script, None, 40, shell, origin, Box::new(|_| {}), self.stop_tx.subscribe()).await?;
                let mut out = r.stdout;
                if out.trim().is_empty() {
                    out = format!("（没有取到信息）{}", r.stderr);
                }
                Ok((out, None, "已获取".into()))
            }
            "run_command" => {
                let ui = self.ui.clone();
                let cid = id.to_string();
                let on_out = Box::new(move |chunk: &str| ui.event(AgentEvent::ToolOutput { call_id: cid.clone(), text: chunk.to_string() }));
                let timeout = a["timeout_s"].as_u64().unwrap_or(120).clamp(1, 1800);
                let shell = a["shell"].as_str().map(|x| if x.eq_ignore_ascii_case("cmd") { "cmd.exe".to_string() } else if x.to_ascii_lowercase().contains("powershell") { "powershell.exe".to_string() } else { x.to_string() });
                let r = self.exec.run_command(&t.id, &s("command"), a["cwd"].as_str().map(String::from), timeout, shell, origin, on_out, self.stop_tx.subscribe()).await?;
                let mut out = String::new();
                if !r.stdout.is_empty() {
                    out.push_str(&r.stdout);
                }
                if !r.stderr.is_empty() {
                    if !out.is_empty() {
                        out.push('\n');
                    }
                    out.push_str("[stderr]\n");
                    out.push_str(&r.stderr);
                }
                let mut tail = format!("\n[退出码 {}{}{}，{} ms]", r.code.map(|c| c.to_string()).unwrap_or_else(|| "无".into()), if r.timed_out { "，超时被终止" } else { "" }, if r.truncated { "，输出过长已截断" } else { "" }, r.duration_ms);
                if out.trim().is_empty() {
                    tail = format!("（无输出）{tail}");
                }
                out.push_str(&tail);
                let summary = format!("退出码 {}", r.code.map(|c| c.to_string()).unwrap_or_else(|| "无".into()));
                Ok((out, None, summary))
            }
            "read_file" => {
                let data = self.exec.read_file(&t.id, &s("path"), 4 * 1024 * 1024).await?;
                if data.iter().take(8000).filter(|b| **b == 0).count() > 0 {
                    return Ok((format!("这是二进制文件（{} 字节），不显示内容", data.len()), None, "二进制文件".into()));
                }
                let text = String::from_utf8_lossy(&data).to_string();
                let lines: Vec<&str> = text.lines().collect();
                let start = a["start_line"].as_u64().unwrap_or(1).max(1) as usize;
                let end = a["end_line"].as_u64().map(|x| x as usize).unwrap_or(lines.len()).min(lines.len());
                let mut out = String::new();
                for (i, l) in lines.iter().enumerate().take(end).skip(start - 1) {
                    out.push_str(&format!("{:>5}  {}\n", i + 1, l));
                }
                Ok((format!("{}（共 {} 行）\n{out}", s("path"), lines.len()), None, format!("{} 行", lines.len())))
            }
            "write_file" => {
                let backup = self.exec.write_file(&t.id, &s("path"), s("content").into_bytes(), None, origin).await?;
                Ok((format!("已写入 {}{}", s("path"), backup.map(|b| format!("（原文件已备份到 {b}）")).unwrap_or_default()), None, "已写入".into()))
            }
            "edit_file" => {
                let path = s("path");
                let data = self.exec.read_file(&t.id, &path, 16 * 1024 * 1024).await?;
                let text = String::from_utf8(data.clone()).map_err(|_| anyhow::anyhow!("文件不是 UTF-8 文本"))?;
                let old = s("old_text");
                let n = text.matches(&old).count();
                if old.is_empty() || n == 0 {
                    anyhow::bail!("old_text 在文件中不存在");
                }
                if n > 1 {
                    anyhow::bail!("old_text 在文件中出现了 {n} 次，请提供更长、唯一的片段");
                }
                let new = text.replacen(&old, &s("new_text"), 1);
                let sha = sha256(&data);
                let backup = self.exec.write_file(&t.id, &path, new.into_bytes(), Some(sha), origin).await?;
                Ok((format!("已修改 {path}{}", backup.map(|b| format!("（原文件已备份到 {b}）")).unwrap_or_default()), None, "已修改".into()))
            }
            "list_dir" => {
                let v = self.exec.list_dir(&t.id, &s("path")).await?;
                let mut out = String::new();
                for e in v.iter().take(500) {
                    out.push_str(&format!("{}\t{}\t{:o}\t{}\n", match e.kind { galaxy_proto::peer::FileKind::Dir => "目录", galaxy_proto::peer::FileKind::Symlink => "链接", _ => "文件" }, e.size, e.mode, e.name));
                }
                if v.len() > 500 {
                    out.push_str(&format!("……共 {} 项，只显示前 500 项\n", v.len()));
                }
                Ok((out, None, format!("{} 项", v.len())))
            }
            "search_files" => {
                let v = self.exec.search(&t.id, &s("root"), &s("pattern"), a["content"].as_bool().unwrap_or(false)).await?;
                Ok((v.iter().map(|e| e.path.clone()).collect::<Vec<_>>().join("\n"), None, format!("{} 个结果", v.len())))
            }
            "terminal_open" => {
                let term = self.exec.terminal_open(&t.id, origin).await?;
                let tid = format!("t{}", self.st.lock().terminals.len() + 1);
                self.st.lock().terminals.insert(tid.clone(), term);
                tokio::time::sleep(Duration::from_millis(600)).await;
                Ok((format!("已打开终端 terminal_id={tid}"), None, tid))
            }
            "terminal_send" => {
                let term = self.st.lock().terminals.get(&s("terminal_id")).cloned().ok_or_else(|| anyhow::anyhow!("终端不存在"))?;
                self.exec.terminal_send(&term, parse_keys(&s("keys"))).await?;
                tokio::time::sleep(Duration::from_millis(700)).await;
                let screen = self.exec.terminal_read(&term).await.unwrap_or_default();
                Ok((format!("已发送。当前屏幕：\n{}", screen.trim_end()), None, "已发送".into()))
            }
            "terminal_read" => {
                let term = self.st.lock().terminals.get(&s("terminal_id")).cloned().ok_or_else(|| anyhow::anyhow!("终端不存在"))?;
                let screen = self.exec.terminal_read(&term).await?;
                Ok((screen.trim_end().to_string(), None, "已读取".into()))
            }
            "terminal_close" => {
                let term = self.st.lock().terminals.remove(&s("terminal_id")).ok_or_else(|| anyhow::anyhow!("终端不存在"))?;
                self.exec.terminal_close(&term).await?;
                Ok(("已关闭".into(), None, "已关闭".into()))
            }
            "screenshot" => {
                let display = a["display"].as_u64().unwrap_or(0) as u32;
                let displays = self.exec.displays(&t.id).await.unwrap_or_default();
                let d = displays.iter().find(|x| x.id == display).or(displays.first()).cloned();
                let img = self.exec.screenshot(&t.id, display, 1568, 1568).await?;
                self.st.lock().last_display.insert(t.id.clone(), d.as_ref().map(|x| x.id).unwrap_or(display));
                if let Some(d) = &d {
                    self.st.lock().last_shot.insert(t.id.clone(), (d.id, img.width, img.height, d.width, d.height));
                }
                Ok((format!("已截图（{}×{} 像素）", img.width, img.height), Some(img), "已截图".into()))
            }
            "ui_tree" => {
                let display = a["display"].as_u64().unwrap_or(0) as u32;
                let tree = self.exec.ui_tree(&t.id, display, 400).await?;
                self.st.lock().last_display.insert(t.id.clone(), display);
                self.st.lock().last_shot.remove(&t.id);
                Ok((tree, None, "已读取控件".into()))
            }
            "mouse" => {
                let map = |x: i64, y: i64| -> (i32, i32) {
                    match self.st.lock().last_shot.get(&t.id) {
                        Some((_, iw, ih, rw, rh)) if *iw > 0 && *ih > 0 => ((x as f64 * *rw as f64 / *iw as f64) as i32, (y as f64 * *rh as f64 / *ih as f64) as i32),
                        _ => (x as i32, y as i32),
                    }
                };
                let (x, y) = map(a["x"].as_i64().unwrap_or(0), a["y"].as_i64().unwrap_or(0));
                let act = s("action");
                let mut evs = vec![InputEvent::MouseMove { x, y }];
                let click = |b: MouseButton, n: usize, evs: &mut Vec<InputEvent>| {
                    for _ in 0..n {
                        evs.push(InputEvent::MouseButton { button: b, down: true, x, y });
                        evs.push(InputEvent::MouseButton { button: b, down: false, x, y });
                    }
                };
                match act.as_str() {
                    "move" => {}
                    "click" => click(MouseButton::Left, 1, &mut evs),
                    "double_click" => click(MouseButton::Left, 2, &mut evs),
                    "right_click" => click(MouseButton::Right, 1, &mut evs),
                    "drag" => {
                        let (tx, ty) = map(a["to_x"].as_i64().unwrap_or(0), a["to_y"].as_i64().unwrap_or(0));
                        evs.push(InputEvent::MouseButton { button: MouseButton::Left, down: true, x, y });
                        for i in 1..=10 {
                            evs.push(InputEvent::MouseMove { x: x + (tx - x) * i / 10, y: y + (ty - y) * i / 10 });
                        }
                        evs.push(InputEvent::MouseButton { button: MouseButton::Left, down: false, x: tx, y: ty });
                    }
                    "scroll" => evs.push(InputEvent::Wheel { dx: 0, dy: a["scroll_y"].as_i64().unwrap_or(3) as i32 * 40 }),
                    _ => anyhow::bail!("未知鼠标动作 {act}"),
                }
                let disp = self.st.lock().last_display.get(&t.id).copied().unwrap_or(0);
                self.exec.inject(&t.id, disp, evs, origin).await?;
                tokio::time::sleep(Duration::from_millis(400)).await;
                Ok((format!("已执行鼠标 {act}。建议截图确认结果。"), None, "已执行".into()))
            }
            "keyboard" => {
                let evs = if let Some(k) = a["key"].as_str() {
                    combo_events(k).ok_or_else(|| anyhow::anyhow!("无法识别的按键 {k}"))?
                } else {
                    vec![InputEvent::Text { text: s("type") }]
                };
                let disp = self.st.lock().last_display.get(&t.id).copied().unwrap_or(0);
                self.exec.inject(&t.id, disp, evs, origin).await?;
                tokio::time::sleep(Duration::from_millis(300)).await;
                Ok(("已执行键盘操作".into(), None, "已执行".into()))
            }
            "request_secret" => {
                let rid = new_id();
                let (tx, rx) = oneshot::channel();
                self.st.lock().secrets.insert(rid.clone(), tx);
                self.ui.event(AgentEvent::SecretRequested { request_id: rid, prompt: s("prompt"), target_id: t.id.clone() });
                let Some(secret) = self.wait(rx).await else { anyhow::bail!("用户没有输入") };
                // 界面「取消」回空内容：什么都不发（否则会把一个空密码加回车交出去，算一次失败尝试）
                if secret.is_empty() {
                    anyhow::bail!("用户取消了输入，没有向设备发送任何内容");
                }
                let enter = a["press_enter"].as_bool().unwrap_or(true);
                if let Some(term) = a["terminal_id"].as_str().and_then(|x| self.st.lock().terminals.get(x).cloned()) {
                    let mut d = secret.into_bytes();
                    if enter {
                        d.push(b'\r');
                    }
                    self.exec.terminal_send(&term, d).await?;
                } else {
                    let mut evs = vec![InputEvent::Text { text: secret }];
                    if enter {
                        evs.extend(combo_events("enter").unwrap_or_default());
                    }
                    let disp = self.st.lock().last_display.get(&t.id).copied().unwrap_or(0);
                self.exec.inject(&t.id, disp, evs, origin).await?;
                }
                Ok(("用户已输入并发送（内容不对你可见）".into(), None, "已输入".into()))
            }
            other => anyhow::bail!("不支持的工具 {other}"),
        }
    }
}

const SYSINFO_POSIX: &str = r#"echo "== 系统"; (sw_vers 2>/dev/null || (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")); uname -srm
echo "== 主机名"; hostname
echo "== 运行时间与负载"; uptime
echo "== CPU"; if command -v sysctl >/dev/null 2>&1 && sysctl -n machdep.cpu.brand_string >/dev/null 2>&1; then sysctl -n machdep.cpu.brand_string; echo "逻辑核心 $(sysctl -n hw.ncpu)"; else grep -m1 'model name' /proc/cpuinfo 2>/dev/null; echo "逻辑核心 $(nproc 2>/dev/null)"; fi
echo "== 内存"; if [ "$(uname)" = Darwin ]; then echo "总计 $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"; memory_pressure 2>/dev/null | tail -1; vm_stat | head -6; else free -h; fi
echo "== 磁盘"; if [ "$(uname)" = Darwin ]; then df -h / /System/Volumes/Data 2>/dev/null; df -h 2>/dev/null | grep '/Volumes/' ; diskutil info / 2>/dev/null | grep -E 'Container (Total|Free) Space|Volume Free Space'; else df -h -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null || df -h; fi
echo "== 网络"; (ip -brief addr 2>/dev/null || ifconfig 2>/dev/null | grep -E '^[a-z0-9]+:|inet ' | grep -v 127.0.0.1) | head -30"#;

const SYSINFO_WIN: &str = r#"$ErrorActionPreference='SilentlyContinue'
$o=Get-WmiObject Win32_OperatingSystem; $c=Get-WmiObject Win32_Processor | Select-Object -First 1
'== 系统'; "$($o.Caption) $($o.Version) $($o.OSArchitecture)"
'== 主机名'; $env:COMPUTERNAME
'== 运行时间'; ((Get-Date) - $o.ConvertToDateTime($o.LastBootUpTime)).ToString()
'== CPU'; "$($c.Name)  核心 $($c.NumberOfCores)  线程 $($c.NumberOfLogicalProcessors)  当前负载 $($c.LoadPercentage)%"
'== 内存'; '总计 {0:N1} GB  可用 {1:N1} GB' -f ($o.TotalVisibleMemorySize/1MB), ($o.FreePhysicalMemory/1MB)
'== 磁盘'; Get-WmiObject Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object { '{0}  总计 {1:N1} GB  可用 {2:N1} GB  {3}' -f $_.DeviceID, ($_.Size/1GB), ($_.FreeSpace/1GB), $_.VolumeName }
'== 网络'; ipconfig | Select-String 'IPv4'"#;

fn sha256(d: &[u8]) -> Vec<u8> {
    // 不引入额外依赖：调用方传给被控端做并发修改检测，被控端用同一算法比较
    galaxy_sha256(d).to_vec()
}

/// 最小 SHA-256 实现（被控端用 sha2 计算，结果一致）。
fn galaxy_sha256(data: &[u8]) -> [u8; 32] {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    let mut h: [u32; 8] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
    let mut msg = data.to_vec();
    let bitlen = (data.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bitlen.to_be_bytes());
    for chunk in msg.chunks(64) {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([chunk[i * 4], chunk[i * 4 + 1], chunk[i * 4 + 2], chunk[i * 4 + 3]]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16].wrapping_add(s0).wrapping_add(w[i - 7]).wrapping_add(s1);
        }
        let mut v = h;
        for i in 0..64 {
            let s1 = v[4].rotate_right(6) ^ v[4].rotate_right(11) ^ v[4].rotate_right(25);
            let ch = (v[4] & v[5]) ^ (!v[4] & v[6]);
            let t1 = v[7].wrapping_add(s1).wrapping_add(ch).wrapping_add(K[i]).wrapping_add(w[i]);
            let s0 = v[0].rotate_right(2) ^ v[0].rotate_right(13) ^ v[0].rotate_right(22);
            let maj = (v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]);
            let t2 = s0.wrapping_add(maj);
            v = [t1.wrapping_add(t2), v[0], v[1], v[2], v[3].wrapping_add(t1), v[4], v[5], v[6]];
        }
        for i in 0..8 {
            h[i] = h[i].wrapping_add(v[i]);
        }
    }
    let mut out = [0u8; 32];
    for i in 0..8 {
        out[i * 4..i * 4 + 4].copy_from_slice(&h[i].to_be_bytes());
    }
    out
}

/// 本机路径：只接受绝对路径或 ~ 开头（相对路径不知道相对谁，不猜）。
pub fn expand_local(p: &str) -> Option<std::path::PathBuf> {
    let p = p.trim();
    if let Some(rest) = p.strip_prefix("~/").or(if p == "~" { Some("") } else { None }) {
        let home = std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE"))?;
        return Some(std::path::PathBuf::from(home).join(rest));
    }
    let pb = std::path::PathBuf::from(p);
    if pb.is_absolute() { Some(pb) } else { None }
}

pub fn truncate(s: &str, max: usize) -> String {
    if s.len() <= max {
        return s.to_string();
    }
    let head: String = s.chars().take(max * 2 / 3 / 3).collect::<String>();
    let tail_chars: Vec<char> = s.chars().rev().take(max / 3 / 3).collect();
    let tail: String = tail_chars.into_iter().rev().collect();
    format!("{head}\n……（中间省略 {} 字节）……\n{tail}", s.len().saturating_sub(head.len() + tail.len()))
}

/// 终端按键：<Enter> <Tab> <Esc> <Up> <Down> <Left> <Right> <BS> <C-x>。
pub fn parse_keys(s: &str) -> Vec<u8> {
    let mut out = Vec::new();
    let mut rest = s;
    while !rest.is_empty() {
        if let Some(stripped) = rest.strip_prefix('<') {
            if let Some(end) = stripped.find('>') {
                let k = &stripped[..end];
                let seq: Option<Vec<u8>> = match k.to_ascii_lowercase().as_str() {
                    "enter" | "cr" | "return" => Some(b"\r".to_vec()),
                    "tab" => Some(b"\t".to_vec()),
                    "esc" | "escape" => Some(vec![0x1b]),
                    "up" => Some(b"\x1b[A".to_vec()),
                    "down" => Some(b"\x1b[B".to_vec()),
                    "right" => Some(b"\x1b[C".to_vec()),
                    "left" => Some(b"\x1b[D".to_vec()),
                    "bs" | "backspace" => Some(vec![0x7f]),
                    "space" => Some(b" ".to_vec()),
                    "home" => Some(b"\x1b[H".to_vec()),
                    "end" => Some(b"\x1b[F".to_vec()),
                    "pageup" => Some(b"\x1b[5~".to_vec()),
                    "pagedown" => Some(b"\x1b[6~".to_vec()),
                    x if x.starts_with("c-") && x.len() == 3 => {
                        let c = x.as_bytes()[2];
                        Some(vec![(c.to_ascii_lowercase() - b'a' + 1) & 0x1f])
                    }
                    _ => None,
                };
                if let Some(seq) = seq {
                    out.extend(seq);
                    rest = &stripped[end + 1..];
                    continue;
                }
            }
        }
        let ch = rest.chars().next().unwrap();
        let mut b = [0u8; 4];
        out.extend_from_slice(ch.encode_utf8(&mut b).as_bytes());
        rest = &rest[ch.len_utf8()..];
    }
    out
}

/// 组合键转 USB HID 按键事件序列（按下修饰键 → 按主键 → 依次松开）。
pub fn combo_events(combo: &str) -> Option<Vec<InputEvent>> {
    let parts: Vec<String> = combo.split('+').map(|p| p.trim().to_ascii_lowercase()).filter(|p| !p.is_empty()).collect();
    let mut codes = vec![];
    for p in &parts {
        codes.push(hid(p)?);
    }
    let mut evs = vec![];
    for c in &codes {
        evs.push(InputEvent::Key { hid_usage: *c, down: true });
    }
    for c in codes.iter().rev() {
        evs.push(InputEvent::Key { hid_usage: *c, down: false });
    }
    Some(evs)
}

pub fn hid(k: &str) -> Option<u32> {
    let k = k.trim();
    if k.len() == 1 {
        let c = k.as_bytes()[0];
        return match c {
            b'a'..=b'z' => Some(0x04 + (c - b'a') as u32),
            b'1'..=b'9' => Some(0x1e + (c - b'1') as u32),
            b'0' => Some(0x27),
            b'-' => Some(0x2d),
            b'=' => Some(0x2e),
            b'[' => Some(0x2f),
            b']' => Some(0x30),
            b'\\' => Some(0x31),
            b';' => Some(0x33),
            b'\'' => Some(0x34),
            b'`' => Some(0x35),
            b',' => Some(0x36),
            b'.' => Some(0x37),
            b'/' => Some(0x38),
            b' ' => Some(0x2c),
            _ => None,
        };
    }
    if let Some(n) = k.strip_prefix('f').and_then(|x| x.parse::<u32>().ok()) {
        if (1..=12).contains(&n) {
            return Some(0x3a + n - 1);
        }
    }
    Some(match k {
        "enter" | "return" => 0x28,
        "esc" | "escape" => 0x29,
        "backspace" | "bs" => 0x2a,
        "tab" => 0x2b,
        "space" => 0x2c,
        "capslock" => 0x39,
        "printscreen" | "print" => 0x46,
        "insert" => 0x49,
        "home" => 0x4a,
        "pageup" => 0x4b,
        "delete" | "del" => 0x4c,
        "end" => 0x4d,
        "pagedown" => 0x4e,
        "right" => 0x4f,
        "left" => 0x50,
        "down" => 0x51,
        "up" => 0x52,
        "ctrl" | "control" => 0xe0,
        "shift" => 0xe1,
        "alt" | "option" | "opt" => 0xe2,
        "cmd" | "command" | "win" | "meta" | "super" => 0xe3,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keys() {
        assert_eq!(parse_keys("ls<Enter>"), b"ls\r".to_vec());
        assert_eq!(parse_keys("<C-c>"), vec![3]);
        assert_eq!(combo_events("cmd+c").unwrap().len(), 4);
        assert!(combo_events("ctrl+alt+delete").is_some());
        assert_eq!(hex(&galaxy_sha256(b"abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    }
    fn hex(b: &[u8]) -> String {
        b.iter().map(|x| format!("{x:02x}")).collect()
    }


    // ---------- 外部调用：用到时才连接，没同意过的设备先请用户同意 ----------

    #[derive(Default)]
    struct FakeExec {
        connected: Mutex<Vec<String>>,
        ran: Mutex<Vec<(String, String)>>,
        cu: bool,
        cu_calls: Mutex<Vec<String>>,
    }
    impl Executor for FakeExec {
        fn targets(&self) -> Vec<TargetInfo> {
            self.connected.lock().iter().map(|id| TargetInfo { id: id.clone(), name: format!("名-{id}"), kind: TargetKind::Device, platform: Platform::Linux, os: "Linux".into(), user: "u".into(), shell: "sh".into(), gui: false, ai_cap: AiMode::FullTrust, computer_use: self.cu }).collect()
        }
        fn run_command(&self, target: &str, cmd: &str, _cwd: Option<String>, _t: u64, _sh: Option<String>, _o: Origin, _on: Box<dyn Fn(&str) + Send + Sync>, _c: watch::Receiver<bool>) -> BoxFut<'_, anyhow::Result<CmdResult>> {
            self.ran.lock().push((target.to_string(), cmd.to_string()));
            Box::pin(async { Ok(CmdResult { code: Some(0), stdout: "ok".into(), ..Default::default() }) })
        }
        fn read_file(&self, _: &str, _: &str, _: u64) -> BoxFut<'_, anyhow::Result<Vec<u8>>> { Box::pin(async { anyhow::bail!("x") }) }
        fn exists(&self, _: &str, _: &str) -> BoxFut<'_, anyhow::Result<bool>> { Box::pin(async { Ok(false) }) }
        fn write_file(&self, _: &str, _: &str, _: Vec<u8>, _: Option<Vec<u8>>, _: Origin) -> BoxFut<'_, anyhow::Result<Option<String>>> { Box::pin(async { Ok(None) }) }
        fn list_dir(&self, _: &str, _: &str) -> BoxFut<'_, anyhow::Result<Vec<FileEntry>>> { Box::pin(async { Ok(vec![]) }) }
        fn search(&self, _: &str, _: &str, _: &str, _: bool) -> BoxFut<'_, anyhow::Result<Vec<FileEntry>>> { Box::pin(async { Ok(vec![]) }) }
        fn displays(&self, _: &str) -> BoxFut<'_, anyhow::Result<Vec<DisplayInfo>>> { Box::pin(async { Ok(vec![]) }) }
        fn screenshot(&self, _: &str, _: u32, _: u32, _: u32) -> BoxFut<'_, anyhow::Result<ImageData>> { Box::pin(async { anyhow::bail!("x") }) }
        fn ui_tree(&self, _: &str, _: u32, _: u32) -> BoxFut<'_, anyhow::Result<String>> { Box::pin(async { anyhow::bail!("x") }) }
        fn inject(&self, _: &str, _: u32, _: Vec<InputEvent>, _: Origin) -> BoxFut<'_, anyhow::Result<()>> { Box::pin(async { Ok(()) }) }
        fn terminal_open(&self, _: &str, _: Origin) -> BoxFut<'_, anyhow::Result<String>> { Box::pin(async { anyhow::bail!("x") }) }
        fn terminal_send(&self, _: &str, _: Vec<u8>) -> BoxFut<'_, anyhow::Result<()>> { Box::pin(async { Ok(()) }) }
        fn terminal_read(&self, _: &str) -> BoxFut<'_, anyhow::Result<String>> { Box::pin(async { Ok(String::new()) }) }
        fn terminal_close(&self, _: &str) -> BoxFut<'_, anyhow::Result<()>> { Box::pin(async { Ok(()) }) }
        fn computer_use(&self, _t: &str, request: String, _o: Origin) -> BoxFut<'_, anyhow::Result<(String, Option<ImageData>)>> {
            self.cu_calls.lock().push(request);
            Box::pin(async { Ok(("已完成".to_string(), None)) })
        }
    }

    struct FakeWs(Arc<FakeExec>);
    impl Workspace for FakeWs {
        fn catalog(&self) -> BoxFut<'_, anyhow::Result<Vec<CatalogItem>>> {
            Box::pin(async { Ok(vec![CatalogItem { id: "dev1".into(), name: "服务器一".into(), kind: TargetKind::Device, platform: Platform::Linux, online: true, detail: String::new() }]) })
        }
        fn query(&self, kind: &str, _limit: u32) -> BoxFut<'_, anyhow::Result<String>> {
            let k = kind.to_string();
            Box::pin(async move { Ok(format!("查询 {k}")) })
        }
        fn connect(&self, target: &str) -> BoxFut<'_, anyhow::Result<()>> {
            self.0.connected.lock().push(target.to_string());
            Box::pin(async { Ok(()) })
        }
    }

    /// 记录事件；遇到需要确认的步骤按预设回答。
    struct AutoUi {
        events: Mutex<Vec<AgentEvent>>,
        agent: Mutex<Option<std::sync::Weak<Agent>>>,
        allow: bool,
    }
    impl AgentUi for AutoUi {
        fn event(&self, e: AgentEvent) {
            if let AgentEvent::ToolProposed { call, needs_approval: true } = &e {
                let id = call.call_id.clone();
                let a = self.agent.lock().as_ref().and_then(|w| w.upgrade());
                let allow = self.allow;
                if let Some(a) = a {
                    tokio::spawn(async move {
                        tokio::time::sleep(Duration::from_millis(10)).await;
                        a.decide(&id, if allow { ApprovalDecision::AllowOnce } else { ApprovalDecision::Deny { reason: None } });
                    });
                }
            }
            self.events.lock().push(e);
        }
    }

    fn agent_with(allow: bool, exec: FakeExec) -> (Arc<Agent>, Arc<FakeExec>, Arc<AutoUi>) {
        let exec = Arc::new(exec);
        let ui = Arc::new(AutoUi { events: Mutex::new(vec![]), agent: Mutex::new(None), allow });
        let cfg = AgentConfig { conversation_id: "c".into(), mode: AiMode::ConfirmDangerous, trust_minutes: None };
        let a = Agent::new(cfg, exec.clone(), Some(Arc::new(FakeWs(exec.clone()))), ui.clone());
        *ui.agent.lock() = Some(Arc::downgrade(&a));
        (a, exec, ui)
    }

    fn use_target_asked(ui: &AutoUi) -> usize {
        ui.events.lock().iter().filter(|e| matches!(e, AgentEvent::ToolProposed { call, needs_approval: true } if call.tool == "use_target")).count()
    }

    #[tokio::test]
    async fn unreferenced_device_asks_before_connecting() {
        let (a, exec, ui) = agent_with(true, FakeExec::default());
        let r = a.call_external("run_command", json!({ "target": "dev1", "command": "uptime", "reason": "看负载" })).await;
        assert!(!r.is_error, "{}", r.text);
        assert_eq!(use_target_asked(&ui), 1);
        assert_eq!(exec.connected.lock().clone(), vec!["dev1".to_string()]);
        assert_eq!(exec.ran.lock().clone(), vec![("dev1".to_string(), "uptime".to_string())]);
        // 同意过、连上后再用不再问
        let r = a.call_external("run_command", json!({ "target": "dev1", "command": "uptime", "reason": "再看" })).await;
        assert!(!r.is_error);
        assert_eq!(use_target_asked(&ui), 1);
        assert_eq!(exec.ran.lock().len(), 2);
    }

    #[tokio::test]
    async fn denied_device_is_not_connected() {
        let (a, exec, ui) = agent_with(false, FakeExec::default());
        let r = a.call_external("run_command", json!({ "target": "服务器一", "command": "uptime", "reason": "看负载" })).await;
        assert!(r.is_error);
        assert_eq!(use_target_asked(&ui), 1);
        assert!(exec.connected.lock().is_empty());
        assert!(exec.ran.lock().is_empty());
    }

    #[tokio::test]
    async fn account_query_tool_runs_without_approval() {
        let (a, _exec, ui) = agent_with(true, FakeExec::default());
        let r = a.call_external("recent_activity", json!({ "limit": 5 })).await;
        assert!(!r.is_error && r.text.contains("activity"), "{}", r.text);
        assert!(ui.events.lock().iter().any(|e| matches!(e, AgentEvent::ToolFinished { result, .. } if result.ok)));
        assert!(!ui.events.lock().iter().any(|e| matches!(e, AgentEvent::ToolProposed { needs_approval: true, .. })));
    }

    #[tokio::test]
    async fn app_needs_approval_once_per_conversation() {
        let exec = FakeExec { cu: true, ..Default::default() };
        exec.connected.lock().push("local".into());
        let (a, exec, ui) = agent_with(true, exec);
        for _ in 0..2 {
            let r = a.call_external("app_state", json!({ "target": "local", "app": "Safari", "reason": "看页面" })).await;
            assert!(!r.is_error, "{}", r.text);
        }
        let asked = ui.events.lock().iter().filter(|e| matches!(e, AgentEvent::ToolProposed { call, needs_approval: true } if call.tool == "use_app")).count();
        assert_eq!(asked, 1);
        assert_eq!(exec.cu_calls.lock().iter().filter(|c| c.contains("get_app_state")).count(), 2);
    }

    #[tokio::test]
    async fn denied_app_is_not_touched_and_password_managers_are_forbidden() {
        let exec = FakeExec { cu: true, ..Default::default() };
        exec.connected.lock().push("local".into());
        let (a, exec, _ui) = agent_with(false, exec);
        let r = a.call_external("app_click", json!({ "target": "local", "app": "Safari", "element": 3, "target_label": "登录", "reason": "x" })).await;
        assert!(r.is_error);
        assert!(!exec.cu_calls.lock().iter().any(|c| c.contains("click")));
        assert!(risk::forbidden_app("1Password 8").is_some());
        assert!(risk::forbidden_app("LemonGalaxy").is_some());
        assert!(risk::forbidden_app("Safari").is_none());
    }
}
