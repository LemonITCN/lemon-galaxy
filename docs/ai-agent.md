# 工具执行与安全规则（外部智能体经 MCP 操作设备）

LemonGalaxy 不再内置 AI 对话。要用 AI，在桌面客户端的 MCP 页把 LemonGalaxy 接到 Claude Code、Codex、Cursor 等
外部智能体（docs/mcp.md）。本文说明这些工具调用在 LemonGalaxy 里怎么确认目标、判定风险、请用户确认与执行。

## 1. 架构

```
外部智能体（Claude Code 等）
   │ MCP（本机 HTTP / stdio）
   ▼
桌面主控端（control）galaxy-mcp ── galaxy-agent 工具执行引擎（目标确认 / 风险判定 / 档位 / 确认卡片 / 遮蔽）
                                        │
                                        └── 端到端加密 QUIC ──> 被控端 galaxy-host（权限上限 + 绝对禁止 + 执行 + 日志）
```

- 外部智能体每调用一个工具，主控端经 `Agent::call_external` 走一遍：确认目标 → 判定风险与档位 → 必要时请用户确认 → 执行 →
  结果遮蔽敏感信息、截断后交回。调用可以并发，调用方断开（丢弃 future）即撤销这一步挂着的确认。
- 服务器不参与：不转发大模型请求，也看不到工具调用；工具执行经端到端加密会话发到被控端，服务器无法注入任何命令。
- 被控端是最后一道闸：本机机主设的 AI 上限和绝对禁止清单在被控端强制执行，主控端被攻破也绕不过去。
- 设备在第一次用到时才连接；外部智能体第一次使用某台设备时，界面弹「连接 某设备」的确认卡片（完全信任档除外）。
- 账号级只读工具（不需要确认）：`list_devices`（设备与 SSH 主机，含离线）、`list_snippets`、`list_port_forwards`、`recent_activity`（最近的登录与连接记录，服务器 `GET /account/activity`）。
- **本机**：桌面客户端（Mac、Windows）的目标 `local` 是用户正在用的这台电脑，在设备目录里，第一次用时和其他设备一样先请用户同意。
  在客户端进程里执行，复用被控端同一套命令执行、文件读写（含 AI 改动前备份）、终端、截图与控件树代码，不经过网络；
  动作记进本机被控日志（标记为 AI）。手机端没有 MCP 服务。
- 上限：单步命令默认超时 120 秒（可在调用里指定，最长 30 分钟）；返回给外部智能体的文字单次最多 64 KB（截断中间部分）。
- 用户随时可以在 MCP 页停止；被控端本机也可以一键停止所有 AI 操作。

## 4. 工具

设备工具都带 `target`（目标 ID）与 `reason`（智能体说明为什么做这一步，显示在确认卡片上）。完整清单与参数见 galaxy-mcp 的 tools.rs。

