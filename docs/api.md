# 服务器接口

服务器只监听一个端口号（默认 7443）：TCP 上是 HTTPS（管理后台、客户端接口、WebSocket、TCP 中转），UDP 上是打洞探测与 UDP 中转（见 protocol.md）。

通用约定：

- 路径前缀 `/api/v1`，JSON，字段 snake_case。
- 时间一律 Unix **毫秒**（整数）。
- 二进制数据（密钥、密文、OPAQUE 消息）用 base64url 无填充字符串。
- 分页：`?page=1&page_size=20`，返回 `{ "items": [...], "total": 123 }`。
- 错误：HTTP 状态码 + `{ "error": { "code": "invalid_credentials", "message": "人类可读说明" } }`。
  常见 code：`bad_request`、`unauthorized`、`forbidden`、`not_found`、`conflict`、`rate_limited`、`locked`、`need_totp`、`totp_invalid`、`totp_current_invalid`、`totp_last`、`password_invalid`、`must_change_password`、`setup_required`、`internal`。
- 后台的 `message` 按请求头 `Accept-Language`（`zh-CN` / `en`）返回对应语言。

---

## 一、管理后台接口 `/api/v1/admin/*`

认证：登录成功后服务器下发 `lg_admin` Cookie（HttpOnly、Secure、SameSite=Strict），并在响应体里给出 `csrf_token`。
除 `GET` 外的所有请求都必须带请求头 `X-CSRF-Token: <csrf_token>`。刷新页面后用 `GET /admin/me` 重新拿 `csrf_token`。

### 1. 初始化（服务器第一次运行，还没有管理员）

服务器启动时如果没有管理员，会在日志里打印一次性初始化令牌和初始化网址 `https://<地址>/setup?token=<令牌>`。

- `GET /admin/setup/status` → `{ "needs_setup": true }`
- `POST /admin/setup` `{ "token": "...", "username": "admin", "password": "..." }`
  → `{ "ok": true }`。创建第一个管理员。之后必须登录并绑定两步验证。

### 2. 登录

- `POST /admin/login` `{ "username": "...", "password": "...", "totp_code": "123456"? }`
  - 密码正确但还没绑定两步验证：`200 { "stage": "totp_setup", "csrf_token": "..." }`（此时 Cookie 处于「待绑定」状态，只能调用 totp 绑定接口）
  - 需要两步验证码：`401 { "error": { "code": "need_totp" } }`，带上 `totp_code` 重试
  - 成功：`200 { "stage": "done", "csrf_token": "...", "admin": AdminUser }`
- `POST /admin/logout` → `{ "ok": true }`
- `GET /admin/me` → `{ "admin": AdminUser, "csrf_token": "...", "stage": "done" | "totp_setup" }`；未登录 401
- 两步验证可以有多个验证器（每台手机上的验证器 App 各扫一个二维码，各自一个密钥），登录时任一个的验证码都认；丢了一台只删那一台。
- `GET /admin/totp` → `{ "authenticators": [{ "id", "name", "created_at", "last_used_at" }] }`（本人的；`name` 空 = 没起名，`last_used_at` 0 = 还没用来登录过）
- `POST /admin/totp/setup` → `{ "secret": "BASE32...", "otpauth_uri": "otpauth://totp/LemonGalaxy:admin?secret=...&issuer=LemonGalaxy" }`：生成一个新验证器（待定，验证码对了才生效；再调一次换一个）。
  已有验证器的账号只能在登录完成（`stage: done`）后调。
- `POST /admin/totp/verify` `{ "code": "123456", "name"?: "iPhone", "password"?: "...", "current_code"?: "654321" }` → `{ "ok": true, "id": 2 }`：
  第一次绑定只要 `code`（绑定完成，Cookie 转为正式状态）；已有验证器时（再加一台手机）还要当前密码 `password` 与任一个已有验证器的验证码
  `current_code`（不对分别报 `password_invalid` / `totp_current_invalid`）。审计 `admin.totp_bind` / `admin.totp_add`。
- `POST /admin/totp/{id}/remove` `{ "password": "...", "code": "123456" }` → `{ "ok": true }`：删掉本人的一个验证器，`code` 是任一个验证器的验证码；
  管理员必须开两步验证，最后一个不能删（`409 totp_last`，先加新的再删）。审计 `admin.totp_remove`。
- 添加 / 删除时核对验证码每个账号 5 分钟最多 10 次（`429 rate_limited`）。
- `POST /admin/password` `{ "old_password": "...", "new_password": "..." }` → `{ "ok": true }`

