# SentenceCoach 架构说明

## 总体数据流

```text
PracticeTextView / 外部应用 (GlobalAccessibilityBridge + GlobalEventTapMonitor)
        │
        ▼
SentenceCoachCoordinator (状态协调与防抖调度)
        ├─► Support/Pipeline (WritingIntentDetector, BilingualDraft, ChinglishDiagnosticCatalog, WordDiffEngine)
        ├─► Services/Inference (CoachEngineRouter ─► Apple FoundationModels / LlamaGGUF / OpenAICompatible)
        ├─► Support/ShadowTyping (ShadowTypingController)
        ├─► Services/Persistence (LearningLedgerStore)
        └─► UI/Overlay (CoachOverlayPanelController ─► CoachPopoverView)
```

## 核心子系统

### 1. 推理路由与内存保护 (`Services/Inference`)
- `CoachEngineRouter` 统一管理 3 种后端：
  - **Apple FoundationModels**（macOS 26+ 弱链接，零下载）
  - **本地 GGUF (`LlamaGGUFCoachEngine`)**（通过 `CLlamaBridge` 动态加载 `llama.framework`，Metal 加速）
  - **OpenAI 兼容接口 (`OpenAICompatibleCoachEngine`)**（支持本地 Ollama 或自建接口）
- `LlamaGGUFCoachEngine` 内置懒加载、5 分钟闲置自动卸载（`idleUnloadSeconds = 300`）与 macOS 内存压力监听（`DispatchSourceMemoryPressure`），确保常驻菜单栏时几乎零显存占用。

### 2. 新手引导与模型下载 (`UI/Onboarding` & `Services/ModelManagement`)
- `WelcomeCoordinator` 维护首次启动向导与步骤断点恢复（权限重启后自动回到对应步骤）。
- `ModelDownloadService` 负责从 Hugging Face（或 `hf-mirror.com` 镜像源）断点续传下载 GGUF 权重至 `~/Library/Application Support/SentenceCoach/LlamaRuntime/`，并在完成后验证文件大小与 `GGUF` 魔数头。
- `ModelDownloadCatalogView` 为新手向导与独立设置窗口（`SettingsCoordinator`）共享的同一套模型管理界面，保证首次安装与日常管理的体验完全一致。

### 3. 全局辅助与 IME 安全 (`Services/Accessibility` & `UI/Overlay`)
- `GlobalAccessibilityBridge` 读取当前聚焦输入框文本与光标坐标；针对 Web/Electron 容器壳应用使用时间片遍历 `WebEditorFocusLocator` 避免阻塞主线程。
- `CoachOverlayPanelController` 使用非激活 `NSPanel`（`.floating` 层级），在中文输入法（IME）组词期间自动隐藏或预留 44pt 垂直安全间距，避免遮挡系统候选词栏。
- 划选英文阅读、中文整句翻译、卡词搭桥、搭配纠偏、句末复盘与影子跟打全部统一归口至 `CoachHUDSceneState` 与 `CoachPopoverView` 渲染。

### 4. 实时控制与验收 (`Services/IPC`)
- `CoachLiveControlServer` 提供本地 `--ctl` 控制接口，支持自动化模拟输入、快捷键、切换模式/引擎与高清窗口/浮窗 PNG 截图。
