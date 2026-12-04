**English** | [简体中文](./README.zh-CN.md) | [Changelog](./CHANGELOG.md)

# 🏝️ AINotchIsland

> A native macOS cross-app AI conversation status monitor — turn your background **Gemini (Antigravity)**, **Codex**, and **Claude Code** sessions into an Apple-style **Dynamic Island** with 5 switchable animated companions.

Forked and redesigned from [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight) (MIT License), keeping 100% of its rock-solid local read-only monitoring core while completely reimagining the UI as a unified Dynamic Island with custom SwiftUI vector & pixel companions.

---

## ✨ 5 Switchable Animated Skins

Switch instantly from the expanded island strip or menu bar. Every companion animates across **Idle**, **Working**, **Needs Attention**, and **Completed** states — and reacts playfully when clicked:

1. **Bicolor Ragdoll Cat (`海双布偶猫`)** — Custom fluffy seal-bicolor Ragdoll cat with cozy loaf nap, signature serious `"盯"` stare, paw-tap attention alert, and smiling celebration.
2. **Retro Pixel Shiba (`复古像素柴犬`)** — Razor-sharp pixel-art Shiba Inu with cream eyebrow dots, red bandana, trotting animation, and wagging tail.
3. **Heart Chick Girl (`元气爱心小鸡`)** — Chibi figurine golden-haired chick girl with plush red heart headband, feathered yellow-red dress, 3 orange tail feathers, and plush red heart across 4 animated poses with red-gold heart sparkle trails, dual radar alerts, and rotating aurora halo.
4. **Claude Cyber Girl (`Claude 暖光少女`)** — Silver-cream wavy hair, glowing terracotta headphones & floating starburst halo with 4 animated poses and warm amber cyber-neon FX.
5. **DeepSeek Cyber Girl (`DeepSeek 大肥鱼`)** — Luminous headphone & floating whale-halo cyber chibi girl across three outfit & neon FX states: pleated skirt with cyber data-stream (working), black stockings with dual coral/blue radar alert (attention), and white stockings with rotating neon aurora fireworks (done).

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

```bash
git clone https://github.com/jianweiyang666-star/AINotchIsland.git
cd AINotchIsland
./scripts/build_app.sh

cp -R build/AINotchIsland.app /Applications/AINotchIsland.app
open /Applications/AINotchIsland.app
```

---

## 📄 License & Attribution

[MIT License](./LICENSE). Core monitoring engine based on [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight).
