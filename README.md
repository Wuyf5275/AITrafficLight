**English** | [简体中文](./README.zh-CN.md) | [Changelog](./CHANGELOG.md)

# 🏝️ AINotchIsland

> A cross-app AI conversation status monitor for **macOS (native SwiftUI)** and **Windows 10/11 (`windows/` Electron app)** — turn your background **Gemini (Antigravity)**, **Codex**, and **Claude Code** sessions into an Apple-style **Dynamic Island** with 5 switchable animated companions.

Forked and redesigned from [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight) (MIT License), keeping 100% of its rock-solid local read-only monitoring core while completely reimagining the UI as a unified Dynamic Island with custom SwiftUI vector & pixel companions.

---

## ✨ 5 Switchable Animated Skins

Switch instantly from the expanded island strip or menu bar. Every companion animates across **Idle**, **Working**, **Needs Attention**, and **Completed** states — and reacts playfully when clicked:

1. **Duoduo (`多多`)** — Full-island playful seal-bicolor Ragdoll desktop pet: leaves a cozy pink yarn-ball nest in the left wing while roaming along the entire Dynamic Island rim, seamlessly switching across **2-frame galloping run (with pink paw prints & fluttering butterfly), high pounce jump, seated paw-licking grooming, and head-tilted UwU begging with floating hearts** (100% click-through).
2. **Retro Pixel Shiba (`复古像素柴犬`)** — Razor-sharp pixel-art Shiba Inu with cream eyebrow dots, red bandana, trotting animation, and wagging tail.
3. **Laoxiang Heart Chick (`老乡爱心小鸡`)** — Chibi figurine golden-haired chick girl with plush red heart headband, feathered yellow-red dress, 3 orange tail feathers, and plush red heart across 4 animated poses with red-gold heart sparkle trails, dual radar alerts, and rotating aurora halo.
4. **Claude Cyber Girl (`Claude 暖光少女`)** — Silver-cream wavy hair, glowing terracotta headphones & floating starburst halo with 4 animated poses and warm amber cyber-neon FX.
5. **DeepSeek Cyber Girl (`DeepSeek 大肥鱼`)** — Luminous-headphone cyber chibi girl across three outfit states (pleated skirt / black stockings / white stockings); during active work she hops out of the left wing to sprint across the Dynamic Island and perform a **cyber-idol dance break with pulsing neon stage rings and floating ♪ ♫ music notes**, then hops back into the box with an elastic ripple splash (instantly returning on attention alerts).

---

## 🚀 Key Features

- **Unified Dynamic Island (3 Adaptive Dock Modes)**:
  - **Notch Fusion**: Wraps symmetrically around both sides of the MacBook physical notch with concave Apple corner fillets and expands smoothly downward while clearing the camera housing.
  - **Top Island**: Centers cleanly at the top bezel of non-notch / external displays.
  - **Free Floating Pill**: Draggable obsidian Dynamic Island capsule anywhere on screen.
- **Hover-to-Expand & Click-to-Pin**: Smooth spring morphing with smart hover dwell delay (`0.26s`), toggleable anytime.
- **100% Local & Read-Only**: Zero outbound network requests, zero telemetry, read-only SQLite access, native SwiftUI + AppKit with zero third-party dependencies.

---

## 🛠️ Quick Start

### macOS (Native SwiftUI)

```bash
git clone https://github.com/jianweiyang666-star/AINotchIsland.git
cd AINotchIsland
./scripts/build_app.sh

cp -R build/AINotchIsland.app /Applications/AINotchIsland.app
open /Applications/AINotchIsland.app
```

### Windows 10/11 ([Windows Guide](./windows/README.md))
- **Prebuilt `.exe` (No Node.js required)**: Download `AINotchIsland-Windows-*-Portable.exe` or `Setup.exe` from [GitHub Releases](https://github.com/jianweiyang666-star/AINotchIsland/releases).
- **Run from source** (Node.js 22+):

```powershell
cd windows
npm install
npm start
```

---

## 📄 License & Attribution

[MIT License](./LICENSE). Core monitoring engine based on [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight).
