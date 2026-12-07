[English](./README.md) | **简体中文** | [更新日志](./CHANGELOG.md)

# 🏝️ AI 灵动岛（AINotchIsland）

> 支持 **macOS（原生 SwiftUI）** 与 **Windows 10/11（`windows/` Electron 版）** 的跨应用 AI 对话状态监控器 —— 将后台运行的 **Gemini (Antigravity)**、**Codex（本地与云端）**、**Claude Code**、**Cursor**、**千问办公（QwenWork）**、**OpenCode**、**Cline / Roo Code** 和 **腾讯 WorkBuddy** 会话，化身为苹果风格的 **毛玻璃灵动岛 + 5 款全身动效萌宠皮肤**（支持自由勾选要监控的平台，默认全量开启）。

基于 [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight)（MIT 协议）二次开发，完整同步上游本地只读监控、安全加固与多端直达能力，全面重做为一体化苹果灵动岛交互与 5 款可一键切换的动态角色皮肤。

---

## ✨ 5 款可一键切换全身动效皮肤

在展开的灵动岛顶部或菜单栏中随时一键切换，每种皮肤都针对 **空闲打盹 / 进行中 / 待处理提醒 / 已完成庆祝** 拥有独立动作，点击小宠物还会触发比耶星跳互动彩蛋：

| 皮肤 | 风格特色 |
| :--- | :--- |
| **多多** | 定制海双布偶猫桌面萌宠，左侧留毛线球小窝，多多沿整个灵动岛底边自由来回漫步，自动切换 **撒欢奔跑（粉嫩脚印+追蝴蝶）、腾空跳跃、坐下舔爪舔毛、歪头揣爪卖萌（飘爱心）** 四大招宠动作 |
| **GPT 银白小龙娘** | 黑白低像素小龙娘 **8 帧全身动效**（4 帧交替奔跑 + 4 帧手舞足蹈/比耶星跳），进行中左框化为旋转 **OpenAI 六瓣星结 Logo**，本体绕岛冲刺并伴随舞台光圈与音符热舞 |
| **Gemini 异瞳星狐娘** | 蓝紫粉金异瞳低像素星狐娘 **8 帧全身动效**，进行中左框化为发光 **Gemini 四芒星 Logo**，本体带星光拖尾奔跑与星跳欢呼 |
| **Claude 焦糖星芒大小姐** | 焦糖系低像素大小姐 **8 帧全身动效**，进行中左框化为旋转 **Claude 暖橘八角星芒 Logo**，本体带暖金光流冲刺与招手热舞 |
| **DeepSeek 蓝色鲸鱼娘** | 低像素蓝色鲸鱼女仆 **8 帧全身动效**，进行中左框化为 **DeepSeek 蓝色小鲸鱼 Logo**，本体绕岛冲刺并在霓虹舞台中伴随 ♪ ♫ 音符手舞足蹈 |

---

## 🚀 核心特性

- **一体化苹果灵动岛形态（三模式自适应）**
  - **刘海屏融合模式**：在 MacBook 刘海屏上自动贴合包裹物理刘海左右双耳，丝滑向下展开且自动避让摄像头区域。
  - **屏幕顶部灵动岛**：外接显示器或无刘海屏自动贴合屏幕正顶居中，复刻 iPhone 灵动岛体验。
  - **自由拖动悬浮岛**：可拖到屏幕任意位置的毛玻璃胶囊，记住坐标，支持一键复位。
- **鼠标滑入自动展开 + 点击常驻**：支持智能悬停防误触（`0.26s` 缓开），也可随时在底部或菜单栏开关。
- **菜单栏「试看动画效果」**：空闲时也能一键预览空闲、干活、待处理、已完成 4 种动态表现。
- **核心监控与安全加固**：
  - 解析 Antigravity `raw_summary` 第 8 号字段 `waiting_steps` 并汇总子 Agent 审批红灯，同时精准过滤 `run_workflow` 子任务（避免重复幽灵任务）。
  - 自适应向后扫描 Codex 大日志（`64 KB → 16 MB`），字节级 UTF-8 截断防中文乱码 + 24 MB 有界 LRU 缓存。
  - 严格 fail-closed 的 Claude 实时 Hook（`python3 -I` 隔离模式、`PostToolUse`、UTF-8 BOM 兼容、`0600` 自动备份与权限保持、文件锁保护、界面错误提示）。
  - 单实例防双开保护，100% 本地只读（`SQLITE_OPEN_READONLY` + `PRAGMA query_only = ON`），零联网、零遥测。

---

## 🧩 支持的桌面应用与检测机制

