# 连接与会话协议

## 1. 总览

```
主控端 ── WebSocket(TLS) ──┐                ┌── WebSocket(TLS) ── 被控端
                            ├── 服务器 7443 ──┤
主控端 ── UDP 探测/中转 ────┘                └──── UDP 探测/中转 ── 被控端

主控端 ════════ QUIC（局域网 / 公网直连 / 服务器中转，路径可随时切换）════════ 被控端
```

- 信令走 WebSocket（JSON）；两端之间的业务走 QUIC，端到端加密认证（security.md 第 5 节）。
- 每个端只开一个 UDP 套接字（下称「魔法套接字」），QUIC 数据包、两端探测包、服务器探测与中转包都从这一个口进出。
  QUIC 看到的对端地址是一个固定的虚拟地址，真实发往哪条路径由魔法套接字决定，所以换路径对 QUIC 完全透明，连接不断。

## 2. WebSocket 信令

`GET /api/v1/ws`，文本帧，JSON，`t` 为消息类型。

### 2.1 认证

1. 服务器 → `{"t":"hello","nonce":"b64","server_time":ms}`
2. 客户端 → `{"t":"auth","device_id":"hex32","signature":"b64","macs":["AA:BB:CC:DD:EE:FF"]?}`，签名内容 `"lemon-galaxy/ws-auth/v1" || nonce`，用设备身份密钥。
   被控连接附带本机网卡 MAC（有私网 IPv4、非虚拟、非随机化地址，最多 8 个），服务器记下供远程开机用。
   已登录设备同时带 HTTP 头 `Authorization: Bearer <session_token>`；临时协助模式（未登录）用 `?assist=1` 且不带令牌。
3. 服务器 → `{"t":"ready","device_id":"...","public_ip":"1.2.3.4","udp_port":7443,"assist_code":"123456789"?}`

### 2.2 推送

- `{"t":"presence","device_id":"...","online":true}`：本账号设备上下线
- `{"t":"devices_changed"}`、`{"t":"vault_changed","version":123}`、`{"t":"revocations_changed"}`
- `{"t":"session_revoked"}`：本设备会话被注销，客户端回到登录页
- `{"t":"account_reset","user_id":3}`：账号被管理员重置密码，worker 将该账号标为「需要重新登录」

### 2.3 发起连接

主控端 → `{"t":"connect","req_id":"r1","target":"<device_id>","mode":"control"}`
临时协助：`{"t":"connect","req_id":"r1","mode":"assist","assist_code":"123456789"}`

服务器校验（目标在线；control 模式下目标设备登录了发起者的账号且未吊销；assist 模式下设备码存在），分配：

- `conn_id`：16 字节随机
- 连接票据 `ConnTicket`（security.md），服务器签名
- 两个中转令牌（每端一个，16 字节随机）

服务器 → 被控端：
```json
{"t":"incoming","conn_id":"b64","mode":"control",
 "from_device":"hex32","from_user":{"id":3,"username":"alice","display_name":"Alice"},
 "ticket":"b64","ticket_sig":"b64","relay_token":"b64",
 "peer_public_ip":"1.2.3.4","same_public_ip":true}
```
服务器 → 主控端：
```json
{"t":"connect_ok","req_id":"r1","conn_id":"b64","target":"hex32",
 "ticket":"b64","ticket_sig":"b64","relay_token":"b64",
 "peer_public_ip":"5.6.7.8","same_public_ip":false}
```
失败：`{"t":"connect_error","req_id":"r1","code":"offline|forbidden|not_found|rate_limited"}`

经中转节点（6.2）时，`incoming` 与 `connect_ok` 多一个 `relay_node`：`{"id":2,"name":"美西","addr":"us.example.com:7443","fingerprint":"sha256-…"}`，
两端的 UDP 中转、TCP 中转都找这台节点，令牌由主服务器事先在节点上登记好。重试时 `connect` 带 `exclude_nodes`（刚才不通的节点编号），服务器这次不选它们。

### 2.4 交换候选地址

双方各自收集候选地址后发给服务器，服务器原样转给对方（可多次发送，增量）：
```json
{"t":"candidates","conn_id":"b64","items":[{"addr":"192.168.1.5:51820","kind":"host"},{"addr":"[240e::1]:51820","kind":"host"},{"addr":"1.2.3.4:40001","kind":"srflx"}]}
```
kind：`host`（本机网卡地址）、`srflx`（服务器看到的公网地址）、`lan`（局域网发现得到的地址）。

### 2.5 状态上报与关闭

- 客户端 → `{"t":"conn_state","conn_id":"b64","path":"lan|direct|relay_udp|relay_tcp","rtt_ms":12}`（只用于后台统计与展示）
- 任一方 → `{"t":"conn_close","conn_id":"b64"}`；服务器转给对方，并释放中转令牌。

### 2.6 远程升级与升级状态

- 服务器 → 被控连接 `{"t":"upgrade_request","req_id":"…","cert":{"data":"b64","sig":"b64"},"request":{"data":"b64","sig":"b64"}}`：
  主控端经 `POST /api/v1/devices/{id}/upgrade` 要它升级。被控端按 docs/security.md 5.2 核对后与端到端的 `MgmtReq::ApplyUpdate` 走同一条路，
  回 `{"t":"upgrade_reply","req_id":"…","version":"0.1.0.95"}`（已是最新时不带 `version`；没开始时带 `code`：`denied` / `unsupported` / `failed` 与 `message`）。
- 被控连接 → 服务器 `{"t":"update_status","progress":{"stage":"Downloading","version":"0.1.0.95","done":1,"total":2,"error":""}}`：
  本机升级进度变了就报（每秒最多一次；每次连上先报一次当前的，没有进行中的升级时不带 `progress`）。谁发起的都报：远程升级、本机「立即更新」、定时自动更新。
  服务器据此记每台设备的升级状态（同一轮沿用开始时间；以目标版本重新连上即记「已完成」；完成的保留 1 分钟、失败的保留 10 分钟），
  报过这个消息的被控连接才算能经服务器转发升级请求（老版本不报，主控端退回端到端）。