`AdminUser`：
```json
{ "id": 1, "username": "admin", "totp_enabled": true, "totp_count": 2, "created_at": 0, "last_login_at": 0 }
```

### 3. 管理员管理

- `GET /admin/admins` → `{ "items": [AdminUser] }`
- `POST /admin/admins` `{ "username", "password" }` → `AdminUser`（新管理员首次登录时必须绑定两步验证）
- `DELETE /admin/admins/{id}` → `{ "ok": true }`（不能删除自己，不能删除最后一个管理员）
- `POST /admin/admins/{id}/reset-totp` → `{ "ok": true }`（删掉对方全部验证器并注销其会话，下次登录重新绑定；丢了全部手机时由别的管理员来做，
  只有一个管理员时在服务器上运行 `lemon-galaxy-server admin reset-password <用户名> <新密码>`，同样会解除两步验证）

### 4. 概览

- `GET /admin/server-info` →
```json
{
  "version": "0.1.0", "started_at": 0,
  "address": "galaxy.example.com:7443#sha256-AbC...",   // 客户端填写的完整服务器地址（含指纹）
  "fingerprint": "sha256-AbC...",
  "public_host": "galaxy.example.com", "port": 7443,
  "users": 10, "devices": 25, "online_devices": 12,
  "active_connections": 3,
  "relay_bytes_total": 123456789,
  "db_size_bytes": 1048576
}
```
- `GET /admin/stats/timeline?days=7` → `{ "items": [{ "day": "2026-11-21", "connections": 10, "relay_bytes": 0, "ai_tokens": 0, "logins": 3 }] }`

### 5. 用户

`User`：
```json
{
  "id": 3, "username": "alice", "display_name": "Alice", "note": "",
  "disabled": false, "must_change_password": true,
  "totp_enabled": false, "require_totp": false,
  "account_initialized": false,      // 是否已在客户端完成首次登录（生成账号密钥）
  "account_epoch": 1,
  "ai_enabled": true,
  "ai_max_mode": "confirm_dangerous", // off | read_only | confirm_all | confirm_dangerous | full_trust
  "ai_daily_token_limit": 0,          // 0 = 不限
  "ai_monthly_token_limit": 0,
  "device_count": 2, "online_device_count": 1,
  "created_at": 0, "last_login_at": 0
}
```

- `GET /admin/users?q=&page=&page_size=` → `{ "items": [User], "total": n }`
- `POST /admin/users` `{ "username", "display_name"?, "initial_password", "note"?, "require_totp"?, "ai_enabled"?, "ai_max_mode"? }` → `User`
  - 用户名：3–32 位，字母数字和 `._-`，不区分大小写唯一。
- `GET /admin/users/{id}` → `User`
- `PATCH /admin/users/{id}` 任意可改字段：`display_name`、`note`、`disabled`、`require_totp`、`ai_enabled`、`ai_max_mode`、`ai_daily_token_limit`、`ai_monthly_token_limit` → `User`
- `POST /admin/users/{id}/reset-password` `{ "new_password" }` → `User`
  - 后台要明确提示：重置后该用户必须在所有设备上重新登录，被控端也要重新登录该账号。
- `POST /admin/users/{id}/reset-totp` → `{ "ok": true }`
- `POST /admin/users/{id}/revoke-sessions` → `{ "ok": true }`（注销该用户所有设备的登录会话）
- `DELETE /admin/users/{id}` → `{ "ok": true }`
- `GET /admin/users/{id}/ai-grants` → `{ "items": [AiGrant] }`
- `PUT /admin/users/{id}/ai-grants` `{ "items": [AiGrant] }` → `{ "items": [AiGrant] }`

`AiGrant`：`{ "provider_id": 1, "models": ["*"] }`（`"*"` 表示该供应商全部模型）

### 6. 设备

`Device`：
```json
{
  "id": "9f2c...（32 位十六进制）",
  "kind": "worker",                 // control | worker | mobile
  "platform": "linux",              // linux | macos | windows | android | ios | harmonyos
  "os_version": "Ubuntu 24.04", "arch": "x86_64",
  "hostname": "web-01", "app_version": "0.1.0",
  "online": true, "last_seen_at": 0, "last_ip": "1.2.3.4",
  "assist_mode": false,             // 正处于临时协助模式（未登录账号）
  "accounts": [ { "user_id": 3, "username": "alice", "status": "active", "added_at": 0 } ],
  "created_at": 0
}
```
`accounts[].status`：`active` | `needs_relogin`（账号密码被管理员重置后）| `revoked`

