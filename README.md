**English** | [简体中文](./README.zh-CN.md) | [Changelog](./CHANGELOG.md)

# 🏝️ AINotchIsland (Dynamic Island Edition for AITrafficLight)

> A cross-app AI conversation status monitor for **macOS (native SwiftUI)** and **Windows 10/11 (`windows/` Electron app)** — turn your background **Gemini (Antigravity)**, **Codex (local & Cloud)**, **Claude Code**, **Cursor**, **QwenWork (千问办公)**, **OpenCode**, **Cline / Roo Code**, and **Tencent WorkBuddy** sessions into an Apple-style **Dynamic Island** with 5 switchable full-body animated companions and per-platform monitoring toggles (default all-in).

Built on top of [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight) (MIT License), keeping 100% of its rock-solid local read-only monitoring & security hardening core while reimagining the UI as a unified frosted-glass Dynamic Island with custom multi-frame desktop companions.

---

## ✨ 5 Switchable Full-Body Animated Skins

Switch instantly from the expanded island strip or menu bar. Every companion animates across **Idle**, **Working**, **Needs Attention**, and **Completed** states — and reacts with a joyful jump when clicked:

1. **Duoduo (`多多`)** — Full-island playful seal-bicolor Ragdoll desktop pet: leaves a cozy pink yarn-ball nest in the left wing while roaming along the entire Dynamic Island rim (**galloping run with pink paw prints & fluttering butterfly, high pounce jump, seated paw-licking grooming, and UwU begging with floating hearts**, 100% click-through).
2. **GPT Silver-White Dragon Girl (`GPT 银白小龙娘`)** — Low-pixel chibi dragon girl with **8-frame full-body running & hand-waving / star-jumping animations**; leaves a spinning OpenAI knot logo in the left wing while sprinting and dancing across the island.
3. **Gemini Heterochromatic Star-Fox Girl (`Gemini 异瞳星狐娘`)** — Blue-purple-gold star-fox pixel girl with **8-frame full-body running & star-jumping dance**, leaving a glowing Gemini four-point star logo in the left wing while roaming.
4. **Claude Caramel Starburst Lady (`Claude 焦糖星芒大小姐`)** — Warm amber-caramel pixel lady with **8-frame full-body running & dancing choreography**, leaving a rotating Claude starburst logo in the left wing.
5. **DeepSeek Blue Whale Maid (`DeepSeek 蓝色鲸鱼娘`)** — Cyan-blue whale-maid pixel girl with **8-frame full-body running & joyful idol dance** (`♪ ♫ ✦` notes & glowing stage ring), leaving a DeepSeek whale logo in the left wing.

---

## 🚀 Key Features

- **Unified Apple Dynamic Island (3 Adaptive Dock Modes)**:
  - **Notch Fusion**: Wraps symmetrically around both sides of the MacBook physical notch with concave Apple corner fillets and expands smoothly downward while clearing the camera housing.
  - **Top Island**: Centers cleanly at the top bezel of non-notch / external displays.
  - **Free Floating Pill**: Draggable frosted-glass Dynamic Island capsule anywhere on screen.
- **Hover-to-Expand & Click-to-Pin**: Smooth spring morphing with smart hover dwell delay (`0.26s`), toggleable anytime.
- **Zero Premature Green Flashes & Approval Detection**:
  - Decodes Antigravity `raw_summary` protobuf field 8 (`waiting_steps`) + active subagent bubbling, while filtering `run_workflow` worker subagents (`agent_name != ''`).
  - Adaptive backward tail scanning (`64 KB → 16 MB`) with byte-level UTF-8 boundary slicing & 24 MB LRU cache in `TailFileReader`.
  - Fail-closed `ClaudeHookManager` (`python3 -I`, `PostToolUse`, UTF-8 BOM support, `0600` backup & POSIX permission preservation, advisory file locking).
- **One-Click Conversation Jump**: Native deep links (`codex://threads/...`, `claude://resume?session=...` / `claude://code/...`, `workbuddy://chat/...`) plus Accessibility sidebar jumping for **Antigravity (Gemini)** and **Codex Cloud (`☁️`)**.
- **100% Local & Read-Only**: Zero outbound network requests, zero telemetry, read-only SQLite access (`SQLITE_OPEN_READONLY`, `PRAGMA query_only = ON`), single-instance launch protection.

---

## 🧩 Supported Desktop Apps & Detection