- 服务器 → 账号的各端 `{"t":"device_update","device_id":"hex32","state":{…}}`：某台设备的升级状态变了（与设备列表里的 `update_state` 同结构，`state` 不出现表示清掉）。

## 3. 服务器 UDP 协议

服务器 UDP 端口与 TCP 端口号相同。每个包以 4 字节魔数 `00 4C 47 53`（`\0LGS`）开头，第 5 字节为类型：

| 类型 | 方向 | 内容 |
|---|---|---|
| `0x01` BindRequest | 客户端 → 服务器 | `txn[12]` |
| `0x02` BindResponse | 服务器 → 客户端 | `txn[12]` + 观察到的地址 |
| `0x10` RelayBind | 客户端 → 服务器 | `token[16]`：把这个令牌绑定到发送方 UDP 地址 |
| `0x11` RelayBound | 服务器 → 客户端 | `token[16]` |
| `0x12` RelayData | 客户端 → 服务器 | `token[16]` + 负载：转发给对端 |
| `0x13` RelayDeliver | 服务器 → 客户端 | `token[16]`（收方自己的令牌）+ 负载 |
| `0x20` Keepalive | 客户端 → 服务器 | `token[16]`，保持 NAT 映射 |

地址编码：`family u8 (4|6)` + IP（4 或 16 字节）+ `port u16 BE`。

中转只在同一 `conn_id` 的两个令牌之间转发；令牌在连接关闭或 10 分钟无流量后失效。服务器按设置限速。

### 3.1 TCP 中转

UDP 不通时，客户端打开 `wss://服务器/api/v1/relay?token=<b64url 令牌>`，二进制帧即负载。
两端可以一端走 UDP 中转、另一端走 TCP 中转，服务器负责桥接。

TCP 中转里走的是 QUIC 包，TCP 自己不丢包，网络带不动时 QUIC 收不到丢包信号、包全排在 TCP 缓冲里（2026-12 实测排到五六秒）。所以两头
（客户端 `galaxy-net relay_tcp.rs`、服务器 `ws.rs`）的发送队列给每个包记入队时刻，写出前已排超过 150 毫秒的丢掉；系统 TCP 缓冲里没发出的量
用 `TCP_NOTSENT_LOWAT` 限在 64 KB（Linux / macOS；Windows 客户端把发送缓冲固定 256 KB）。

## 4. 两端之间的探测包（disco）

直连路径上的探测包以魔数 `00 4C 47 44`（`\0LGD`）开头（首字节 0x00 不可能是合法 QUIC 包，因为 QUIC 固定位必须为 1）：

- `0x01` Ping：`conn_tag[8]` + `txn[12]`
- `0x02` Pong：`conn_tag[8]` + `txn[12]` + 观察到的发送方地址

`conn_tag = SHA-256(conn_id || "lemon-galaxy/disco/v1")[0..8]`。探测包不做加密认证，只用来选路；安全由 QUIC 握手与端到端认证保证。
中转路径上同样跑 Ping/Pong（封装在 RelayData 里），用来测中转的 RTT。

## 5. 局域网发现

UDP 端口 7444；IPv4 组播 `239.255.71.71`、IPv4 广播 `255.255.255.255`、IPv6 组播 `ff02::4c47`。被控端在所有网卡上监听（允许端口复用）。

`lan_key = HKDF-SHA256(ikm = 账号公钥, salt = "lemon-galaxy/lan/v1", info = "", 32)`。只有同账号的设备（以及服务器）知道账号公钥，同一网络里的陌生人无法构造查询，也认不出回应。

查询（主控端 → 组播/广播）：
```
00 4C 47 51 ('\0LGQ') | ver u8 = 1 | nonce[16] | target_device[16]（全 0 表示同账号的任意设备）| reply_port u16 BE | mac[16]
mac = HMAC-SHA256(lan_key, "q" || nonce || target_device || reply_port)[0..16]
```
回应（被控端 → 查询方 IP:reply_port，即主控端的魔法套接字）：
```
00 4C 47 52 ('\0LGR') | ver u8 = 1 | nonce[16] | device_id[16] | port u16 BE | n u8 | n × 地址 | mac[16]
mac = HMAC-SHA256(lan_key, "r" || nonce || device_id || port || 地址列表)[0..16]
```
被控端对它登录的每个账号的 `lan_key` 都尝试校验查询。主控端收到合法回应后，把回应的源地址（以及回应里列出的地址）作为 `lan` 候选立即探测。

触发时机：每次发起连接时立即查询（并在 3 秒内重复 3 次）；设备列表页打开时每 10 秒查询一次「任意设备」，用于离线局域网模式下显示「局域网内在线」。

## 6. 选路

1. 收到对端候选后，主控端和被控端都向对方每个候选地址发 Ping（前 3 秒每 200 毫秒一轮，之后每 2 秒），双方都发是为了打开各自的 NAT。
2. 同时，双方立即绑定中转令牌（UDP，3 秒没回应就改 TCP），保证无论如何都能连上。
3. 收到 Pong 的路径算「可用」，记录 RTT。路径评分 = RTT + 类型惩罚 + 丢包惩罚。类型惩罚：`lan`/私网 `host` 0 毫秒、IPv6 直连 3 毫秒、IPv4 直连 5 毫秒、UDP 中转 40 毫秒、TCP 中转 80 毫秒。
   丢包惩罚：每条路径记最近 32 次探测的结果（发出 2 秒没有 Pong 算丢），至少 8 次结果后按丢包率每 1% 加 10 毫秒（丢 20% 加 200 毫秒）。
