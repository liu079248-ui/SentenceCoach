<p align="center">
  <img src="Sources/SentenceCoachCore/Resources/SentenceCoach.png" width="128" height="128" alt="写句子 SentenceCoach Logo" />
</p>

<h1 align="center">写句子（SentenceCoach）</h1>

<p align="center">
  <em>专为中文母语者打造的 100% 离线本地优先 macOS 沉浸式英语写作教练</em>
</p>

<p align="center">
  <a href="https://coach.liuyang.dpdns.org/">
    <img alt="Official Website" src="https://img.shields.io/badge/Website-coach.liuyang.dpdns.org-16A34A?style=for-the-badge&logo=safari&logoColor=white" />
  </a>
  <a href="https://coach.liuyang.dpdns.org/releases/latest/SentenceCoach.dmg">
    <img alt="Download DMG" src="https://img.shields.io/badge/Download-SentenceCoach.dmg-0A84FF?style=for-the-badge&logo=apple&logoColor=white" />
  </a>
</p>

<p align="center">
  <a href="https://github.com/liu079248-ui/SentenceCoach/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/liu079248-ui/SentenceCoach/ci.yml?branch=main" /></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-green.svg" /></a>
  <a href="https://github.com/liu079248-ui/SentenceCoach/releases/latest"><img alt="Latest Release" src="https://img.shields.io/github/v/release/liu079248-ui/SentenceCoach" /></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14.0%2B-lightgrey" />
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" />
</p>

---

## 写句子能帮你做什么？

写句子不是“替你无脑代写”的补全工具，而是在你**亲手敲出每一句英文**的过程中，在光标旁轻巧提供实时搭桥、纠偏、复盘与跟打内化，让地道表达真正变成肌肉记忆：

- **💡 卡词搭桥（`?拼音` / 中英混输）** — 写英文遇到卡壳词，直接敲 `?tuichi` 或中文词，停顿即给出区分语体（`日常/Slack` / `正式邮件`）的地道短语与介词槽位，按 `Tab` 填入首选。
- **⚡ 实时搭配纠偏 & 中文整句预览** — 零延迟捕捉高频中式英语陷阱（如 `look forward to see`、`some advices`、`more fast`）；中文输入法下也能实时预览当前整句的自然英文，按 `⌘⌥Return` 填入或 `⌘E` 跟着打。
- **✨ 句末地道重写 + 影子跟打内化** — 敲完 `.` / `?` / `!` 或按 `⌥Space` 弹出词级 Diff 与母语地道版；按 `⌘E` 开启影子跟打，亲手逐字敲亮整句完成内化。
- **📖 鼠标划选英文中文解读（支持 PDF）** — 在文档、浏览器、预览 Preview / Chrome PDF / Acrobat / Zotero 中双击英文单词或拖选句子，自动合并 PDF 断行并轻巧展示释义与语法点拨。
- **⚡ 全局悬浮速写框（`⌥ + ⇧ + Space`）** — 遇到微信等屏蔽 macOS 辅助功能的软件，一键唤起光标旁悬浮速写框，享受完整中译英/查词/纠偏/跟打，按 `⌘ + Return` 自动粘贴回原窗口。
- **📊 个人弱点本 & 收藏复盘** — 菜单栏随时查看今日手写句数、一次地道率、高频弱点 Top 榜与 `⌘S` 收藏好句，一键导出 Markdown 复习卡。

---

## 快速安装（macOS 14.0+）

> **系统要求**：macOS 14.0 (Sonoma) 及以上，强烈推荐 Apple Silicon (M 系列芯片)。Apple Intelligence 原生引擎需 macOS 26+，其他系统均可在应用内一键下载本地开源模型运行。

### 方式一：Homebrew 一键安装（推荐，免系统弹窗）

```bash
brew tap liu079248-ui/sentencecoach
brew install --cask sentencecoach
```

后续升级：

```bash
brew upgrade --cask sentencecoach
```

### 方式二：直接下载安装包（DMG）