| AI 应用 | 本地只读数据源 | 状态识别信号 | 直达方式 |
| :--- | :--- | :--- | :--- |
| **Gemini (Antigravity)** | `~/.gemini/antigravity/conversation_summaries.db`<br>`~/.gemini/antigravity/brain/*/transcript.jsonl` | 运行中 / 未完成工具调用 → 🟡<br>`ask_question` / `waiting_steps` / `WAITING` / `APPROVAL` → 🔴<br>已结束且过缓冲期 → 🟢 | 辅助功能侧边栏精确点击（匹配 `AXURL` `/c/<id>`） |
| **Codex Desktop** | `~/.codex/state_*.sqlite`<br>`~/.codex/sessions/**/rollout-*.jsonl`<br>可选 macOS 辅助功能（`AXUIElement`） | `task_started` / 工具执行 / `commentary` → 🟡<br>`request_user_input*` / 审批 / 云端侧边栏「需要用户输入」→ 🔴<br>`task_complete` / 云端收尾 → 🟢 | `codex://threads/<id>`<br>云端（`☁️`）对话及兜底采用 AX 侧边栏直达 |
| **Claude Code Desktop** | `~/.claude/projects/*/*.jsonl`<br>可选实时 Hook 事件流 | `UserPromptSubmit` / `PostToolUse` / `tool_use` → 🟡<br>`PermissionRequest` / `AskUserQuestion` / `ExitPlanMode` → 🔴<br>`Stop` / `end_turn` → 🟢 | `claude://resume?session=<uuid>`<br>`claude://code/continue?session=<local_id>`<br>`claude://code/needs-input?session=<local_id>` |
| **腾讯 WorkBuddy** | `~/.workbuddy/workbuddy.db` | 会话开始活动后等待输入 → 🔴<br>规划中 / 执行中 → 🟡<br>已完成 → 🟢 | `workbuddy://chat/<id>` |
| **Cursor** | `Cursor/User/globalStorage/state.vscdb`（`composerHeaders` + `cursorDiskKV`） | `hasBlockingPendingActions` / `hasPendingPlan` → 🔴<br>`generatingBubbleIds` / 生成中 → 🟡<br>`hasUnreadMessages` / 已完成 → 🟢 | 切到 Cursor 窗口 |
| **千问办公（QwenWork）** | `QwenWorkCN/data/agents.db`（`chats` / `sub_chats` / `messages` / `task_run_logs`） | 未完成 `AskUserQuestion` / 审批工具调用 → 🔴<br>活跃 `stream_id` / 运行中任务日志 → 🟡<br>回复完成 → 🟢 | 切到千问办公窗口 |
| **OpenCode** | `~/.local/share/opencode/opencode.db`（兼容旧版 JSON 目录） | 待审批 / `question` 提问工具 → 🔴<br>流式回复 / 工具执行中 → 🟡<br>已完成回复 → 🟢 | 切到 OpenCode / 终端 |
| **Cline / Roo Code** | VS Code / Cursor `globalStorage/{saoudrizwan.claude-dev,rooveterinaryinc.roo-cline}/tasks/*/ui_messages.json` | `ask`（`tool` / `command` / `followup` / `plan_mode_respond`）→ 🔴<br>`partial` 流式 / 进行中 `say` → 🟡<br>`completion_result` → 🟢 | 切到宿主 VS Code / Cursor |

---

## 🛠️ 快速构建与安装

### macOS 原生版
- 环境要求：macOS 14.0+、Swift 5.9+（Xcode 或 Xcode Command Line Tools）

```bash
git clone https://github.com/Wuyf5275/AITrafficLight.git
cd AITrafficLight
./scripts/build_app.sh

cp -R build/AINotchIsland.app /Applications/AINotchIsland.app
open /Applications/AINotchIsland.app
```

### Windows 10/11 版（[查看详细说明](./windows/README.md)）
- **免装环境直接用**：前往 [GitHub Releases](https://github.com/jianweiyang666-star/AINotchIsland/releases) 下载 `AINotchIsland-Windows-*-x64-Portable.zip`，解压后双击 `AINotchIsland.exe`；
- **从源码运行**（需要 Node.js 22+）：

```powershell
cd windows
npm install
npm start
```

---

## 🤝 参与贡献与社区实验分支（`community`）

- **`main`**：纯净稳定主分支，确保所有用户拉取即稳定可用。
- **`community`**：社区实验分支，专门接收大家提交的新特性、个性化皮肤与更多 AI 客户端集成；欢迎直接向 **`community`** 分支发起 Pull Request，详见 [CONTRIBUTING.md](./CONTRIBUTING.md#简体中文)。

---

## 📄 开源协议与致谢

本项目采用 [MIT License](./LICENSE)，底层监控核心基于 [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight)。