3.1 UDP 中转绑上了也一直盯着：正在走 UDP 中转、且它最近至少 10 次探测的丢包率不低于 8% 时，另开 TCP 中转，两条都在时按评分选。
   有的网络出国 UDP 被运营商限速丢包（实测家用宽带到海外服务器丢 20%），画面拆成的 UDP 包凑不齐整帧；TCP 中转不受影响。
   开了 TCP 中转后不再发 UDP 保活：服务器收到 UDP 绑定或保活会把这一端的去向改回 UDP，下行又走回丢包的 UDP。
   测试用环境变量 `LEMON_GALAXY_TEST_UDP_LOSS=百分比` 按比例丢掉与服务器之间的 UDP 中转包（收发各算一次），复现这种网络。
3.2 已经因 UDP 中转丢包开了 TCP 中转、UDP 中转探测丢包仍不低于 4% 时，选路不再考虑 UDP 中转（以前 TCP 那头一排队往返变长，
   又按评分切回丢包的 UDP，拥塞窗口被丢包压到几 KB，两边来回切，画面一直出不来）。
   测试用 `LEMON_GALAXY_FORCE_RELAY=udponly`：只走 UDP 中转、丢包也不开 TCP 中转；被控端设 `LEMON_GALAXY_TEST_TONE=1 LEMON_GALAXY_TEST_VIDEO=1` 出合成画面测链路。
4. 魔法套接字始终把 QUIC 包发到当前评分最低的可用路径；初始没有直连路径时走中转。
5. 连接建立后持续每 5 秒探测一次所有候选，评分好出 10 毫秒以上就切换。当前路径连续 3 次探测无回应，立即退回次优路径。
6. 网卡变化（换 Wi-Fi、插网线）时重新收集候选并通过信令发给对方。
7. 虚拟网卡（docker*、br-*、veth*、vmnet*、vboxnet*、utun*、tun*、tap*、zt*、tailscale*）的地址仍然尝试，但类型惩罚加 20 毫秒。

### 6.0 发起连接的重试

- 信令没连着（手机刚回到前台、换了网络、刚断开在等退避）：先叫醒信令马上重连（不等退避），等服务器最多 10 秒；
  一直连不上、而局域网里看得到对方时才走 6.1 的离线连接，否则报「连不上服务器」。以前只等 2 秒就改走局域网，不在同一局域网时必然失败。
- 连接请求发出后 4 秒没有任何回应（服务器收到就马上回）：当作信令假死，断开信令重连后再发一次。
- 拿到 `connect_ok` 后 6 秒还没收到对方的候选：来连通知没送到（对方信令刚好在重连），发 `conn_close`，换一次新连接再试一次；
  直连和中转一时都没通（QUIC 15 秒没建立）同样再试一次。对方回 `conn_close`（关了远程、没开临时协助）时直接报错。临时协助不重试（对方要再点一次允许）。
- 各端刷新设备列表、打开设备列表页时也叫醒信令：断着时马上重连，连着但 3 秒没收到过消息时发 ping，4 秒没回应就重连。
- 同一台设备的新连接复用魔法套接字里的对端对象、只换连接标记；断开时的延迟清理（等关闭包发出去）只在连接标记没变时才拆，
  断开后马上重连的新连接不会被拆掉。

### 6.2 中转节点（从服务器）

打洞本身是两端直接互发包，不经服务器；离用户近的服务器真正起作用的是中转（打不通时画面经它转发）和公网地址探测。
所以账号、设备、信令都只在主服务器，另起的服务器以「中转节点」身份加入，只做 UDP / TCP 中转与地址探测，不存数据，挂了也不影响登录。

- 加入：主服务器后台「中转节点」或 `lemon-galaxy-server node invite <名称>` 生成一次性加入码（24 小时有效）；在另一台服务器上运行
  `lemon-galaxy-server --public-host <它的域名或 IP> join '<主服务器地址#指纹>' <加入码>`，它用自己数据目录里的服务器签名密钥当节点身份、
  把对外地址、端口与证书指纹报给主服务器（`POST /api/v1/nodes/join`，见 galaxy_proto::node），写下 `node.json`，之后就以节点身份运行（装了系统服务的自动重启）。
  `lemon-galaxy-server leave` 退回独立服务器。
- 长连接：节点一直连着主服务器的 `/api/v1/nodes/ws`，签主服务器给的随机数认证；主服务器经它登记 / 撤销中转令牌（`relay_create` 等确认、`relay_remove`）、
  下发中转开关与限速，节点每分钟报中转对数与流量。后台删除或停用节点时它不再被选，删除时还通知它别再连。
- 节点列表与延迟：各端连信令时带 `nodes=1`；服务器连上时与节点增减、上下线时推 `{"t":"nodes","items":[…]}`（在线且启用的，主服务器自己固定是 0、不在列表里）。
  各端测到主服务器与每台节点的 UDP 往返（地址探测包，测两轮取小），报 `{"t":"node_rtts","items":[{"id":0,"rtt_ms":38},…]}`；之后每分钟、列表变了、信令重连时再测。
- 每次连接选哪台：两端（主控那条信令、被控那条信令）都带了 `nodes=1` 才考虑节点，否则照旧用主服务器（新旧版本混用时不会连不上）。
  顺序：后台给被控端指定的节点 > 给主控端指定的 > 两端到某台延迟之和最小（主服务器也参与，一样快时优先主服务器）> 都没测到延迟时用主服务器。
  指定的节点不在线、被排除时按延迟选。选中节点后主服务器先在节点上登记令牌，1.5 秒没确认就改用主服务器中转。
- 失败：两端都解析不到节点、经节点 QUIC 一时建不起来、或被控端因找不到节点回了 `conn_close`，主控端换一次新连接并排除这台节点（6.0）。
- 后台可见：设备详情列出这台设备最近一次测到的本服务器与各在线节点的往返（测不到的标「测不到」）；中转节点列表给每台节点「几台测到 / 报过延迟的在线设备数」与延迟中位数，
  报过延迟的设备都测不到某台在线节点时标「各端都测不到 UDP」——地址探测只走 UDP，节点端口只开了 TCP 时自动选择永远不会用它（手动指定仍可 TCP 中转）。
