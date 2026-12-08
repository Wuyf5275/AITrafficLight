# 🏝️ AI 灵动岛 · Windows 版

基于 Electron + Node 内置 `node:sqlite`（零 C++ 编依赖）构建的 Windows 10/11 桌面灵动岛，完整复刻 macOS 原生版的 **5 套动态皮肤** 与 **Gemini (Antigravity) / Codex / Claude Code** 跨应用任务监控。

## ✨ 核心功能

- **5 套像素/萌宠动态皮肤一键切换**：`多多`、`GPT 银白小龙娘`、`Gemini 异瞳星狐娘`、`Claude 焦糖星芒大小姐`、`DeepSeek 蓝色鲸鱼娘`
- **绕岛巡游 & 点击穿透**：进行中状态自动跳出左框沿灵动岛底边巡游/热舞，左框切换为对应品牌矢量 Logo（毛线球 / OpenAI 六瓣星结 / Gemini 四芒星 / Claude 八角星芒 / DeepSeek 蓝鲸），外部区域 100% 点击穿透不挡浏览器标签页
- **双停靠形态**：屏幕顶部居中「顶置灵动岛」 & 任意拖动「自由悬浮岛」（托盘支持一键重置）
- **实时监控 & 自动已读**：
  - 本地只读监控 `%USERPROFILE%\.gemini\antigravity`、`%USERPROFILE%\.codex`、`%USERPROFILE%\.claude`
  - 内置 Windows PowerShell 版 Claude Code 实时审批 Hook（写入 `%USERPROFILE%\.claude\settings.json` 前自动校验合法性，绝不覆写损坏配置，日志超 256KB 自动轮转）
  - 支持点击直达对应桌面应用 / 终端，支持「看完自动消除绿灯」与开机自启

## 🚀 使用方式

### 方式一：直接下载免安装压缩包 / `.exe`（推荐给朋友）
1. 打开仓库右侧 **Releases** 页面（[点击直达最新 Windows 构建](https://github.com/jianweiyang666-star/AINotchIsland/releases/tag/windows-latest)）；
2. 下载 `AINotchIsland-Windows-1.0.0-x64-Portable.zip`（解压后直接双击 `AINotchIsland.exe`，免装 Node.js / 免安装）或 GitHub Actions 构建的单文件 `.exe`；
3. 启动后屏幕正上方即会出现灵动岛，右键右下角系统托盘图标可切皮肤、试看动画或开启开机自启。

> 提示：由于安装包未购买商业代码签名证书，Windows SmartScreen 首次打开可能提示“已保护你的电脑”，点 **更多信息 → 仍要运行** 即可。

### 方式二：在 Windows 本地从源码运行 / 自行打包

需要 Node.js 22+：

```powershell
git clone https://github.com/jianweiyang666-star/AINotchIsland.git
cd AINotchIsland\windows
npm install
npm start
```

自行打包 `.exe`：

```powershell
npm run dist:win
# 产物输出在 windows\dist\ 目录
```