- `GET /admin/devices?q=&user_id=&online=true|false&kind=&page=&page_size=` → `{ "items": [Device], "total": n }`
- `GET /admin/devices/{id}` → `Device`
- `POST /admin/devices/{id}/revoke` `{ "user_id": 3 }` → `Device`（从某账号吊销该设备；不传 user_id 则从所有账号吊销）
- `DELETE /admin/devices/{id}` → `{ "ok": true }`（删除设备记录，同时吊销）

### 7. 当前连接

`Connection`：
```json
{
  "id": "c0ffee...", "kind": "control",     // control | assist
  "user_id": 3, "username": "alice",
  "from_device_id": "...", "from_device_name": "MacBook",
  "to_device_id": "...", "to_device_name": "web-01",
  "path": "lan",                           // connecting | lan | direct | relay_udp | relay_tcp | closed
  "started_at": 0, "relay_bytes": 0
}
```
- `GET /admin/connections` → `{ "items": [Connection] }`
- `POST /admin/connections/{id}/terminate` → `{ "ok": true }`

### 8. 大模型供应商

`AiProvider`：
```json
{
  "id": 1, "name": "OpenCode Go", "kind": "opencode_go",   // opencode_go | openai_compatible
  "base_url": "https://opencode.ai/zen/go/v1",
  "has_api_key": true, "enabled": true,
  "models": [ { "id": "glm-5.2", "name": "GLM-5.2", "vision": false, "tools": true, "context_length": 200000, "enabled": true } ],
  "models_updated_at": 0, "created_at": 0
}
```
- `GET /admin/ai/providers` → `{ "items": [AiProvider] }`
- `POST /admin/ai/providers` `{ "name", "kind", "base_url"?, "api_key", "enabled"? }` → `AiProvider`（创建后自动拉一次模型列表）
- `PATCH /admin/ai/providers/{id}` `{ "name"?, "base_url"?, "api_key"?, "enabled"? }` → `AiProvider`（`api_key` 只写不读）
- `PUT /admin/ai/providers/{id}/models` `{ "items": [{ "id": "...", "enabled": true }] }` → `AiProvider`（单独停用某些模型）
- `POST /admin/ai/providers/{id}/refresh-models` → `AiProvider`
- `POST /admin/ai/providers/{id}/test` `{ "model": "..." }` → `{ "ok": true, "latency_ms": 1234, "reply": "..." }`
- `DELETE /admin/ai/providers/{id}` → `{ "ok": true }`

### 9. AI 用量

- `GET /admin/ai/usage?from=&to=&user_id=&group_by=user|model|day` →
```json
{ "items": [ { "key": "alice", "requests": 10, "prompt_tokens": 1000, "completion_tokens": 200, "total_tokens": 1200 } ] }
```

### 10. 审计日志

`AuditEntry`：
```json
{
  "id": 1, "at": 0,
  "actor_type": "admin",          // admin | user | device | system
  "actor_id": "1", "actor_name": "admin",
  "action": "user.create",        // 见下
  "target_type": "user", "target_id": "3", "target_name": "alice",
  "ip": "1.2.3.4", "detail": { }
}
```
action 取值：`admin.login`、`admin.login_failed`、`admin.logout`、`admin.create`、`admin.delete`、`admin.password`、`admin.totp_bind`、`admin.totp_add`、`admin.totp_remove`、
`user.create`、`user.update`、`user.delete`、`user.reset_password`、`user.reset_totp`、`user.totp_enable`、`user.totp_add`、`user.totp_remove`、`user.totp_disable`、`user.revoke_sessions`、`user.login`、`user.login_failed`、`user.locked`、`user.password_change`、
`device.register`、`device.revoke`、`device.delete`、`connection.start`、`connection.end`、`ai.provider_create`、`ai.provider_update`、`ai.provider_delete`、`ai.grants_update`、`settings.update`、`update.upload`。

- `GET /admin/audit?from=&to=&actor_type=&action=&q=&page=&page_size=` → `{ "items": [AuditEntry], "total": n }`

### 11. 系统设置