- 主控端会话的 `relay_node()`（FFI）给出这次中转经过的节点名称（经主服务器中转时为空），各端长按路径标记时显示。

### 6.1 离线局域网模式

服务器不可达时：主控端只用局域网发现得到的地址直接探测，QUIC 建立后端到端认证（无票据）。被控端只在「自己也连不上服务器」时接受无票据连接。

## 7. QUIC 参数

- ALPN `lemon-galaxy/1`；主控端是 QUIC 客户端，被控端是 QUIC 服务端。
- 双方用设备身份密钥生成自签证书；TLS 校验交给端到端认证（security.md 5 节）。
- 空闲超时 30 秒，保活 3 秒；启用 DATAGRAM 扩展；最多 256 条双向流、256 条单向流。
- 主控端的连接看门狗：10 秒一个包都没收到（双方保活 3 秒一次，正常时几秒内总会收到）就关掉连接，各端判定会话已断、下次建新连接，
  不复用看着还连着、其实已经不通的连接（以前返回再进远程桌面常因此打不开）。本进程被挂起（切后台、睡眠）醒来那一刻不算。
- 远程桌面第一次打开画面就失败（取屏幕列表、打开画面出错，或一帧没来就被判定没有响应）时，各端断开这台设备的会话、用新连接自动再试一次。
- 魔法套接字给每个对端分配一个虚拟地址 `[fd4c:4778::<序号>]:7` 交给 QUIC 使用。

## 8. 会话协议

所有流上的消息都是「4 字节小端长度 + postcard 编码」的帧，单帧最大 4 MiB。

### 8.1 控制流

主控端打开的第一条双向流。双方先互发 `Hello`（security.md 5 节），被控端校验通过后回 `HelloAck`：

```
HelloAck {
  host: HostInfo { device_id, hostname, platform, os_version, arch, app_version },
  account: Option<u64>,               // 以哪个账号的身份被控（协助模式为 None）
  permissions: Permissions { view, control, files, terminal, clipboard, audio, ai_cap },
  capabilities: Vec<String>,          // "terminal" "files" "exec" "display" "input" "clipboard" "clipboard_offer" "port_forward" "screenshot" "ui_tree" "privacy" "audio" "video_keepalive" "video_nack"
                                      // "virtual_display" + "virtual_display_max=N"（8.6）
}
```
之后控制流用于心跳、会话级事件（被控端本地用户断开、权限变化）。

### 8.2 功能流

主控端每打开一个功能，就开一条新的双向流，第一帧是 `StreamOpen`：

| StreamOpen | 后续消息 |
|---|---|
| `Terminal { attach: Option<String>, shell: Option<String>, cols, rows, env }` | 被控端回 `TerminalOpened { session_id, title }`；之后 主控→被控 `Input(bytes)` / `Resize{cols,rows}` / `Detach` / `Kill`，被控→主控 `Output(bytes)` / `Exited{code}` |
| `Mgmt` | 请求/应答：`ListTerminals`、`KillTerminal{id}`、`TerminalCwd{id}`（回 `Text(目录)`，8.2.1）、`ListDisplays`、`Screenshot{display, max_width, max_height, format}`、`UiTree{display, max_nodes}`、`ClipboardGet`、`ClipboardSet`、`WakeOnLan{mac}`、`HostStatus`、`Inject`、`SetPrivacy{on}`、`VirtualDisplayAdd{width, height, refresh}`（回 `Display(DisplayInfo)`）、`VirtualDisplayRemove{display_id}`（8.6） |
| `Files(op)` | 一次文件操作一条流：`List{path}`、`Stat{path}`、`Read{path, offset, len}`（被控端回多个 `Chunk` + `End`）、`Write{path, offset, truncate, mode, expect_sha256}`（主控端发多个 `Chunk` + `End`，被控端回结果）、`Mkdir{path, parents}`、`Remove{path, recursive}`、`Rename{from, to, overwrite}`、`Chmod{path, mode}`、`Home`、`Realpath{path}`、`Search{root, pattern, max}` |
| `Exec { command, shell, cwd, env, timeout_ms, origin, max_output }` | 被控端流式回 `Stdout(bytes)` / `Stderr(bytes)`，最后 `Done { code, signal, timed_out, truncated, duration_ms }`；主控端可发 `Stdin(bytes)` / `Cancel` |
| `PortForward { host, port }` | 被控端回 `Ok` 后双向透传字节 |
| `Display { display_id, codecs, max_fps, bitrate_kbps }` | 被控端回 `Started { width, height, codec, channel }`；画面走 DATAGRAM；本流上 主控→被控 `Input(InputEvent)` / `RequestKeyframe` / `SetBitrate` / `Stop` / `ClientCursor(bool)` / `Nack(Vec<FragNack>)`（能力 `video_nack`，见 8.3），`CursorShapes(bool)`（能力 `cursor_shape`，见 8.3.1），被控→主控 `Cursor{x, y, visible}` / `Resized{...}` / `CursorShape{id, image}`。`ClientCursor(true)` 表示主控端在本地画光标（跟手）：只有这块屏的所有观看者都要求时，被控端发出的画面才不画光标，并在光标变化时发 `Cursor`（画面像素，光标热点）；主控端只在能力列表有 `client_cursor` 时发 |
| `Clipboard` | 双向 `Update { kind, data }` |
| `Audio { codecs, bitrate_kbps }` | 被控端回 `Started { codec, sample_rate, channels, channel }` 或 `Error`；声音走 DATAGRAM（8.5）；主控端发 `Stop` 或关流即停止 |

`origin`：`User` 或 `Ai { conversation, step }`。被控端对 AI 发起的操作单独套用 AI 上限与绝对禁止清单（ai-agent.md），并单独记日志。