| 工具 | 适用 | 说明 |
|---|---|---|
| `run_command` | 全部 | 非交互执行命令。参数：`command`、`cwd?`、`timeout_s?`、`shell?`（Windows 可选 powershell / cmd）。返回 stdout、stderr、退出码、是否超时 / 截断 |
| `terminal_open` / `terminal_send` / `terminal_read` / `terminal_close` | 全部 | 交互式终端（top、安装向导、需要输入的程序）。`terminal_send` 支持特殊键名（`<Enter>`、`<C-c>`、`<Up>` 等）；`terminal_read` 返回当前屏幕文字 |
| `read_file` | 全部 | 读文本文件，支持行范围；二进制只回大小与类型 |
| `write_file` | 全部 | 写整个文件（新建或覆盖） |
| `edit_file` | 全部 | 精确替换：`old_text` 必须唯一出现，替换为 `new_text`；界面显示改动对比 |
| `list_dir` | 全部 | 列目录 |
| `search_files` | 全部 | 按文件名 / 内容搜索 |
| `upload_file` / `download_file` | 全部 | 主控端本机文件（绝对路径）↔ 目标，单个文件最大 256 MB；下载会覆盖本机已有文件时算危险操作 |
| `list_displays` | 图形界面 | 列出目标的屏幕 |
| `screenshot` | 图形界面 | 截取某个屏幕，长边不超过 1568 像素 |
| `ui_tree` | 图形界面 | 读取 Windows UIA / macOS 辅助功能控件树（窗口、按钮、输入框、文字及屏幕坐标），不看图也能操作图形界面 |
| `mouse` | 图形界面 | `action`：move / click / double_click / right_click / drag / scroll；坐标基于最近一次截图（自动换算回真实像素） |
| `keyboard` | 图形界面 | `type`（输入文字）或 `key`（组合键，如 `cmd+c`、`ctrl+alt+delete`） |
| `system_info` | 全部 | 一次取回系统版本、主机名、运行时间、CPU、内存、各磁盘容量与剩余、网络地址（只读） |
| `app_list` / `app_state` / `app_click` / `app_set_value` / `app_type` / `app_key` / `app_scroll` / `app_action` / `app_open` | 支持 `computer_use` 的 Mac、Windows | 后台操作某个应用，不抢用户鼠标键盘，带 AI 专属光标；每个外部客户端第一次操作某个应用先请用户允许（完全信任档除外）。详见 docs/computer-use.md |
| `wait` | 全部 | 等待若干秒（最长 30 秒） |
| `wake_device` | 账号里的设备 | 经同一网络里在线的设备给目标发唤醒包（只读档拒绝） |
| `request_secret` | 全部 | 需要密码时调用：界面弹安全输入框，用户输入的内容直接送到被控端（写入终端或输入框），**外部智能体看不到** |

## 5. 权限档位

| 档位 | 代码 | 行为 |
|---|---|---|
| 只读 | `read_only` | 只允许判定为只读的操作（读文件、列目录、搜索、截图、控件树、只读命令）；其他一律拒绝（智能体会收到「被拒绝：当前为只读模式」） |
| 每步确认 | `confirm_all` | 每个会改变状态的操作都要用户确认；只读操作自动放行 |
| 危险操作确认 | `confirm_dangerous` | 默认档。安全与普通操作自动执行；危险操作和「看不懂」的操作要确认 |
| 完全信任 | `full_trust` | 全部自动执行（绝对禁止清单除外）；可设时限，到时自动回到之前的档位 |

另有 `off`（禁止 AI），只用作被控端机主的上限。

**实际档位 = min(MCP 页选择的档位, 被控端机主给该账号的上限)**，顺序为 `off < read_only < confirm_all < confirm_dangerous < full_trust`。

### 5.1 自定义规则

用户可以按「全局 / 分组 / 单个目标」设规则，优先级高于档位（但不能越过上限和绝对禁止）：

```
allow   run_command  "systemctl status *"
ask     run_command  "docker *"
deny    run_command  "reboot"
deny    write_file   "/etc/**"
allow   mouse        *
```
命令规则按「拆分后的每一条简单命令」匹配（见下节），通配符 `*` 匹配任意参数，路径规则支持 `**`。

### 5.2 风险判定

不靠关键字匹配。命令先在本地按 shell 语法解析（bash / sh / zsh 用 brush-parser 生成语法树；PowerShell 用内置的轻量解析器拆分管道与语句，复杂语法一律视为看不懂），把管道、`&&` / `||` / `;`、子 shell、`$(...)`、反引号里的每一条简单命令都拆出来，逐条判定，整体风险取最高。

