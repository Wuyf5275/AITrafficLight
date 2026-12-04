[English](#english) | [简体中文](#简体中文)

# 🤝 Contributing to AITrafficLight / 参与贡献

---

<a id="english"></a>

## English

Thank you for building with **AITrafficLight**!

### Branch Policy (Important)
To keep the default experience clean and rock-solid for every user while welcoming community creativity:

- **`main`** — Clean, stable release branch maintained by the repository owner.
- **`community`** — **Open experimental branch** for community features, new AI desktop tool integrations, custom skins/themes, and experimental ideas.

### How to Submit a Pull Request
1. Fork this repository and branch off **`community`** (or **`main`**).
2. Make your changes and verify locally (`swift build` / `swift test` and `./scripts/build_app.sh`).
3. Set the Pull Request **base branch to `community`** (not `main`).
4. Well-tested, widely useful features in `community` may be selectively cherry-picked into `main` later.

---

<a id="简体中文"></a>

## 简体中文

感谢为 **AITrafficLight（AI 红绿灯）** 贡献代码和创意！

### 分支管理规范（重要）
为了在保持默认主线纯净稳定的同时，鼓励大家自由提交实验性功能、新皮肤或更多 AI 客户端适配：

- **`main`**：纯净稳定主分支，由仓库维护者严格把关，确保所有用户拉取即稳定可用。
- **`community`**：**社区实验分支**，专门接收社区贡献的新特性、第三方 AI 客户端支持、个性化主题/皮肤与实验想法。

### 如何提交 Pull Request
1. Fork 本仓库，从 **`community`**（或 `main`）切出你的开发分支。
2. 本地验证编译与测试通过（`swift build` / `swift test` 以及 `./scripts/build_app.sh`）。
3. 提交 PR 时，请把目标分支（**base**）选择为 **`community`**（不要直接合入 `main`）。
4. 在 `community` 中经验证稳定且受大家欢迎的功能，后续会挑选合回 `main`。
