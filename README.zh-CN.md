[English](./README.md) | **简体中文**

# 🚦 AI 红绿灯（AITrafficLight）

> macOS 原生跨应用 AI 对话状态监控器 —— 把 **Gemini (Antigravity)**、**Codex** 和 **Claude Code** 的后台会话变成屏幕刘海旁的一组「红绿灯」。

---

## ✨ 为什么做这个工具？

同时在多个 AI 工具里开好几个长耗时对话窗口时，最常见的问题是：

- 切去忙别的事情后，完全不知道后台哪个任务跑完了、哪个还在跑、哪个卡在权限审批或等你回答问题；
- 来回切窗口翻找对话非常打断心流；
- 有时候看了一眼又忙别的，结果还没处理就忘了。

**AI 红绿灯** 用最直觉的三盏灯解决多任务并行焦虑：

- 🔴 **红灯（待处理）**：AI 正在等你授权执行命令、确认计划、多选或回答问题（闪烁提醒，圆灯内显示数量）。
- 🟡 **黄灯（进行中）**：后台正在思考或执行工具调用（呼吸灯动效，圆灯内显示数量）。
- 🟢 **绿灯（未读）**表示已完成的任务，也会提醒你查看达到设定等待时间的请求。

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
- **红灯等待时间**
  - 点击菜单栏中的 **「红灯等待时间」** 并输入分钟数。待处理请求达到设定时间后亮绿灯，标注「等待超时」，仍可跳回原应用处理。输入 **0** 可关闭，默认关闭。
- **防中间阶段误报绿灯**
  - 自适应向后扫描 Codex 大体积 rollout 日志（`64 KB → 16 MB`），识别多轮工具调用、阶段性回复与 `3 秒` 收尾缓冲窗口，避免执行中途漏掉黄灯或刚发一句过程消息就闪绿灯。
- **点击直达对话**
  - 通过原生 URL Scheme 唤起对应桌面端（`codex://threads/...`、`claude://code/...`、`antigravity://conversation/...`）。
- **极轻量纯原生**
  - 纯 SwiftUI + AppKit + 系统 `SQLite3`，零第三方依赖，内存占用约 75–85 MB，支持菜单栏常驻与开机自启。

---

## 🧩 支持的桌面端与监控原理

| AI 应用 | 本地只读数据源 | 状态识别信号 | 直达方式 |
| :--- | :--- | :--- | :--- |
| **Gemini (Antigravity)** | `~/.gemini/antigravity/conversation_summaries.db`<br>`~/.gemini/antigravity/brain/*/transcript.jsonl` | 运行中 / 未完成工具调用 → 🟡<br>`ask_question` / `WAITING` / `APPROVAL` → 🔴<br>已结束且过缓冲期 → 🟢 | `antigravity://conversation/<id>` + 置顶应用 |
| **Codex Desktop** | `~/.codex/state_*.sqlite`<br>`~/.codex/sessions/**/rollout-*.jsonl`<br>可选 macOS 辅助功能（`AXUIElement`） | `task_started` / 工具执行 / `commentary` → 🟡<br>`request_user_input*` / 审批 / 云端侧边栏「需要用户输入」→ 🔴<br>`task_complete` / 云端收尾 → 🟢 | `codex://threads/<id>`<br>云端（`☁️`）对话直接 AX 点击直达 |
| **Claude Code Desktop** | `~/.claude/projects/*/*.jsonl`<br>可选实时 Hook 事件流 | `UserPromptSubmit` / `tool_use` → 🟡<br>`PermissionRequest` / `AskUserQuestion` / `ExitPlanMode` → 🔴<br>`Stop` / `end_turn` → 🟢 | `claude://code/continue?session=<id>`<br>`claude://code/needs-input?session=<id>` |

> 💡 **Claude Code 实时审批 Hook（可选）**：在弹窗左下角或菜单栏点击 **「开启 Claude 实时审批 Hook」**，程序会安全无损地向 `~/.claude/settings.json` 追加通知 Hook（保留原有配置），从而在 Claude 请求权限审批时秒级亮红灯。
>
> ☁️ **Codex 云端（`☁️`）对话检测（可选）**：Codex 本地会话无需任何系统权限即可自动监控；对于全程在远端执行、不落盘本地日志的 **Codex 云端（`☁️`）** 会话，点击弹窗右下角或菜单栏中的 **「开启云端检测」** 并授予 macOS 辅助功能权限后，即可实时识别侧边栏里的「需要用户输入 / 等待审批 / 运行中 / 已完成」状态，并支持点击直接跳转至对应的云端对话。

---

## 🏗️ 架构概览

```mermaid
flowchart LR
    A["AntigravityMonitor<br/>(SQLite + Transcript)"] --> S["StateStore<br/>(基线 / 已读持久化)"]
    B["CodexMonitor<br/>(SQLite + 自适应Tail)"] --> S
    C["ClaudeMonitor<br/>(JSONL + 可选Hook)"] --> S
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

### 3. 开启 macOS 辅助功能权限（支持 Codex 云端 `☁️` 会话与侧边栏直达）
如果需要监控 **Codex 云端（`☁️`）** 对话的待处理/运行/完成状态并支持点击直达云端对话：
1. 打开 **系统设置 → 隐私与安全性 → 辅助功能**（也可以直接在弹窗右下角点击橙色按钮 **「● 开启云端检测」** 自动跳到该设置页）。
2. 打开列表中 **`AITrafficLight`** 的开关（若列表里还没有，点击左下角 **`+`** 号从 `/Applications` 中添加 `AITrafficLight.app`）。
3. **自行重新编译覆盖后的小提示**：本地 ad-hoc 签名在每次重编译后会变化，若更新后权限失效，选中旧条目点 **`-`** 删除，再点 **`+`** 重新添加一次 `/Applications/AITrafficLight.app` 即可恢复。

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

## 📄 License

[MIT License](./LICENSE)