`Settings`：
```json
{
  "server_name": "LemonGalaxy",
  "public_host": "galaxy.example.com",       // 写进客户端地址里的主机名或 IP
  "relay_enabled": true,
  "relay_session_kbps": 0,                    // 每个连接中转限速，0 = 不限
  "relay_total_mbps": 0,                      // 中转总带宽上限，0 = 不限
  "login_lockout_threshold": 5,
  "login_lockout_minutes": 15,
  "session_idle_days": 30,                    // 客户端多少天不上线自动注销
  "audit_retention_days": 180,
  "admin_ip_allowlist": [],                   // 为空不限制，例如 ["10.0.0.0/8"]
  "update_source": "github",                  // github | manual
  "update_github_repo": "LemonITCN/lemon-galaxy",
  "update_check_hours": 6
}
```
- `GET /admin/settings` → `Settings`
- `PATCH /admin/settings` 任意字段 → `Settings`

### 12. 更新包

`UpdatePackage`：
```json
{ "id": 1, "component": "worker-linux", "platform": "linux", "arch": "x86_64", "version": "0.1.0.42",
  "file_name": "...", "size": 0, "sha256": "...", "signature_ok": true, "source": "github", "created_at": 0 }
```
- `GET /admin/updates` → `{ "items": [UpdatePackage], "last_check_at": 0, "last_error": "" }`
- `POST /admin/updates/check` → 同上（立即从 GitHub 检查一次）
- `POST /admin/updates/upload`（multipart：`file`、`signature`）→ `UpdatePackage`
- `DELETE /admin/updates/{id}` → `{ "ok": true }`

---

## 二、客户端接口

认证：`Authorization: Bearer <session_token>`。

### 1. 服务器信息

- `GET /api/v1/info` → `{ "server_name", "version", "server_sign_pubkey": "b64", "min_client_version": "0.1.0", "features": ["ai","relay","assist"] }`

### 2. 登录（OPAQUE）

- `POST /api/v1/auth/login/start` `{ "username", "opaque_request": "b64" }`
  → `{ "login_id": "...", "opaque_response": "b64" }`
- `POST /api/v1/auth/login/finish`
  ```json
  { "login_id": "...", "opaque_finalization": "b64", "totp_code": "123456"?,
    "device": { "device_id": "hex32", "device_pubkey": "b64", "kind": "worker", "platform": "linux",
                "os_version": "...", "arch": "...", "hostname": "...", "app_version": "..." } }
  ```
  → 成功：
  ```json
  { "session_token": "...", "user": { "id": 3, "username": "alice", "display_name": "Alice", "ai_enabled": true },
    "must_change_password": false,
    "account": { "epoch": 1, "pubkey": "b64" | null, "wrapped_secrets": "b64" | null, "nonce": "b64" | null } }
  ```
  `account.wrapped_secrets` 为空表示账号还没初始化（首次登录），客户端必须走改密码流程并初始化账号密钥。
  失败：`401 invalid_credentials` / `401 need_totp` / `423 locked` / `403 disabled`。
- `POST /api/v1/auth/password/start`（Bearer）`{ "registration_request": "b64" }` → `{ "registration_response": "b64" }`
- `POST /api/v1/auth/password/finish`（Bearer）
  `{ "registration_upload": "b64", "account": { "epoch": 1, "pubkey": "b64", "wrapped_secrets": "b64", "nonce": "b64" } }` → `{ "ok": true }`
- 用户自己管理两步验证（Bearer），同样可以有多个验证器，登录时任一个的验证码都认：
  - `GET /api/v1/auth/totp` → `TotpListResp { authenticators: [{ id, name, created_at, last_used_at }] }`
  - `POST /api/v1/auth/totp/setup` → `{ secret, otpauth_uri }`：生成一个新验证器（第一次开启或再加一台都用它）
  - `POST /api/v1/auth/totp/verify` `TotpCodeReq { code, name?, current_code? }`：第一次开启只要 `code`；已有验证器时要 `current_code`（任一个已有验证器的验证码）。
    审计 `user.totp_enable` / `user.totp_add`
  - `POST /api/v1/auth/totp/remove` `TotpRemoveReq { id, code }`：删一个；删掉最后一个即关闭（管理员要求开启时 `409 totp_last`）。审计 `user.totp_remove`
  - `POST /api/v1/auth/totp/disable` `{ code }`：删掉全部即关闭（管理员要求开启时 403）。审计 `user.totp_disable`
  - 旧版服务器没有 `GET /auth/totp`（404）：客户端内核当作只有一个验证器（id 0），删除它等于关闭，添加第二个时提示先升级服务器
- `POST /api/v1/auth/logout`（Bearer）

### 2.3 扫码登录