| AI App | Local Read-Only Sources | State Signals | Jump Target |
| :--- | :--- | :--- | :--- |
| **Gemini (Antigravity)** | `~/.gemini/antigravity/conversation_summaries.db`<br>`~/.gemini/antigravity/brain/*/transcript.jsonl` | Running / pending tool calls → 🟡<br>`ask_question` / `waiting_steps` / `WAITING` / `APPROVAL` → 🔴<br>Settled idle after turn → 🟢 | Direct Accessibility sidebar click (`AXURL` `/c/<id>`) |
| **Codex Desktop** | `~/.codex/state_*.sqlite`<br>`~/.codex/sessions/**/rollout-*.jsonl`<br>Optional macOS Accessibility (`AXUIElement`) | `task_started` / tool calls / `commentary` → 🟡<br>`request_user_input*` / approval / Cloud sidebar `需要用户输入` → 🔴<br>Settled `task_complete` / Cloud completion → 🟢 | `codex://threads/<id>`<br>Direct sidebar AX click for Cloud (`☁️`) / fallback |
| **Claude Code Desktop** | `~/.claude/projects/*/*.jsonl`<br>Optional real-time hook stream | `UserPromptSubmit` / `PostToolUse` / `tool_use` → 🟡<br>`PermissionRequest` / `AskUserQuestion` / `ExitPlanMode` → 🔴<br>`Stop` / `end_turn` → 🟢 | `claude://resume?session=<uuid>`<br>`claude://code/continue?session=<local_id>`<br>`claude://code/needs-input?session=<local_id>` |
| **Tencent WorkBuddy** | `~/.workbuddy/workbuddy.db` | Waiting for input after session activity → 🔴<br>Planning / working → 🟡<br>Completed → 🟢 | `workbuddy://chat/<id>` |
| **Cursor** | `Cursor/User/globalStorage/state.vscdb` (`composerHeaders` + `cursorDiskKV`) | `hasBlockingPendingActions` / `hasPendingPlan` → 🔴<br>`generatingBubbleIds` / active generation → 🟡<br>`hasUnreadMessages` / completed → 🟢 | Focus Cursor window |
| **QwenWork (千问办公)** | `QwenWorkCN/data/agents.db` (`chats` / `sub_chats` / `messages` / `task_run_logs`) | Pending `AskUserQuestion` / approval tool parts → 🔴<br>Active `stream_id` / running task log → 🟡<br>Finished assistant turn → 🟢 | Focus QwenWorkCN window |
| **OpenCode** | `~/.local/share/opencode/opencode.db` (with legacy JSON storage fallback) | Pending `question` / permission tool parts → 🔴<br>Streaming / pending tool calls → 🟡<br>Completed assistant message → 🟢 | Focus OpenCode / Terminal |
| **Cline / Roo Code** | VS Code / Cursor `globalStorage/{saoudrizwan.claude-dev,rooveterinaryinc.roo-cline}/tasks/*/ui_messages.json` | `ask` (`tool` / `command` / `followup` / `plan_mode_respond`) → 🔴<br>`partial` / active `say` → 🟡<br>`completion_result` → 🟢 | Focus host VS Code / Cursor |

---

## 🛠️ Quick Start

### macOS (Native SwiftUI)

```bash
git clone https://github.com/Wuyf5275/AITrafficLight.git
cd AITrafficLight
./scripts/build_app.sh

cp -R build/AINotchIsland.app /Applications/AINotchIsland.app
open /Applications/AINotchIsland.app
```

### Windows 10/11 ([Windows Guide](./windows/README.md))
- **Prebuilt Portable ZIP (No Node.js required)**: Download `AINotchIsland-Windows-*-x64-Portable.zip` from [GitHub Releases](https://github.com/jianweiyang666-star/AINotchIsland/releases) and run `AINotchIsland.exe`.
- **Run from source** (Node.js 22+):

```powershell
cd windows
npm install
npm start
```

---

## 🤝 Contributing & Experimental Branch (`community`)

- **`main`**: Clean, stable release branch maintained by the repository owner.
- **`community`**: Open experimental branch for community features, themes/skins, and additional AI app integrations. Please target **`community`** when opening a Pull Request — see [CONTRIBUTING.md](./CONTRIBUTING.md#english) for details.

---

## 📄 License & Attribution

[MIT License](./LICENSE). Core monitoring engine based on [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight).