任何 `StreamOpen` 在权限不足时，被控端回 `Error { code: "permission_denied", message }` 并关闭流。

### 8.2.1 把文件拖进终端（传到终端当前目录）

主控端先问出终端现在所在的目录，再用普通的文件操作传过去；全程不往终端里输入任何东西。做法在内核 `galaxy-client` 的 `termdrop.rs`。

- 设备（Linux / macOS，能力 `terminal_cwd`）：`MgmtReq::TerminalCwd { id }`，要终端与文件两种权限。被控端看这个终端前台进程的工作目录；
  前台是 tmux 时取当前窗格的目录。没有这个能力的老被控端：提示先升级。
- SSH 主机：在同一条连接上另开一个 exec 通道跑一段只读的 sh 脚本，按 sshd 子进程的启动次序认出是哪个终端，再读它的工作目录（Linux 的 `/proc`、macOS 的 `lsof`）。
- Windows：没有可靠办法读别的进程的目录，主控端把屏幕上到光标所在行为止的最后几行交给内核，从 `PS C:\x>`、`C:\x>` 提示符里认，再 `Stat` 确认存在。
- 读不到时（终端里又开了 ssh、docker、sudo 等，目录已删、没有写权限）报出原因，不猜别的目录。
- 同名：先查出已有的，由用户选覆盖（文件夹合并）或两份都留（「名字 2」）。不续传；失败或取消时删掉这次新建的半个文件。

### 8.3 画面数据报

```
channel u8 | frame_id u32 LE | frag_idx u16 LE | frag_count u16 LE | flags u8 (bit0 关键帧) | [frag_idx == 0 时: pts_us u64 LE] | 负载
```
接收方按 frame_id 重组。编码端无 B 帧、低延迟模式、无限 GOP（只在被要求时出关键帧），P 帧依赖上一帧。

**发送（被控端内核 `galaxy-host` 的 `vsend.rs`，三个平台共用）**：每路画面一个发送任务，平台层只把编好的帧放进队列。
- 按令牌桶匀速发：速率为画面码率的 6 倍、至少 100 Mbit/s（环境变量 `LEMON_GALAXY_VIDEO_PACE_MBPS` 可改，0 为不限速）。
  局域网往返只有几毫秒，QUIC 拥塞窗口很快涨得很大，不限速时一帧几百 KB 按有线网卡线速冲出去，主控在 Wi-Fi 上时中间成片丢。
- 积压时新的关键帧到了，排在它前面还没发的帧直接丢掉；帧号只按真正发出的帧递增。
- 发过的分片留 1 秒（最多 16 MB），主控端 `Nack` 时优先补发，每片最多补 4 次。

**接收（主控端内核 `galaxy-client`）**：
- 被控端有能力 `video_nack`（新内核都有）：按帧号**顺序**交给解码器（后面的帧先收齐也要等前面的）。缺片立即 `DisplayIn::Nack(Vec<FragNack { frame_id, frags }>)`
  （`frags` 为空表示整帧）：同一帧里后面的分片到了而前面的没到、后一帧的分片到了而这一帧还缺、帧号跳过（整帧要）；
  最后几片丢了又没有后续数据时，安静 max(1.5×往返, 12 毫秒) 后再要；要过还没到的隔 max(2×往返, 25 毫秒) 再要，每帧最多 4 轮。
  挡在最前面的帧等了 max(8×往返, 400 毫秒) 还不齐才算丢帧，按下面老办法等关键帧。帧号一次跳过超过 64 帧直接等关键帧。
  放弃时只扔最早的关键帧之前的帧：已收齐的关键帧交出后，它后面已经到了的帧接着交（以前一起扔了，交出关键帧后要等的下一帧再也不来，
  被控端断网几秒恢复后画面从此停住、数据照常在来）。要交的下一帧没有记录、后面却已有帧时，补个占位整帧要，补不回来同样放弃。
  等关键帧期间，最新的关键帧后面的帧不按「太旧」清掉。
  （Wi-Fi 上即使不拥塞也会成片丢包：Ubuntu 有线 → Mac Wi-Fi 用纯 UDP 实测 10 Mbit/s 时丢 5%～20%。一帧几十上百片，不补发几乎帧帧作废。）
- 老被控端（没有 `video_nack`）：
  - 丢帧的判定：一帧的分片 150 毫秒没有新的到达（按最后一片算，大关键帧慢慢传不算丢）；后一帧先收齐（前面没收齐的作废）；帧号跳号（整帧一片都没收到）。
  - 丢帧后到下一个关键帧之前，收齐的帧也不交给解码器（画面停在最后一张好的帧，不花屏），立刻发 `RequestKeyframe`，之后每 500 毫秒重催；刚打开画面时也从第一个关键帧开始交。

画面结束：本流结束（被控端结束、出错 `Error`、断线）时主控端必须告诉界面（内核 `VideoSink::on_closed`），自己 `Stop` 的不算。
能力列表有 `video_keepalive` 的被控端（Windows、Linux）空闲时也每秒至少发一帧；主控端 4 秒没交出画面（不管有没有收到数据）先发 `RequestKeyframe` 探一下，
这时若不在等关键帧、数据却还在来，说明重组卡住了，清空重组状态从下一个关键帧重来；10 秒（刚打开、还没收到过数据时 20 秒）没有画面数据，
或者 20 秒一帧都没交出来，就判定「画面没有响应」，`Stop` 并通知界面。界面收到画面结束或会话断开时显示「正在重新连接」并自动重连。