已登录的手机确认别的设备登录（docs/security.md 3.1）。二维码内容 `lemongalaxy://login?v=1&s=<服务器地址，百分号编码>&t=<票据>&k=<一次性密钥 b64url>`，
一次性密钥只在二维码里，不发给服务器。票据只在内存里，3 分钟有效，结果交付一次后作废。

- `POST /api/v1/auth/qr/start`（要登录的设备，不带令牌）`{ "device": { 同 login/finish 的 device } }`
  → `{ "ticket": "...", "poll_secret": "...", "expires_in": 180 }`
- `POST /api/v1/auth/qr/poll` `{ "ticket", "poll_secret", "known": 0, "wait_ms": 20000 }`：状态序号与 `known` 相同时最多挂起 `wait_ms`（上限 25 秒）
  → `{ "version": 3, "state": { "kind": "waiting" | "scanned" | "approved" | "rejected" | "expired" | "failed", ... } }`
  - `scanned`：`username`、`display_name`（手机已扫到，等手机确认）
  - `approved`：`result` = `{ "session_token", "user", "account": { "epoch", "pubkey" }, "nonce": "b64", "sealed": "b64", "approver": "手机名" }`，
    `sealed` 是用一次性密钥加密的账号机密（XChaCha20-Poly1305，密钥 = HKDF(一次性密钥, 票据)，附加数据绑定账号 ID、epoch 与本设备 ID）
  - 票据不存在或已过期：`410 qr_expired`
- `POST /api/v1/auth/qr/cancel` `{ "ticket", "poll_secret" }`：关掉二维码
- `GET /api/v1/auth/qr/{ticket}`（Bearer，手机）→ `{ "device": {...}, "ip": "要登录的设备的公网 IP", "created_at", "expires_at" }`，同时把状态改成 `scanned`
- `POST /api/v1/auth/qr/{ticket}/approve`（Bearer，手机）`{ "nonce": "b64", "sealed": "b64" }`：服务器给那台设备登记、建会话（不再要两步验证码），审计 `user.login_qr`；
  一张票据只能确认一次（`409 qr_used`）
- `POST /api/v1/auth/qr/{ticket}/reject`（Bearer，手机）

### 3. 设备

- `POST /api/v1/devices/certificate`（Bearer）`{ "cert": "b64(postcard DeviceCert)", "signature": "b64" }` → `{ "ok": true }`
  登录后上传本设备在本账号下的证书。服务器校验签名与账号公钥一致。
- `GET /api/v1/devices`（Bearer）→ `{ "items": [ClientDevice] }`，本账号下所有设备（含在线状态、证书）
  ```json
  { "id": "hex32", "kind": "worker", "platform": "linux", "os_version": "", "arch": "", "hostname": "web-01",
    "app_version": "", "online": true, "last_seen_at": 0, "cert": "b64", "cert_signature": "b64",
    "public_ip": "1.2.3.4", "last_ip": "1.2.3.4", "macs": ["AA:BB:CC:DD:EE:FF"],
    "update_version": "0.1.0.95",
    "update_state": { "stage": "downloading", "version": "0.1.0.95", "done": 3145728, "total": 33554432, "error": "",
                      "started_at": 0, "updated_at": 0 } }
  ```
  `update_state`：正在进行、完成不到 1 分钟或失败不到 10 分钟的升级（被控端经信令报的，谁发起的都有），没有时不出现。
  `stage`：`checking` / `downloading` / `installing` / `restarting` / `done`（以新版本重新上线）/ `failed`（`error` 是原因，旧版本照常运行）。
  变化时服务器向本账号各端推 `device_update`（docs/protocol.md 2.6）。
- `POST /api/v1/devices/{id}/upgrade`（Bearer）`{ "cert": SignedBlob, "request": SignedBlob }` → `{ "version": "0.1.0.95" | null }`
  经服务器让本账号下的被控端升级，不用先建端到端连接：`cert` 是本机设备证书，`request` 是本机设备密钥签名的
  `UpgradeRequest { v, controller_device, target_device, account_id, nonce, issued_at }`（postcard，域 `lemon-galaxy/upgrade-request/v1`）。
  服务器核对证书是这台设备、这个账号的，经被控端的信令转给它（`upgrade_request`），最多等 25 秒它的回复；签名与权限由被控端核对。
  `version` 是开始升级到的版本，`null` 表示已是最新。失败：`409 offline`、`409 upgrade_unsupported`（被控端还没报过升级进度，是老版本：
  主控端退回端到端的 `MgmtReq::ApplyUpdate`）、`403 upgrade_denied`（被控端拒绝，原因在 message）、`409 upgrade_failed`、`504 upgrade_timeout`。
  审计 `device.upgrade`。老服务器没有这个接口（空的 404）时主控端同样退回端到端。
