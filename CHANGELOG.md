[English](#english) | [简体中文](#简体中文)

# 📋 Changelog / 更新日志

---

<a id="english"></a>

## English

### 2026-12-04

#### Multi-Model Audit Hardening: Hook Isolation, UTF-8 Tail, Bounded Cache & Cache TTLs
- **Problem**: Independent static code review surfaced several subtle edge cases: `python3 -c` in the Claude hook script could be module-hijacked by a `json.py` in `cwd`; `TailFileReader` decoded bytes before dropping a partial line (causing Latin-1 mojibake on mid-UTF-8 cuts) and buffered unbounded MBs before wiping; `Notification(idle_prompt)` triggered false Red alerts or wiped `Stop` Green alerts; `isInstalled` checked only 1 event and `uninstall` left the script file behind; DB/AX fallback caches had no TTL; 30-day stamp pruning could let old completed tasks turn Green again; and launching twice allowed dual instances to contend on `state.json`.
- **Fix**:
  - Switched hook reporter to `/usr/bin/python3 -I -c` (isolated mode), added `PostToolUse` event tracking, required all events in `isInstalled()`, cleaned up the script on `uninstall()`, and ignored non-actionable `Notification` types (including `idle_prompt`).
  - Sliced incomplete boundary lines at byte level BEFORE UTF-8 decoding in `TailFileReader` and replaced wholesale clear with a 24 MB byte-bounded LRU cache.
  - Added 30s TTLs on SQLite transient fallback caches (including Antigravity subagent queries), a 10m TTL + 24h map pruning + inner group traversal limit on Codex AX, advanced `baselineTimestamp` during 30-day `StateStore` pruning, and added single-instance guard in `main.swift`.

#### Security Hardening: Fail-Closed `~/.claude/settings.json` Hook Management (`7971c03`)
- **Problem**: When `ClaudeHookManager.install()` encountered an existing `~/.claude/settings.json` with a UTF-8 BOM, comments, trailing comma, invalid JSON, or read failure, `try?` swallowed the error and silently overwrote the file from an empty dictionary (wiping `permissions.deny`, `env`, and existing hooks) without backup, and `Data.write(.atomic)` could widen `0600` permissions to the default umask (`0644`).
- **Fix**:
  - Made `install()` and `uninstall()` fail-closed (`ClaudeHookError`) whenever an existing `settings.json` cannot be read, contains invalid JSON, or has an unexpected `hooks` schema — never touching the original file.
  - Added UTF-8 BOM stripping, advisory file locking (`flock`), automatic `0600` pre-modification backup (`settings.json.backup`), strict POSIX mode preservation (`0600` by default / preserved across atomic `open` + `fchmod` + `fsync` + `rename`), `0600` hook event log creation, and UI error banner feedback.

#### Add `community` Experimental Branch & PR Guidelines (`c890550`)
- **Problem**: Community Pull Requests targeting `main` directly risk introducing experimental or conflicting changes into the stable default branch.
- **Fix**: Created the `community` experimental branch on GitHub, added bilingual `CONTRIBUTING.md` and `.github/pull_request_template.md` instructing contributors to target `community`, documented the dual-branch workflow in `README.md` and `README.zh-CN.md`, and redirected open PRs `#1`, `#2`, and `#3` to `community`.

#### Detect Antigravity Tool Approvals & Subagent Waiting Prompts via `raw_summary` (`e5dc3c1`)
- **Problem**: When Gemini (Antigravity) paused for tool/browser/command approval—especially inside a child subagent such as `webview_browser`—the pending approval prompt was not logged to `transcript.jsonl` yet and only lived in `CascadeTrajectorySummary.waiting_steps` (protobuf field 8 of `raw_summary`) on the active conversation or child subagent row, leaving AITrafficLight showing Yellow instead of Red.
- **Fix**: Added `SQLITE_BLOB` support in `SQLiteReader` and decoded protobuf field 8 (`waiting_steps`) in `AntigravityMonitor` for both top-level conversations and active child subagents (bubbling subagent approvals up to their root conversation), turning the traffic light Red immediately with clear approval reasons.

#### Optimize GitHub Discoverability, Description, Topics & Bilingual README Keywords (`1e5bb32`)
- **Problem**: The repository had no GitHub Topics set and its description/README lacked common search terms for multi-agent conversation management, collaboration, and notifications.
- **Fix**: Updated the GitHub repository description (bilingual EN/ZH) and added 16 discoverability topics (`multi-agent`, `ai-agents`, `agent-monitor`, `claude-code`, `codex`, `gemini`, `antigravity`, `ai-workflow`, `notifications`, `macos`, `macos-notch`, `menubar-app`, `swiftui`, `developer-tools`, `productivity`, `vibe-coding`); refined `README.md` and `README.zh-CN.md` introductions to naturally surface key search terms.

#### Document Why Only Claude Code Uses an Optional Real-Time Hook (`01e62a8`)
- **Problem**: Users may wonder why only Claude Code offers an optional Real-Time Hook toggle while Gemini (Antigravity) and Codex do not.
- **Fix**: Added a clear explanation in `README.md` and `README.zh-CN.md`: Gemini and local Codex persist approval/input states directly to local DB/JSONL logs (and Codex Cloud uses Accessibility), whereas Claude Code does not flush `PermissionRequest` confirmation dialogs to JSONL until clicked; AITrafficLight therefore leverages Claude's official Hooks API as a purely local, reversible, opt-in toggle without silently editing `~/.claude/settings.json`.

#### Subtle Recessed Capsule Housing for Notch Traffic Lights (`b8acee0`)
- **Problem**: When all three lights were off or over dark menu bars/wallpapers, the unframed dots in Notch mode had weak visual definition and faded into the dark background.
- **Fix**: Wrapped the three circular lights inside a subtle recessed capsule housing (`0.075` white fill with a `0.75pt` translucent border) inside the matte-black notch wing (`notchOverlap + 98` width), keeping seamless notch fusion while giving clear traffic-light framing.

#### Keep Lights Lit Across Idle WAL Checkpoints & Space Switches (`5c41e6f`)
- **Problem**:
  - When Antigravity or Codex went idle and SQLite checkpointed/closed, the WAL companion files (`-shm` / `-wal`) were removed from disk. Plain `SQLITE_OPEN_READONLY` then failed `sqlite3_prepare_v2` with `SQLITE_CANTOPEN (14)`, returning empty results so unread green lights vanished until a new conversation write recreated `-shm`/`-wal`.
  - Switching macOS Spaces temporarily hid Codex's window from Accessibility queries, causing Codex Cloud (`☁️`) lights to disappear until switching back.
- **Fix**:
  - Added `SQLiteReader.queryOptional` with a strict read-only URI fallback (`?mode=ro&immutable=1`) when `-wal` is absent or empty (zero bytes).
  - Retained the last valid conversation snapshot in `AntigravityMonitor` and `CodexMonitor` whenever a transient DB read error (`nil`) occurs.
  - Retained the last non-empty `CodexAccessibilityMonitor` sidebar snapshot while `ChatGPT.app` remains running across Space switches.

#### Exact Conversation Jumping for Antigravity, Claude Code & Codex (`850253c`)
- **Problem**:
  - Clicking an **Antigravity (Gemini)** task sent an unimplemented `antigravity://conversation/<id>` URL, bringing Antigravity forward without opening the target conversation.
  - Clicking a **Claude Code** CLI session (bare UUID) sent `claude://code/continue?session=<uuid>`, which Claude Desktop rejected because `/continue` and `/needs-input` only accept `local_*` IDs or `last`.
  - **Codex** Accessibility sidebar jumping only checked `windows.first` and exact titles, missing truncated sidebar titles or multi-window setups.
- **Fix**:
  - Added `AntigravityAccessibilityJumper` to scan `AXStandardWindow`/main windows and `AXPress` the sidebar `AXLink` matching `AXURL` `/c/<id>` (with title-prefix fallback).
  - Routed Claude sessions accurately by ID format: `claude://resume?session=<uuid>` for CLI UUIDs, `claude://code/(needs-input|continue)?session=local_*` for desktop local IDs, and `claude://code/<id>` for `cse_`/`session_` IDs.
  - Hardened `CodexAccessibilityMonitor.focusSidebarConversation` with multi-window scanning, `AXRaise`/`AXScrollToVisible`, and truncated-title matching as a fallback to `codex://threads/<id>` and for Cloud (`ax:`) threads.

#### macOS Accessibility Setup & Update Refresh Guide (`08444f5`, `6820347`)
- **Problem**:
  - Users installing or updating from GitHub needed clear instructions on enabling Accessibility permission and refreshing it after rebuilds.
- **Fix**:
  - Added step-by-step Accessibility instructions in `README.md` and `README.zh-CN.md`, explicitly noting that after `git pull` + `./scripts/build_app.sh` updates, toggling the switch off and back on does **not** work due to ad-hoc code-signature changes — users must remove (`-`) the old entry and re-add (`+`) `/Applications/AITrafficLight.app`.

#### Prevent macOS App Nap & Accessibility IPC Hangs (`3e29086`)
- **Problem**:
  - macOS App Nap could pause background polling while working in other apps, and synchronous AX calls could stall if a target app was busy.
- **Fix**:
  - Disabled App Nap (`NSAppSleepDisabled = true` + `ProcessInfo.beginActivity`), moved polling to a background `DispatchSourceTimer`, added `250ms` AX messaging timeouts and a `400ms` tree-walk deadline, and added instant refresh on app/Space switches.

#### Dark Smoked-Glass Contrast on Light Backgrounds (`43d6aea`)
- **Problem**:
  - The drawer looked washed out and hard to read over white/light windows.
- **Fix**:
  - Forced `.darkAqua` appearance on panels and `VisualEffectView`, deepened the smoked-glass backdrop, and increased text/badge contrast.

#### Codex Cloud (`☁️`) Monitoring & Async Input Red State (`c09624f`, `55976b4`)
- **Problem**:
  - Codex Cloud (`☁️`) threads have no local rollout logs, and `request_user_input_async` returned an immediate `{"accepted":true}` ack that cleared the Red state prematurely.
- **Fix**:
  - Added `CodexAccessibilityMonitor` to detect Cloud (`☁️`) red/yellow/green states from the Codex sidebar, kept async user-input prompts Red until user reply or completion, and renamed the Red filter to **待处理**.

---

<a id="简体中文"></a>

## 简体中文

### 2026-12-04

#### 全面修复三模型代码评审指出的安全、乱码、状态机与内存问题
- **问题**：多模型交叉评审发现了几处潜在隐患：Hook 脚本里的 `python3 -c` 可能被当前目录同名 `json.py` 劫持；`TailFileReader` 在切割残行前就做 UTF-8 解码，遇到截断多字节中文会退回 Latin-1 乱码，且缓存只按条数不按字节上限导致大日志下内存波动；Claude Hook 的 `idle_prompt` 误报红灯、普通通知会覆盖刚结束的绿灯、`PostToolUse` 未注册且卸载未删除脚本；DB/AX 兜底缓存缺少 TTL；30 天已读记录清理后旧任务可能复绿；以及双开 App 会争用 `state.json`。
- **修复**：
  - 将 Hook 上报命令改为 `/usr/bin/python3 -I -c` 隔离模式、补充 `PostToolUse` 消除批准后红灯残留、`isInstalled()` 要求全部事件齐全、卸载同步清理脚本文件，并过滤 `idle_prompt` 等无效通知。
  - 在 `TailFileReader` 中改为先按字节切割换行再 UTF-8 解码，彻底避免中文截断乱码，并引入 24 MB 有界 LRU 缓存。
  - 为数据库与子 Agent 瞬时兜底缓存加上 30 秒 TTL、为 Codex AX 缓存加上 10 分钟 TTL 与 24 小时清理、为 `StateStore` 30 天清理同步推进基线防复绿，并增加单实例防双开保护。

#### 安全加固：修复开启 Claude Hook 时可能误覆盖 `~/.claude/settings.json` 与放宽权限的问题（`7971c03`）
- **问题**：此前开启 Claude 实时 Hook 时，若用户已有的 `~/.claude/settings.json` 带有 UTF-8 BOM、注释、尾逗号、语法损坏或读取失败，`try?` 会吞掉错误并从空字典覆写整份文件（导致 `permissions.deny` 拒绝规则、`env` 环境变量与已有 hooks 丢失），且原子写入可能把原本 `0600` 的敏感配置文件权限放宽为 `0644`。
- **修复**：
  - 改为严格 **Fail-Closed**：现有 `settings.json` 只要不可读、非合法 JSON 或 `hooks` 结构异常，一律中止并抛出明确提示、绝不改动原文件（同时自动兼容剥离 UTF-8 BOM）。
  - 增加修改前自动 `0600` 备份（`settings.json.backup`）、`flock` 并发锁、通过 POSIX `open` + `fchmod` + `fsync` + `rename` 严格保留原有文件权限（新建默认 `0600`）、事件日志固定 `0600` 权限，以及弹窗底部错误提示条。

#### 新增 `community` 社区实验分支与 PR 引导规范（`c890550`）
- **问题**：社区贡献者的实验性 PR 直接指向 `main`，容易对稳定主线造成侵入或冲突。
- **修复**：在 GitHub 建立 `community` 社区实验分支，新增中英文双语 `CONTRIBUTING.md` 与 `.github/pull_request_template.md` 引导后续 PR 默认提交到 `community`，同步更新中英文 README，并将现有开放 PR `#1`、`#2`、`#3` 的目标分支统一切换至 `community`（完全不影响 `main`）。

#### 修复 Gemini (Antigravity) 与子 Agent 等待审批操作时不亮红灯的问题（`e5dc3c1`）
- **问题**：当 Antigravity 在主对话或子 Agent（例如 `webview_browser` 浏览器操作、`run_command` 终端命令）中暂停等待用户审批时，待审批状态尚未写入 `transcript.jsonl`，而是保存在 `conversation_summaries.raw_summary`（`CascadeTrajectorySummary` protobuf 的第 8 号字段 `waiting_steps`），甚至只记录在子 Agent 这一行上，导致外层只显示黄灯不亮红灯。
- **修复**：在 `SQLiteReader` 新增 `SQLITE_BLOB` 读取支持，并在 `AntigravityMonitor` 解析 `raw_summary` 第 8 号字段 `waiting_steps`，同时将活跃子 Agent 的待审批状态向上汇总到所属主对话，实现秒级精准亮红灯。

#### 优化 GitHub 仓库简介、Topics 标签与中英文搜索关键词（`1e5bb32`）
- **问题**：GitHub 仓库此前未配置 Topics 标签，简介和 README 首页也缺少用户常搜的「多 Agent 对话管理 / 协作 / 通知」等中英文关键词，不利于被自然搜索发现。
- **修复**：更新了中英文双语仓库简介，添加 16 个精准 GitHub Topics 标签（`multi-agent`、`ai-agents`、`agent-monitor`、`claude-code`、`codex`、`gemini`、`antigravity`、`macos-notch` 等），并在中英文 README 开头自然融入多 Agent 对话管理、并行状态监控与通知提醒等高频检索词。

#### 补充说明「为什么只有 Claude Code 需要开启实时审批 Hook」（`01e62a8`）
- **问题**：用户容易疑惑为什么只有 Claude Code 提供「开启 Claude 实时 Hook」按钮，而 Gemini (Antigravity) 与 Codex 没有。
- **修复**：在 `README.md` 与 `README.zh-CN.md` 补充说明原因：Gemini 与本地 Codex 会把审批/提问状态直接写入本地数据库或 JSONL 日志（Codex 云端通过辅助功能读取），而 Claude Code 的 `PermissionRequest` 权限弹窗在点击前不会落盘日志；因此通过 Claude 官方 Hooks 接口做成纯本地、可逆、按需开启的开关，避免静默修改 `~/.claude/settings.json`。

#### 为刘海屏模式红绿灯新增内嵌胶囊灯槽边框（`b8acee0`）
- **问题**：全灭灯或在深色菜单栏/壁纸下，刘海屏模式无框的三个暗色圆点容易融入背景、红绿灯边界不够清晰。
- **修复**：在纯黑刘海延伸翼片内部为三颗圆灯增加一层克制的内嵌胶囊灯槽（微弱白透底 + `0.75pt` 细描边，宽度调整为 `notchOverlap + 98`），既保持与物理刘海无缝一体，又显著提升熄灯与亮灯状态的精致度与可点击辨识度。

#### 修复数据库闲置或切换桌面空间后灯光突然熄灭（`5c41e6f`）
- **问题**：
  - Antigravity / Codex 进入闲置并完成 SQLite WAL checkpoint 后，会删除伴随的 `-shm` / `-wal` 文件；此时普通只读模式（`SQLITE_OPEN_READONLY`）在 `sqlite3_prepare_v2` 会报 `14 (SQLITE_CANTOPEN)` 错误并返回空列表，导致未读绿灯突然熄灭，直到下次发起对话重新写入数据库才恢复亮灯。
  - 切换 macOS 桌面空间时暂时读不到 Codex 窗口，也会让 Codex 云端（`☁️`）灯短暂消失。
- **修复**：
  - 在 `SQLiteReader.queryOptional` 中新增兜底：当 `-wal` 不存在或为空时自动改用只读 URI `?mode=ro&immutable=1` 读取，不触发 `-shm` 报错。
  - `AntigravityMonitor` 与 `CodexMonitor` 在遇到瞬时数据库读取失败（返回 `nil`）时保留上一次有效任务快照。
  - `CodexAccessibilityMonitor` 在 `ChatGPT.app` 仍运行但切换空间一时读不到侧边栏时，保留上一次非空侧边栏快照。

#### 修复 Gemini (Antigravity)、Claude Code 与 Codex 点击直达对应对话（`850253c`）
- **问题**：
  - 点击 **Gemini (Antigravity)** 任务发送了应用未实现的 `antigravity://conversation/<id>`，只能把应用切到前台、不会切到对应对话。
  - 点击 **Claude Code** 本地 CLI 会话（裸 UUID）发送了 `claude://code/continue?session=<uuid>`，但桌面端只接受 `local_*` 或 `last`。
  - **Codex** 辅助功能点击侧边栏仅扫描首个窗口且要求标题完全一致，标题截断或多窗口时会漏点。
- **修复**：
  - 新增 `AntigravityAccessibilityJumper`，遍历 `AXStandardWindow` / 主窗口，匹配 `AXURL` 中的 `/c/<id>` 并执行 `AXPress`（支持标题前缀兜底）。
  - 按会话 ID 格式精准路由 Claude 深链：裸 UUID 走 `claude://resume?session=<uuid>`，`local_*` 走 `/needs-input` 或 `/continue`，`cse_`/`session_` 走 `claude://code/<id>`。
  - 加固 `CodexAccessibilityMonitor.focusSidebarConversation`，支持多窗口扫描、`AXRaise` / `AXScrollToVisible` 与截断标题匹配。

#### 完善 macOS 辅助功能开启与更新刷新指引（`08444f5`、`6820347`）
- **问题**：
  - 其他用户拉取更新并重编译后，仅在辅助功能列表关掉开关再打开会导致权限依然失效。
- **修复**：
  - 在中英文 README 中补充完整步骤，并明确说明：`git pull` 重新编译后会改变 ad-hoc 签名哈希，必须先点 **`-`** 删除旧条目再点 **`+`** 重新添加 `/Applications/AITrafficLight.app`。

#### 修复后台 App Nap 休眠与辅助功能 IPC 卡顿（`3e29086`）
- **问题**：
  - 切到其他软件工作时后台轮询可能被 macOS App Nap 降频，目标应用卡顿时 AX 调用可能阻塞。
- **修复**：
  - 配置 `NSAppSleepDisabled = true` 与 `ProcessInfo.beginActivity` 防休眠，改用后台 `DispatchSourceTimer` 轮询，增加 `250ms` AX 超时与 `400ms` 遍历上限，并在切换应用/桌面空间时立即刷新。

#### 优化浅色/白色屏幕背景下的弹窗对比度（`43d6aea`）
- **问题**：
  - 在纯白背景下弹窗毛玻璃会泛白、文字不清。
- **修复**：
  - 强制所有浮窗与 `VisualEffectView` 使用 `.darkAqua` 深色外观并加深烟熏玻璃底色，提高文字与标签对比度。

#### 新增 Codex 云端（`☁️`）监控与异步提问保持红灯（`c09624f`、`55976b4`）
- **问题**：
  - Codex 云端（`☁️`）会话没有本地 rollout 日志，且异步提问工具会立即返回 `{"accepted":true}` 导致红灯误消。
- **修复**：
  - 新增 `CodexAccessibilityMonitor` 读取 Codex 侧边栏云端状态；对异步提问保持红灯直到用户回复或任务完成；红灯筛选标签统一命名为「待处理」。