**编码节奏与编码器码率（Windows、Linux 被控端的采集线程共用 `galaxy-host` 的 `pacing.rs`）**：
- NVENC、VA-API、Media Foundation 的 CBR 按配置帧率分码率（每帧平均 = 码率 ÷ 帧率），不看两帧实际隔多久。桌面只在变化时出帧，
  实际每秒几帧到十几帧，按要求的 60 帧分下来每帧只有选定码率的几十分之一（12 Mbps 时约 25 KB），整屏一变就满屏马赛克，实际只用掉
  选定码率的几分之一（Ubuntu 26.04 + RTX 3080 Ti 实测窗口每 100 毫秒变一次：约 11 帧/秒、实际 2.2 Mbps）。所以按最近半秒的实际帧率
  把交给编码器的码率放大（配置帧率 ÷ 实际帧率，最多 4 倍）；VBV 按要求码率的 250 毫秒算，不随放大变（12 Mbps 时单帧最多约 375 KB）。
  openh264 用时间戳码控、macOS VideoToolbox 本来就按时间戳分码率，不放大。
- 画面停下后，按距最后一次变化 80 / 200 / 450 / 900 毫秒把最后一帧再编几次（P 帧补上量化误差，内容没变时几乎不占码率），
  几百毫秒内变清楚；之后每秒保活一次。这一阵变化里最大的帧不到 4 KB（光标闪烁、敲一个字）不补：小块区域本来就清楚，软件编码补一次要几十毫秒 CPU。
  macOS 被控端在 `VideoEncoder.swift` 里按同样规则补编（本机实测补编后 PSNR 29.9 → 32.5 dB）。
- NVENC 设量化参数下限（P 帧 20、I 帧 18）：预算放大后静止画面不往近乎无损里砸码率（不设时实测每帧约 6.5 KB 反复重编噪声、永不收敛）。

发送（被控端 `vsend.rs`，2026-12 中转画面卡死后改）：QUIC 的数据报发送缓冲有 4 MB，以前帧全堆在那里，中转带不动时排队十几秒、过时的帧丢不掉，
关键帧和补发的分片都排在后面，主控端补要几轮放弃再要关键帧，画面一帧也拼不出来。现在按实测排出速度只给 QUIC 留约 60 毫秒的量，其余留在发送任务里；
最早的帧等了 500 毫秒、剩下的还要发 500 毫秒以上时整段丢掉、要新关键帧、到之前不发普通帧。关键帧在排队、刚要过（1 秒内）或刚发完还在路上
（往返 1.5 倍 + 150 毫秒内）时，主控端的 `RequestKeyframe` 不再让编码器出新的。发过的分片留 3 秒供补发。

拥塞控制（`galaxy-net cc.rs`）：cubic 外面包一层，像 BBR 那样量交付速率与最近 10 秒最小往返，在途数据最多
`交付速率 × (1.5 × 最小往返 + 50 毫秒) + 32 KB`（TCP 中转不丢包时 cubic 窗口会涨到一两 MB、在路上排几秒）；丢包时往返没变长、一秒内丢包不超过 30%
时算随机丢包（出国 UDP 常见），不交给 cubic 缩窗口。测试用环境变量 `LEMON_GALAXY_CC=cubic|bbr` 换回原版。

码率自适应（被控端 `rate.rs`）：主控端要求的码率是上限；被控端每秒看一次积压（QUIC 数据报队列 + 发送任务队列里没发出的字节，按当前码率
能发多久）、QUIC 连接的丢包、往返和发送端丢过时帧。连续两秒积压超过 300 毫秒，或两秒合计丢包至少 20 个且超过 25%，或连续两秒往返比最近
最小往返多出 max(100 毫秒, 最小往返一半)，或丢过过时帧，降到七成且不高于交付速率的 75%（2 秒内不再降）；往返撑大时降的记下当时的交付速率，
之后 20 秒内最多升到它的 85%。连续 2 秒平稳就升（不到上限一半时升 50%，否则 30%），最低 300 kbps。以前按单秒丢包 3% 判拥塞、15 秒才升 25%，Wi-Fi 上零星丢包就把码率一路压到 300 kbps、几分钟回不来。
主控端发 `SetBitrate` 视为用户主动选择，直接按新值重新开始。

### 8.3.1 光标形状（本机光标）

远端光标画进画面会比本机鼠标慢一截（采集、编码、网络、解码），桌面主控端上还会和本机光标叠成两个箭头。被控端能报光标形状时
（能力 `cursor_shape`，要求同时有 `client_cursor`），桌面主控端的做法是：

- 画面流上发 `ClientCursor(true)` 与 `CursorShapes(true)`：被控端发出的画面里不画光标，光标形状变化时发
  `CursorShape { id, image }`（打开时先发一次当前形状），位置与是否显示照旧经 `Cursor { x, y, visible }`。
- `image` 是 `CursorImage { width, height, hot_x, hot_y, rgba }`：RGBA 每像素 4 字节、行优先、不预乘，尺寸是被控端这块屏的像素
  （最大 256×256），热点在图内。`id` 是图像内容的指纹（FNV-1a 64）；同一条画面流里某个 id 第一次带图像，之后只发 id，
  主控端按 id 缓存。控制消息排满没发出去的，被控端下次照旧带图像重发；主控端收到不认识的 id 忽略。
- 主控端用本机光标显示远端的形状（按 `DisplayInfo.scale` 换成本机大小，热点对齐），`visible` 为假时本机光标隐藏；
  点击、移动照旧带坐标发出，不依赖画面。
- 平台层（`HostPlatform`）报 `cursor_shape` 能力，在开始采集后报一次当前形状，之后形状变化时再报（`FrameSink::cursor_shape`，
  FFI 是 `EncodedFrameSink.set_cursor_shape`）；同一块屏的多个观看者共用，内核记住最近的形状，新要形状的会话先补发一份。
  macOS 被控端（`CursorShapeReporter.swift`）采集期间每 100 毫秒取一次 `NSCursor.currentSystem`（任何应用设的系统光标），按这块屏的缩放取像素，变了才报；
  无人值守时由会话代理取、经本机通信转给后台服务。取不到（登录界面等）的那一次不报，主控端没收到形状时用默认箭头。