- `DELETE /api/v1/devices/{id}`（Bearer）→ 从本账号移除该设备（远程注销）
- `GET /api/v1/account/revocations`（Bearer）→ `{ "list": "b64", "signature": "b64" }`；`PUT` 同结构（由主控端用账号签名密钥签）

### 4. 加密库 vault

- `GET /api/v1/vault?since=<version>`（Bearer）→ `{ "items": [VaultItem], "version": 123 }`
- `PUT /api/v1/vault/{item_id}`（Bearer）`{ "kind": "ssh_host", "ciphertext": "b64", "nonce": "b64", "base_version": 12 }`
  → `{ "version": 13 }`；`base_version` 与服务器不一致时 `409 conflict`（客户端合并后重试）
- `DELETE /api/v1/vault/{item_id}`（Bearer）`?base_version=` → `{ "version": 14 }`

`VaultItem`：`{ "id": "uuid", "kind": "...", "ciphertext": "b64", "nonce": "b64", "version": 13, "deleted": false, "updated_at": 0 }`
kind：`folder`、`device_meta`、`ssh_host`、`rdp_host`、`credential`、`snippet`、`known_host`、`preferences`。明文结构见 ffi.md。

### 5. AI 网关

- `GET /api/v1/ai/models`（Bearer）→ `{ "enabled": true, "max_mode": "confirm_dangerous", "items": [{ "provider_id": 1, "provider_name": "OpenCode Go", "id": "glm-5.2", "name": "GLM-5.2", "vision": false, "tools": true, "context_length": 200000 }] }`
- `POST /api/v1/ai/chat/completions`（Bearer）OpenAI Chat Completions 兼容请求体，额外字段：
  `"lg_provider_id": 1`、`"lg_conversation_id": "ascii-id"`、`"lg_device_ids": ["..."]`（用于用量统计）。
  服务器校验授权与额度、注入 API Key 与供应商要求的请求头后原样转发；`stream: true` 时以 SSE 原样回传，并在流里读取 usage 计量。
  超额：`429 { "error": { "code": "quota_exceeded" } }`；未开通：`403 ai_disabled` / `403 model_not_granted`。

### 6. 自动更新

- `GET /api/v1/updates/latest?component=&platform=&arch=&current=` → `{ "available": true, "version": "...", "url": "/api/v1/updates/files/{id}", "size": 0, "sha256": "...", "signature": "b64" }`
  另有 `notes`：应用里「更新说明」显示的纯文字——取发布页的「更新内容」一节（下载表格、快速开始等不要），列表项换成「• 」、去掉链接与格式标记；
  `current` 之后服务器上留着的每一版都带上（新的在前，多版时每段前加「版本 x」）。没有可显示的说明时为空串。整理规则在 galaxy-proto `app_release_notes`，客户端拿到后再整理一遍（兼容老服务器）。
  组件：`control`、`worker`（被控服务单文件）、`worker-desktop`（被控端桌面端：Windows 压缩包平台 `windows` / `windows7` / `windowsxp`，Linux 安装包平台 `linux-deb` / `linux-rpm`，见 [auto-update.md](auto-update.md)）、`mobile`、`server`。
- `GET /api/v1/updates/files/{id}` → 文件。支持断点续传：带 `Range: bytes=起点-`（只认一段）回 206 与 `Content-Range`，起点超出文件回 416；不带 Range 回整个文件

### 6.1 语音输入模型

- `GET /api/v1/voice-models/{model}/{file}`（要登录）→ 手机端语音输入用的 sherpa-onnx 模型文件，Range 续传同上。
  只发 galaxy-proto `voice.rs` 清单里的模型与文件（清单里写死每个文件的大小与 SHA-256，客户端下完自己核对）。
  文件在服务器数据目录 `voice-models/<model>/`；没有（或大小不对）时回 `404 not_found`，同时在后台从官网补齐，见 [voice-input.md](voice-input.md)。

### 7. WebSocket 信令 `GET /api/v1/ws`

请求头 `Authorization: Bearer <session_token>`；临时协助模式（未登录）用 `?assist=1&device_id=...`。
消息为 JSON 文本帧，字段 `t` 表示类型，细节见 protocol.md。

### 8. TCP 中转 `GET /api/v1/relay?token=<relay_token>`

WebSocket 二进制帧，每帧一个 UDP 数据报的内容。详见 protocol.md。