| 级别 | 含义 | 例子 |
|---|---|---|
| `read` | 只读 | ls、cat、head、tail、grep、find（不带 -delete/-exec）、ps、top -b -n1、df、du、free、uptime、uname、whoami、id、ip addr、ss、netstat、journalctl、systemctl status、docker ps/logs/inspect、git status/log/diff、Get-Process、Get-Service、Get-ChildItem、Get-Content |
| `normal` | 常规改动 | mkdir、touch、cp（不覆盖重要路径）、写入新文件、git pull/commit、apt/yum/brew install、pip install、npm install、systemctl start/enable、docker run/pull、编辑工作目录内文件 |
| `dangerous` | 危险 | rm / rmdir / unlink / shred / find -delete / truncate、覆盖已存在的文件、mv 覆盖、chmod -R、chown、useradd/userdel/passwd/usermod、iptables/nft/ufw/firewall-cmd/netsh、ip route/link 修改、mkfs/fdisk/parted/dd/wipefs/mount/umount、reboot/shutdown/poweroff/halt、kill/killall/pkill、systemctl stop/restart/disable/mask、crontab、apt/yum remove/purge、docker rm/rmi/prune/system prune、kubectl delete、git push --force / reset --hard / clean -fd、数据库 DROP / DELETE / TRUNCATE / UPDATE（无 WHERE）、sudo / su、curl/wget 管道到 sh、写入 /etc /boot /usr /bin /sbin /lib /var/lib、Windows 的 Remove-Item / del / rd / format / diskpart / reg delete / Stop-Service / Restart-Computer / Set-ExecutionPolicy |
| `unknown` | 看不懂 | eval、source 未知脚本、base64 -d 后执行、`bash -c "$变量"`、python -c / perl -e / node -e / ruby -e 内联脚本、执行刚写入的脚本、解析失败的命令、未知程序 |

在 `confirm_dangerous` 档，`dangerous` 与 `unknown` 都要确认。调用里带的自评 `risk`（`low|medium|high`）只能把级别往高调。

图形界面操作的判定：点击、输入默认 `normal`；控件树或 OCR 显示目标按钮文字含「删除 / 移除 / 清空 / 格式化 / 卸载 / 发送 / 提交 / 支付 / 购买 / 确认 / 重启 / 关机」或英文对应词时为 `dangerous`；向密码框输入为禁止（必须用 `request_secret`）。

### 5.3 绝对禁止清单（任何档位、任何规则都无法放行，只能人手动操作）

- 格式化 / 抹除系统盘或根分区（mkfs 作用于已挂载根设备、dd 写入系统盘、diskpart clean 系统盘）
- `rm -rf /`、`rm -rf /*`、`rm -rf ~`、`Remove-Item C:\ -Recurse` 等删除整个系统或家目录
- fork 炸弹
- 停止、卸载、删除或修改 LemonGalaxy 被控端自身（服务、程序文件、配置、数据目录），关闭其防火墙放行
- 修改被控端本机的 LemonGalaxy 安全设置（权限、AI 上限、账号登录）
- 读取 LemonGalaxy 自身的密钥文件

主控端与被控端都执行这份清单；被控端的判定是最终判定。

## 6. 确认界面

需要确认时，界面显示一张卡片：目标设备、工具、完整命令（或点击位置的截图标注 / 文件改动对比）、风险级别与原因（判定器原因 + 智能体说明）。
按钮：允许一次 / 同类都允许 / 拒绝（可附理由回给智能体）/ 修改后执行（可编辑命令）。
完全信任档也逐条展示执行记录。

## 7. 其他安全措施

- **被控端提示**：AI 操作期间，被控端显示「AI 正在操作（发起人：某某）」，提供停止按钮；Linux 写入日志并可用命令查看。
- **密码不经过智能体**：见 `request_secret`。
- **敏感信息遮蔽**：结果交回外部智能体前，自动替换私钥块、`AKIA...` 类云厂商密钥、JWT、`password=`/`token=`/`secret=` 形式的值、URL 中的账号密码、`.env` 文件里的值等为 `[已遮蔽]`。
- **自动备份**：AI 发起的覆盖写入、编辑、删除，被控端先把原文件复制到 `数据目录/ai-backup/<对话>/<时间>/`，保留 7 天；界面「撤销 AI 的文件改动」一键恢复。
- **独立日志**：被控端单独记录每个 AI 操作（谁、哪个 MCP 客户端、命令、结果码）。