- 被控端不报 `cursor_shape` 时（老版本），桌面主控端改为在远程画面上隐藏本机光标、只看画面里的远端光标，保证只有一个箭头。
  录像时画面里要有光标，主控端录像期间同样改回画面里画光标。
- 安卓、iOS 主控端鼠标模式下同样开这两个，本地画的指针按形状画（热点对齐，大小与画面里一致、随画面缩放，缩得很小时有下限）；`visible` 为假或形状全透明时
  画半透明的内置箭头（鼠标模式下指针是唯一的位置参照，不隐藏）；触控模式两个都关，光标画在画面里。
- Windows 主控端：只看时不开；能控制时形状做成 32 位带 alpha 的系统光标（像素 ÷ `scale` × 本机 DPI 缩放，按 id 与尺寸缓存），只在画面上换（画面外的黑边仍是普通箭头）；不报形状的被控端、录像期间画面上隐藏本机光标。

### 8.4 输入事件

```
InputEvent =
  MouseMove { x, y }                     // 被控屏幕像素坐标
  MouseButton { button: Left|Right|Middle|Back|Forward, down: bool, x, y }
  Wheel { dx, dy }                       // 像素；dy 为正 = 滚轮往上推（内容下移），dx 为正 = 往左（内容右移），与 macOS 关闭自然滚动时的滚轮一致
  Key { code: u32 /* USB HID 用法码 */, down: bool }
  Text { text }                          // 输入法提交的文字
  Touch { id, phase, x, y }              // 触控模式
  SpecialCombo { kind: CtrlAltDel|LockScreen|... }
```

**不卡键（各端都要做到）**：远端「按着」的状态只能由主控端发的抬起来解除，漏一次就一直按着（Windows、macOS 被控机上是真按着，
本地点什么都成了 Ctrl+点击；GNOME Wayland 上普通键还会在每个新输入框里自动重复）。所以：
- 主控端的修饰键（左右 Ctrl、Shift、Alt/Option、Win/Command 共 8 个）按本机**实际状态**对齐：每个键盘、鼠标事件发出前比较一次，
  多的抬起、少的按下；不靠按下 / 松开事件的次数翻转（漏一个事件就反了）。大写锁定按一下就发一次按下即抬起。
- macOS / iPadOS 按着 Command 时系统不给组合键里那个字母的抬起：这类键按下即抬起。
- 主控端远程画面失去焦点、窗口或应用不在前台、关标签时，把发过按下还没抬起的键、修饰键、鼠标键全部抬起。
- 被控端（内核 `galaxy-host` 的 `held.rs`）记住每路画面按下还没抬起的键、鼠标键与触摸，画面结束（主控停了、断线、出错）时全部抬起；
  AI 一次 `Inject` 操作结束时也一样。

### 8.4.1 复制粘贴文件（复制时只交换清单，粘贴时才传）

文字照旧即时同步：主控端发现本机复制了文字就 `ClipboardSet(Text)`；远端复制的由主控端 `ClipboardGet` 拉过来，时机是：
向远端发出复制 / 剪切键后约 0.4 秒、操作过远端后鼠标离开画面或窗口、应用不再是前台、鼠标进入画面。一次只拉一个，拉取期间本机又复制了就重拉；
两边都变了以本机为准，本机复制了不同步的内容（如图片）时先拉一次作基准，之后远端再复制的才算新的。
文件像 UU 远程：**复制时只交换清单，有人粘贴时才传内容，进度显示在粘贴的那一边**。

清单 `ClipOffer { id, entries: [ClipOfferEntry { path, is_dir, size, mtime }] }`：`id` 是复制方生成的随机数；`path` 是用 `/` 分隔的相对路径，
顶层项就是复制的那几项（同名的第二个起加「 2」「 3」），文件夹排在它的内容前面，最多 1 万项（文件与文件夹合计）。
粘贴方落盘前必须 `ClipOffer::validate`：只接受安全的相对路径（没有空段、`.`、`..`、反斜杠、NUL），父文件夹在前，不能写出粘贴目标目录。

**本机复制 → 远端粘贴**（被控端能力列表有 `clipboard_offer`）：
1. 主控端把本机复制的文件展开成清单，`MgmtReq::ClipboardOffer(offer)`（需要剪贴板与文件权限）。被控端校验后交给平台层延迟放进系统剪贴板，应答 `Ok`。
2. 有人粘贴时，被控端向主控端**开反向流**（被控端 `open_bi`，主控端内核一直在 `accept_bi`），第一帧
   `ReverseOpen::ClipboardRead { offer_id, index, offset }`；主控端回 `ClipReadReply::Ok { size }`（文件现在的大小）或 `Error`，
   是 Ok 时接着发原始字节（不分帧）到文件末尾并结束流。被控端中途不要了就 stop 这条流。
   主控端只认本会话最近 4 份清单里的文件项，别的一律拒绝。
3. 没有 `clipboard_offer` 能力的老被控端：主控端照旧把文件整批上传到 `~/.lemon-galaxy/clipboard/<毫秒时间戳>-<随机数>/` 再 `ClipboardSet(Files)`。

**远端复制 → 本机粘贴**（不需要新消息，老被控端也行）：按上面的时机 `ClipboardGet` 得到 `Files[远端路径]`，
主控端用 `fs_stat` / `fs_list` 展开成清单（不下载），放进本机剪贴板；粘贴时按项用 `FileOp::Read { offset }` 读。

**各平台的粘贴方做法**（粘贴方是被控端或主控端都一样）：
- Windows：OLE 数据对象 `CFSTR_FILEDESCRIPTORW` + `CFSTR_FILECONTENTS`（按项给 IStream，读时才取数据），带 `FD_PROGRESSUI`；
  被控端由服务以控制台会话登录用户的身份起一个剪贴板助手进程（`__lg-clip-helper`，同系统的 rdpclip.exe 做法）放这个对象，资源管理器与它同账号同完整性级别；数据经服务与助手之间单独的管道，不挤键鼠事件；
  资源管理器按 Ctrl+V、右键粘贴都显示它自己的「正在复制」进度框。
