[English](./README.md) | **简体中文** | [更新日志](./CHANGELOG.md)

# 🏝️ AI 灵动岛（AINotchIsland）

> macOS 原生跨应用 AI 对话状态监控器 —— 将后台运行的 **Gemini (Antigravity)**、**Codex** 和 **Claude Code** 会话，化身为苹果风格的 **MacBook 刘海灵动岛 + 可爱动态小宠物**。

基于 [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight)（MIT 协议）二次开发，完整保留全部本地只读监控、防误报与直达对话能力，全面重做为一体化苹果灵动岛交互与 5 款可随时切换的动态皮肤。

---

## ✨ 5 款可一键切换皮肤

在展开的灵动岛顶部或菜单栏中，随时一键切换，且每种皮肤都针对 **空闲打盹 / 进行中 / 待处理提醒 / 已完成庆祝** 拥有独立动画，点击小宠物还会触发互动彩蛋：

| 皮肤 | 风格特色 |
| :--- | :--- |
| **海双布偶猫** | 定制海双布偶猫（带经典「盯」字提醒），揣手打盹、认真盯活、抬爪等你拍板、开心庆祝 |
| **复古像素柴犬** | 锐利像素网格小柴犬，带经典奶油眉点与红领结，奔跑摇尾巴、通关亮金星 |
| **元气爱心小鸡** | 手办风金发爱心小鸡少女（大红爱心发箍 + 羽毛黄红裙 + 三根橘色尾羽 + 怀抱大红爱心），4 种动态表情配小红心星光拖尾、红金双色雷达、旋转极光环特效 |
| **Claude 暖光少女** | 银白长卷发 + 暖橘发光耳机 + 悬浮星芒光环，4 种动态表情配暖金数据流、红橘双色雷达、旋转琥珀极光环特效 |
| **DeepSeek 大肥鱼** | 赛博发光耳机 + 悬浮蓝鲸光环少女，三套穿搭对应三种状态特效：百褶裙赛博数据流（进行中）、黑丝红蓝雷达招手（待处理）、白丝极光环礼花欢呼（已完成） |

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

### 环境要求
- macOS 14.0+
- Swift 5.9+（Xcode 或 Xcode Command Line Tools）

```bash
git clone https://github.com/jianweiyang666-star/AINotchIsland.git
cd AINotchIsland
./scripts/build_app.sh

cp -R build/AINotchIsland.app /Applications/AINotchIsland.app
open /Applications/AINotchIsland.app
```

---

## 📄 开源协议与致谢

本项目采用 [MIT License](./LICENSE)，底层监控核心基于 [Wuyf5275/AITrafficLight](https://github.com/Wuyf5275/AITrafficLight)。
