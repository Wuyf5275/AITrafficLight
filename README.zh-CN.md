[English](./README.md) | **简体中文** | [更新日志](./CHANGELOG.md#简体中文)

# 🚦 AI 红绿灯（AITrafficLight）

> macOS 原生 **多 Agent 对话管理、并行状态监控与消息通知工具**。在 MacBook 刘海屏或菜单栏旁，用红绿灯追踪 **Gemini (Antigravity)**、**Codex（本地与云端）**、**Claude Code** 和 **腾讯 WorkBuddy** 的后台会话。

---

## ✨ 为什么做这个工具？

在 **多 Agent 对话协作** 与 **多任务并行开发** 的日常场景下，同时开着好几个长耗时 AI 对话窗口时很容易失控：

- 切去忙别的事情后，不知道后台哪个 Agent 跑完了、哪个还在跑、哪个卡在权限审批或等你回答问题；
- 在多个桌面端之间反复切换查找进度，非常打断 **多 Agent 对话管理** 的心流；
- 有时候看了一眼又被打断，没有明确的 **多 Agent 对话通知** 与未读状态留存，结果忘了检查产出。

**AI 红绿灯** 用最直觉的三盏灯把 **多 Agent 并行监控与通知提醒** 融进屏幕顶部：

- 🔴 **红灯（待处理）**：AI 正在等你授权执行命令、确认计划、多选或回答问题（闪烁提醒，圆灯内显示数量）。
- 🟡 **黄灯（进行中）**：后台正在思考或执行工具调用（呼吸灯动效，圆灯内显示数量）。
- 🟢 **绿灯（已完成 · 未读）**：任务已经完整结束、等待你查看（闪烁提醒，圆灯内显示数量）。

---

## 🚀 核心特性

- **MacBook 刘海屏无缝固定 + 自由悬浮双模式**
  - **刘海屏模式（默认）**：以纯黑圆角翼片贴合在 MacBook 刘海右侧，与刘海等高（`32pt`），**零额外占用屏幕空间**。
  - **自由悬浮模式**：毛玻璃胶囊，支持任意拖拽并记住屏幕坐标，可一键重置到左上角。
- **数字直接嵌在圆灯内部**
  - 红灯配白字、黄/绿灯配高对比深色数字，紧凑不截断，一眼看清待处理数量。
- **严格手动「已读」消灯**
  - 点击任务卡片会直达对应应用，但**不会自动消除绿灯**，避免误触后忘记看结果；只有点击 **「已读」** 或 **「全部已读」** 才会消灯，并持久化状态。
  - 首次启动以当前时间为基线，不会把历史老对话全部刷成绿灯。
- **防中间阶段误报绿灯**
  - 自适应向后扫描 Codex 大体积 rollout 日志（`64 KB → 16 MB`），识别多轮工具调用、阶段性回复与 `3 秒` 收尾缓冲窗口，避免执行中途漏掉黄灯或刚发一句过程消息就闪绿灯。
- **点击直达精确对话**
  - 通过原生深链（`codex://threads/...`、`claude://resume?session=...` / `claude://code/...`、`workbuddy://chat/...`）以及基于辅助功能的侧边栏精准点击（**Gemini / Antigravity** 与 **Codex 云端 `☁️`**），直接切换到目标对话框。
- **极轻量纯原生**
  - 纯 SwiftUI + AppKit + 系统 `SQLite3`，零第三方依赖，内存占用约 75–85 MB，支持菜单栏常驻与开机自启。

---

## 🧩 支持的桌面端与监控原理

| AI 应用 | 本地只读数据源 | 状态识别信号 | 直达方式 |
| :--- | :--- | :--- | :--- |
| **Gemini (Antigravity)** | `~/.gemini/antigravity/conversation_summaries.db`<br>`~/.gemini/antigravity/brain/*/transcript.jsonl` | 运行中 / 未完成工具调用 → 🟡<br>`ask_question` / `WAITING` / `APPROVAL` → 🔴<br>已结束且过缓冲期 → 🟢 | 辅助功能侧边栏精确点击（匹配 `AXURL` `/c/<id>`） |
| **Codex Desktop** | `~/.codex/state_*.sqlite`<br>`~/.codex/sessions/**/rollout-*.jsonl`<br>可选 macOS 辅助功能（`AXUIElement`） | `task_started` / 工具执行 / `commentary` → 🟡<br>`request_user_input*` / 审批 / 云端侧边栏「需要用户输入」→ 🔴<br>`task_complete` / 云端收尾 → 🟢 | `codex://threads/<id>`<br>云端（`☁️`）对话及兜底采用 AX 侧边栏直达 |
| **Claude Code Desktop** | `~/.claude/projects/*/*.jsonl`<br>可选实时 Hook 事件流 | `UserPromptSubmit` / `tool_use` → 🟡<br>`PermissionRequest` / `AskUserQuestion` / `ExitPlanMode` → 🔴<br>`Stop` / `end_turn` → 🟢 | `claude://resume?session=<uuid>`<br>`claude://code/continue?session=<local_id>`<br>`claude://code/needs-input?session=<local_id>` |
| **腾讯 WorkBuddy** | `~/.workbuddy/workbuddy.db` | 会话开始活动后等待输入 → 🔴<br>规划中 / 执行中 → 🟡<br>已完成 → 🟢 | `workbuddy://chat/<id>` |

> 💡 **Claude Code 实时审批 Hook（可选 —— 为什么只有 Claude 需要它？）**：
> - **Gemini (Antigravity)** 与本地 **Codex** 的审批、提问状态都会直接写入本地 SQLite 或 JSONL 日志（**Codex 云端 `☁️`** 则通过辅助功能读取侧边栏），因此无需 Hook 即可亮红灯。
> - **WorkBuddy** 会将会话状态写入本地 SQLite 数据库。
> - **Claude Code** 的普通对话、多选提问（`AskUserQuestion`）和确认计划（`ExitPlanMode`）会写入 `.jsonl` 日志，但**弹出权限审批框（`PermissionRequest`）在你点击允许/拒绝之前不会写入日志**，仅读文件无法区分「还在执行」和「正卡在权限弹窗等你点」。
> - 好在 Claude Code 官方提供了标准本地 **Hooks 机制**（`PermissionRequest`、`Notification`、`Stop`）。点击弹窗左下角或菜单栏的 **「开启 Claude 实时审批 Hook」**，程序会安全无损地向 `~/.claude/settings.json` 追加纯本地、不拦截操作的通知钩子（保留原有配置，可随时一键取消），绝不静默篡改用户配置。
>
> ☁️ **辅助功能权限说明（支持 Codex 云端 `☁️` 检测与 Antigravity 精确跳转）**：Codex 本地会话无需权限即可自动监控；点击弹窗右下角或菜单栏的 **「开启云端检测」** 并授予 macOS 辅助功能权限后，即可同时解锁 **Codex 云端（`☁️`）** 状态检测与直达，以及 **Gemini (Antigravity)** 点击卡片精确切换到对应侧边栏对话（而不只是把应用切到前台）。

---

## 🆕 最近更新与修复记录

- **多模型评审专项加固（防脚本劫持、UTF-8 截断乱码、有界内存与缓存 TTL）**：将 Claude Hook 改为 `python3 -I` 隔离运行、修复 `idle_prompt` 误报红灯与普通通知覆盖绿灯、补全 `PostToolUse` 与卸载删脚本、修复大日志跨中文字符切割乱码并改用 24 MB 有界 LRU 缓存、补充缓存 TTL 与单实例防双开保护。
- **安全加固 Claude 实时 Hook 写入逻辑**：`~/.claude/settings.json` 读取失败、非合法 JSON 或 `hooks` 结构异常时立即安全中止且绝不覆盖原文件（保留 `permissions.deny` 与 `env`）；自动兼容 UTF-8 BOM、写入前保留 `0600` 备份，并严格保持原文件 `0600` 权限与界面错误提示。
- **修复 Gemini (Antigravity) 与子 Agent 审批操作不亮红灯**：解析 `raw_summary` protobuf 的 `waiting_steps`（第 8 号字段），支持将浏览器/命令审批及子 Agent 的待审批状态实时汇总到主对话并立即亮红灯。
- **新增刘海屏内嵌胶囊灯槽边框**：在纯黑刘海翼片内部为三颗圆灯加上克制的 `0.75pt` 细描边胶囊槽，全灭灯或深色壁纸下依然精致清晰。
- **修复 AI 闲置或切桌面空间后灯光突然熄灭**：SQLite WAL 完成 checkpoint 删掉 `-shm`/`-wal` 时自动改用只读 `?mode=ro&immutable=1` 读取（解决 `SQLITE_CANTOPEN (14)` 报错导致误消灯），并在瞬时锁冲突或切到其他桌面空间时保留上一次有效状态。
- **修复点击卡片没有跳转到对应对话框**：新增 Antigravity 辅助功能侧边栏匹配（按 `AXURL` `/c/<id>` 直接点进目标对话）、修复 Claude Code 裸 UUID 会话路由（改走 `claude://resume?session=<uuid>`），并加固 Codex 多窗口与截断标题侧边栏跳转。
- **修复切到其他应用时后台检测变慢/暂停（App Nap）**：关闭 macOS App Nap 并开启防休眠活动令牌，为辅助功能接口增加 `250ms` 超时保护，并在切换应用/桌面空间时立即触发刷新。
- **修复白色/浅色屏幕下弹窗泛白模糊**：强制浮窗与毛玻璃采用 `.darkAqua` 深色烟熏外观，提升文字、徽标与筛选按钮对比度。
- **支持 Codex 云端（`☁️`）会话与异步提问保持红灯**：通过辅助功能识别 Codex 侧边栏云端任务（红/黄/绿灯），修复异步提问工具立即返回确认导致红灯秒消的问题，并将红灯标签重命名为 **待处理**。
- **补充辅助功能更新说明**：明确写明拉取更新重新编译后，仅开关切换无效，必须先 **`-`** 删除旧条目再 **`+`** 重新添加。

> 完整英文/中文更新详情见：[CHANGELOG.md](./CHANGELOG.md#简体中文)

---

## 🏗️ 架构概览

```mermaid
flowchart LR
    A["AntigravityMonitor<br/>(SQLite + Transcript)"] --> S["StateStore<br/>(基线 / 已读持久化)"]
    B["CodexMonitor<br/>(SQLite + 自适应Tail)"] --> S
    C["ClaudeMonitor<br/>(JSONL + 可选Hook)"] --> S
    W["WorkBuddyMonitor<br/>(SQLite)"] --> S
    S --> M["MonitorCoordinator<br/>(1.5s 后台轮询)"]
    M --> UI["TrafficLightCapsuleView<br/>(刘海屏 / 悬浮窗)"]
    M --> D["TaskDrawerView<br/>(分组列表 + 手动已读)"]
    D -->|点击任务| J["AppJumper<br/>(Deep Link 直达)"]
```

---

## 🛠️ 快速开始

### 环境要求
- macOS 14.0+
- Swift 5.9+（Xcode 或 Xcode Command Line Tools）

### 1. 构建并打包 `.app`
```bash
git clone https://github.com/Wuyf5275/AITrafficLight.git
cd AITrafficLight
./scripts/build_app.sh
```
构建完成后会生成 `build/AITrafficLight.app`（已自动 ad-hoc 签名）。

### 2. 安装到 `/Applications` 并启动
```bash
cp -R build/AITrafficLight.app /Applications/AITrafficLight.app
open /Applications/AITrafficLight.app
```
之后可以在顶部菜单栏图标中一键开启 **「开机自动启动」** 与切换 **「固定在刘海屏 / 自由拖动悬浮」**。

### 3. 开启 macOS 辅助功能权限（支持 Codex 云端 `☁️` 与 Antigravity 精确直达）
如果需要监控 **Codex 云端（`☁️`）** 对话状态，并在 **Codex 云端** 和 **Gemini (Antigravity)** 中点击直接切换到对应对话框：
1. 打开 **系统设置 → 隐私与安全性 → 辅助功能**（也可以直接在弹窗右下角点击橙色按钮 **「● 开启云端检测」** 自动跳到该设置页）。
2. 打开列表中 **`AITrafficLight`** 的开关（若列表里还没有，点击左下角 **`+`** 号从 `/Applications` 中添加 `AITrafficLight.app`）。
3. **拉取更新重新编译覆盖后必须“先删后加”**：由于应用采用本地 ad-hoc 签名，每次 `git pull` 更新并重编译后二进制签名哈希都会变化，macOS 隐私授权仍绑定旧版本签名。此时**仅把开关关掉再打开是无效的**——请务必在辅助功能列表里选中旧的 `AITrafficLight`，点击左下角 **`-`** 彻底删除，再点击 **`+`** 重新添加 `/Applications/AITrafficLight.app` 并开启开关。

### 4. 命令行调试与单元测试
```bash
# 查看当前本机采集与合并后的任务状态（不启动 GUI）
.build/release/AITrafficLight --dump-once

# 运行单元测试（若使用 Xcode 直接执行 swift test；若仅装 CommandLineTools 需附带框架路径）
swift test
```

---

## 🔒 隐私与安全

- **100% 本地运行**：无任何后台服务端，不发起任何网络请求，不收集或上传任何对话数据。
- **严格只读访问**：对 Antigravity 与 Codex 的 SQLite 数据库均采用 `SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX` 与 `PRAGMA query_only = ON` 打开，绝不修改原应用数据库。
- **自动过滤子会话**：自动忽略 subagent / 子对话，仅追踪你的主对话窗口。

---

## 📁 目录结构

```text
AITrafficLight/
├── Package.swift
├── LICENSE
├── README.md
├── README.zh-CN.md
├── scripts/
│   └── build_app.sh
├── Sources/
│   ├── AITrafficLightCore/       # 核心模型、SQLite/Tail 读取器、三大监控器、StateStore、AppJumper
│   └── AITrafficLightApp/        # SwiftUI + AppKit 悬浮窗、刘海屏适配、任务抽屉、菜单栏
└── Tests/
    └── AITrafficLightTests/      # Swift Testing 单元测试
```

---

## 🤝 参与贡献与社区实验分支（`community`）

- **`main`**：纯净稳定主分支，确保所有用户拉取即稳定可用。
- **`community`**：社区实验分支，专门接收大家提交的新特性、个性化皮肤与更多 AI 客户端集成；欢迎直接向 **`community`** 分支发起 Pull Request，详见 [CONTRIBUTING.md](./CONTRIBUTING.md#简体中文)。

---

## 📄 License

[MIT License](./LICENSE)