- Linux：FUSE 虚拟目录 `$XDG_RUNTIME_DIR/lemon-galaxy/clip/<清单 id>/…`，剪贴板给 `text/uri-list` 与 `x-special/gnome-copied-files`（copy）指向它，
  文件管理器复制时才读，显示它自己的进度；没有 FUSE（没有 /dev/fuse 或 fusermount3）时，粘贴请求到来时先下载到暂存目录（自己发进度通知）再给路径。
- macOS（访达不支持从剪贴板延迟粘贴）：照 UU 的做法，剪贴板里放一个隐藏的 0 字节标记文件 `.lemongalaxy-paste-<清单 id 十六进制>`（public.file-url）；
  用 FSEvents 盯全盘，访达在哪个文件夹粘贴，标记文件就出现在哪里：删掉标记，在那个文件夹弹出仿访达的「正在将 N 个项目拷贝到 “xxx”」进度窗口开始传，可取消；
  同名按访达的规则加「 2」。粘贴到桌面、文稿、下载等受保护文件夹时系统会问一次是否允许访问。
- 安卓、iOS 主控端不做文件剪贴板。
- 平台层自己放上去的清单不当成「远端复制了文件」：`ClipboardGet` 不返回指向自己虚拟目录或标记文件的路径，免得来回传。
- 被控端在剪贴板管理请求里把文件路径与协议格式互转（Windows `C:\x` ↔ `/C:/x`），文件类剪贴板要同时有剪贴板与文件权限。

### 8.5 声音

```
channel u8 | seq u32 LE | 一个 Opus 包（48 kHz 立体声，20 毫秒）
```
- 被控端每台机器只采一路系统声音（Windows WASAPI 环回、macOS ScreenCaptureKit），统一转成 48 kHz 立体声后 Opus 编码一次，分发给所有在听的会话；
  第一个会话开始听时才开始采集，最后一个停止时关掉。没有声音时平台层不给数据，也就不发包，`seq` 只在发包时递增。
- 主控端按 `seq` 发现丢包，最多用解码器的丢包补偿补 3 包（60 毫秒），迟到的旧包丢弃。播放端先攒 40 毫秒再出声，积压超过 250 毫秒丢旧的，延迟不累积。
- 权限：需要账号策略里的 `audio`；被控端没有声音输出设备（服务器、虚拟机）时能力列表里没有 `audio`。

### 8.6 虚拟屏

被控端用虚拟屏驱动加出“看不见的显示器”，扩展进桌面，主控像普通屏幕一样开画面（Windows：LemonGalaxy Display 驱动，见 `lemon-galaxy-worker-windows/driver/`；macOS：系统私有接口 CGVirtualDisplay，见 docs/research/virtual-display.md 5.10）。

- 能力：被控端装了驱动、主控有控制权限时，能力列表里有 `virtual_display` 和 `virtual_display_max=N`（主控最多能加的块数，Windows、macOS 为 3）。
  取值用 `galaxy_proto::peer::capability_value`。Linux 被控端、没装驱动的 Windows、系统没有 CGVirtualDisplay 或没授权「屏幕录制」的 macOS 都没有这两项。
- `MgmtReq::VirtualDisplayAdd { width, height, refresh }`：要控制权限。宽 640–7680、高 480–4320、刷新率 24–240（0 表示 60）。
  成功回 `MgmtResp::Display(DisplayInfo)`（`is_virtual` 为真），主控拿它的 `id` 开 `Display` 流；之后 `ListDisplays` 里它也带 `is_virtual: true`。
  失败：`permission_denied`、`unsupported`（没有驱动）、`bad_request`（分辨率不合法）、`limit`（已到上限）、`virtual_display`（驱动或系统报错，`message` 是原因）。
  被控端给新屏的模式表里放了要求的模式（首选）和常见 16:9 / 16:10 分辨率 × 30/60/120/144 Hz。
- `MgmtReq::VirtualDisplayRemove { display_id }`：只能删本会话加的（别的会话的回 `permission_denied`，没有这块回 `not_found`），成功回 `Ok`。
- 归属：虚拟屏属于加它的会话，会话结束时被控端自动删掉（主控没发 QUIC 关闭时要等空闲超时，最多约 30 秒）。最后一块删掉后，显示配置和加屏前不同就恢复原样。
- 无头兜底屏：被控端本机没有任何亮着的显示器（笔记本合盖、没接显示器；不算我们自己的虚拟屏）时，主控 `ListDisplays` 会先自动加一块虚拟屏
  （默认 1920x1080@60，被控端 `lemon-galaxy-worker headless-display off|宽x高[@刷新率]|default` 可改，存在 host.json 的 `headless_display`），
  不占主控的上限；它不属于任何会话，最后一个会话结束 10 秒后仍没有新会话就删掉。
- 消息变体都追加在枚举最后（`MgmtReq` 第 11、12 号，`MgmtResp::Display` 第 7 号），老版本的编码不变；老被控端解不出新请求会直接关流。
- Windows 实现要点：驱动句柄放在会话里的画面代理里，代理退出或崩溃（服务停止、控制台会话切换）时驱动随句柄删屏，不会留下幽灵屏；
  控制台会话切换后代理换会话重启，原来的虚拟屏随之消失，主控要重新加（无头兜底屏在下次列屏时自动补）。
- macOS 实现要点：虚拟屏由有窗口服务器连接的进程建并持有（主控端、菜单栏被控端；无人值守时是负责画面的会话代理，root 后台服务不建），
  进程退出系统即回收；每块屏只有要求的那一个模式（非 HiDPI）。无人值守下换会话时旧代理删掉自己的屏，同样要主控重新加。