1. 前往 **[写句子官网（高速直链）](https://coach.liuyang.dpdns.org/releases/latest/SentenceCoach.dmg)** 或 [GitHub Releases 页面](https://github.com/liu079248-ui/SentenceCoach/releases/latest) 下载最新的 **`SentenceCoach.dmg`**（[官网交互演示与校验值](https://coach.liuyang.dpdns.org/)）。
2. 双击打开 DMG，将 **`SentenceCoach.app`** 拖入右侧 **`Applications`（应用程序）** 文件夹。
3. **首次打开说明**：如果当前版本为未公证的社区免费签名包，macOS 首次打开可能提示“无法验证开发者”或“已损坏”。只需在终端执行一次：
   ```bash
   xattr -cr /Applications/SentenceCoach.app
   ```
   随后即可正常双击启动。

---

## 首次启动与模型选择

首次打开 **写句子** 时，会自动弹出 **4 步新手配置向导**，引导你完成：

1. **权限引导（可选）** — 内置「实战写作练习板」无需任何权限即可立即体验；如需在 Slack、Notes、浏览器、邮件等跨软件使用，向导提供一键拖拽授权引导。
2. **选择本地推理引擎** — 三种后端随时可在 **偏好设置（`⌘,`）** 切换：
   - **🦙 本地 GGUF 模型（推荐，macOS 14+ 全兼容）**：应用内直接一键下载两档精选开源模型，内置 **Hugging Face 官方源 / 国内加速镜像（`hf-mirror.com`）** 切换、断点续传、完整性校验与本地 `.gguf` 导入：
     - **轻量极速版**：`Qwen2.5-1.5B-Instruct-Q4_K_M.gguf`（约 1.1 GB，8GB 内存友好）
     - **推荐主力版**：`Qwen3-4B-Instruct-2507-Q4_K_M.gguf`（约 2.5 GB，16GB+ 最佳质量）
   - **🧠 Apple FoundationModels（macOS 26+）**：系统自带，零下载开箱即用。
   - **🌐 OpenAI 兼容接口**：可自由接入本地 Ollama、局域网服务或自定义 HTTPS 接口。

> 本地 GGUF 引擎默认启用**智能省内存**：闲置 5 分钟或系统内存紧张时自动释放显存至 ~0 MB，后台常驻零负担。

---

## 隐私与权限边界

- **100% 本地优先**：默认推理引擎（本地 GGUF 与 Apple 原生模型）全部在你的 Mac 上离线运行，无账号、无遥测、无分析上报。
- **可控的联网范围**：除你主动点击「下载模型」「检查更新」或显式配置的「OpenAI 兼容接口」外，不向外部发送任何输入内容。
- **密码框严格免疫**：所有 `AXSecureTextField` 及安全输入框均被强制跳过，绝不监听或读取。

详细快捷键与全部场景说明见 [使用指南（USER_GUIDE.md）](USER_GUIDE.md)。

---

## 本地开发与自行构建

仅需 macOS 14+ 与 Xcode Command Line Tools（Swift 6.0+）：

```bash
git clone https://github.com/liu079248-ui/SentenceCoach.git
cd SentenceCoach

# 1. 拉取官方预编译 llama.framework（本地已有会自动跳过）
./scripts/fetch_llama_framework.sh

# 2. 运行全部单元测试
swift test --disable-index-store

# 3. 编译并打包自包含 SentenceCoach.app
./scripts/build_app.sh

# 4. 打包可分发 SentenceCoach.dmg
python3 scripts/build_release_dmg.py --app dist/SentenceCoach.app --output dist/SentenceCoach.dmg
```

架构说明、目录边界、发布与官网自托管部署流程请参阅 [ARCHITECTURE.md](ARCHITECTURE.md)、[SOURCE_LAYOUT.md](SOURCE_LAYOUT.md)、[CONTRIBUTING.md](CONTRIBUTING.md)、[RELEASING.md](RELEASING.md) 与 [DEPLOY.md](DEPLOY.md)。

---

## 开源许可

SentenceCoach 基于 [MIT License](LICENSE) 开源。第三方依赖（如 `llama.cpp`）许可详见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
