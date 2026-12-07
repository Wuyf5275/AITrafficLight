[English](./README.md) | **简体中文** | [更新日志](./CHANGELOG.md)

# 🏝️ AI 灵动岛（AINotchIsland）

> 支持 **macOS（原生 SwiftUI）** 与 **Windows 10/11（`windows/` Electron 版）** 的跨应用 AI 对话状态监控器 —— 将后台运行的 **Gemini (Antigravity)**、**Codex** 和 **Claude Code** 会话，化身为苹果风格的 **桌面灵动岛 + 5 款动态皮肤**。

基于 [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight)（MIT 协议）二次开发，完整保留全部本地只读监控、防误报与直达对话能力，全面重做为一体化苹果灵动岛交互与 5 款可随时切换的动态皮肤。

---

## ✨ 5 款可一键切换皮肤

在展开的灵动岛顶部或菜单栏中，随时一键切换，且每种皮肤都针对 **空闲打盹 / 进行中 / 待处理提醒 / 已完成庆祝** 拥有独立动画，点击小宠物还会触发互动彩蛋：

| 皮肤 | 风格特色 |
| :--- | :--- |
| **多多** | 定制海双布偶猫桌面萌宠，左侧留毛线球小窝，多多沿整个灵动岛底边自由来回漫步，自动切换 **撒欢奔跑（粉嫩脚印+追蝴蝶）、腾空跳跃、坐下舔爪舔毛、歪头揣爪卖萌（飘爱心）** 四大招宠动作 |
| **GPT 银白小龙娘** | 黑白低像素小龙娘四态贴图，进行中左框化为旋转 **OpenAI 六瓣星结 Logo**，本体带银白光流绕岛巡游 |
| **Gemini 异瞳星狐娘** | 蓝紫粉金异瞳低像素星狐娘四态贴图，进行中左框化为发光 **Gemini 四芒星 Logo**，本体带星光拖尾绕岛巡游 |
| **Claude 焦糖星芒大小姐** | 焦糖系低像素大小姐四态贴图，进行中左框化为旋转 **Claude 暖橘八角星芒 Logo**，本体带暖金光流绕岛巡游 |
| **DeepSeek 蓝色鲸鱼娘** | 低像素蓝色鲸鱼女仆四态贴图，进行中左框化为 **DeepSeek 蓝色小鲸鱼 Logo**，本体绕岛轻跑并伴随霓虹舞台与 ♪ ♫ 音符热舞 |

---

## 🚀 核心特性

- **一体化苹果灵动岛形态（三模式自适应）**
  - **刘海屏融合模式**：在 MacBook 刘海屏上自动贴合包裹物理刘海左右双耳，丝滑向下展开且自动避让摄像头区域。
  - **屏幕顶部灵动岛**：外接显示器或无刘海屏自动贴合屏幕正顶居中，复刻 iPhone 灵动岛体验。
  - **自由拖动悬浮岛**：可拖到屏幕任意位置的黑色胶囊，记住坐标，支持一键复位。
- **鼠标滑入自动展开 + 点击常驻**：支持智能悬停防误触（0.26s 缓开），也可随时在底部或菜单栏开关。
- **菜单栏「试看动画效果」**：空闲时也能一键预览空闲、干活、待处理、已完成 4 种动态表现。
- **严格手动「已读」消提醒 & 一键直达对话**：点击任务直达 Gemini / Codex / Claude 对应会话窗口，不误消已完成提醒；仅点击「已读」或「全部已读」才清除并持久化。
- **100% 本地只读、零联网、零第三方依赖**：纯 SwiftUI + AppKit + 系统 `SQLite3`，不上传任何数据。

---

## 🛠️ 快速构建与安装

### macOS 原生版
- 环境要求：macOS 14.0+、Swift 5.9+（Xcode 或 Xcode Command Line Tools）

```bash
git clone https://github.com/jianweiyang666-star/AINotchIsland.git
cd AINotchIsland
./scripts/build_app.sh

cp -R build/AINotchIsland.app /Applications/AINotchIsland.app
open /Applications/AINotchIsland.app
```

### Windows 10/11 版（[查看详细说明](./windows/README.md)）
- **免装环境直接用**：前往 [GitHub Releases](https://github.com/jianweiyang666-star/AINotchIsland/releases) 下载 `AINotchIsland-Windows-*-Portable.exe`（便携版）或 `Setup.exe` 双击运行；
- **从源码运行**（需要 Node.js 22+）：

```powershell
cd windows
npm install
npm start
```

---

## 📄 开源协议与致谢

本项目采用 [MIT License](./LICENSE)，底层监控核心基于 [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight)。
