# SentenceCoach 开发与协作规范

## 项目定位

**写句子（SentenceCoach）** 是一款专为中文母语者设计的本地优先 macOS 英语写作教练。核心主循环如下：

1. 在内置实战练习板或支持辅助功能的外部 macOS 输入框中追踪光标与草稿内容。
2. 在不抢占输入法焦点的前提下监听实时输入与快捷键（`Tab`、`⇧Tab`、`⌘⌥Return`、`⌘E`、`⌘S`、`⌥Space`、`Esc`）。
3. 通过纯本地规则管线与本地大模型（Apple FoundationModels / 本地 GGUF `llama.cpp` Metal / 可选 OpenAI 兼容接口）生成结构化反馈：
   - `?拼音` / 混输中文词卡词搭桥
   - 实时中式英语搭配纠偏
   - 中文整句实时翻译预览与跟打
   - 句末地道重写对比与词级 Diff
   - 鼠标划选英文中文解读
4. 通过统一的非激活悬浮卡片（`CoachOverlayPanelController` + `CoachPopoverView`）在光标附近呈现反馈，并将弱点与收藏持久化到个人弱点本。

## 隐私边界

- 默认推理（Apple FoundationModels 与本地 GGUF）100% 在本机运行。
- 仅在用户显式选择并配置「OpenAI 兼容接口」时，才会向用户指定的端点发送当前句子的有界请求。
- 除用户主动触发的「模型下载」「版本检查」与显式配置的远程端点外，不发送任何遥测、分析或用户输入数据。
- 所有密码框与安全输入框（`AXSecureTextField` 等）严格跳过监听、读取与提示。

## 架构分层原则

遵循清晰的单向依赖边界，详见 [SOURCE_LAYOUT.md](SOURCE_LAYOUT.md) 与 [ARCHITECTURE.md](ARCHITECTURE.md)：

- `App/`：应用入口、生命周期组合根（`SentenceCoachAppDelegate`）与顶层协调器（`SentenceCoachCoordinator`、`SettingsCoordinator`、`WelcomeCoordinator`）。
- `Models/`：纯值类型、状态枚举、持久化模型与目录定义（无 AppKit 副作用）。
- `Services/`：所有系统边界与副作用（推理引擎、模型下载管理、辅助功能桥接、事件监听、持久化存储、版本更新检查、IPC 控制服务）。
- `Support/`：纯确定性算法与策略（意图检测、词级 Diff、中式英语规则库、双语词典、影子跟打状态机、划词分类）。
- `UI/`：SwiftUI 视图与窗口控制器（统一设计原语、悬浮 HUD、菜单栏面板、独立设置窗口、新手向导、实战练习板）。

## 视觉与代码风格标准

- **统一视觉原语**：所有浮窗与引导卡片必须复用 `UI/Components/CoachDesignSystem.swift` 中的 `CoachCardSurface`、`CoachActionButton`、`CoachBadge` 与 `CoachToggleRow`，禁止在单个功能文件里另起一套材质或按钮规范。
- **文件与类型注释**：新增或重构文件顶部提供简短 `/// File overview:` 说明职责、边界与协作对象；对线程安全、内存回收、IME 避让、AX 偏移等不变量写明 `why` 注释。
- **兼容性**：最低支持 **macOS 14.0+**；任何 macOS 26+ API（如 `FoundationModels`）必须使用 `#if canImport(...)` + `@available(macOS 26.0, *)` 隔离。
- **测试要求**：核心 `Support/`、`Models/` 与可测试 `Services/` 必须编写 Swift Testing 单元测试；提交前必须运行 `swift test` 与 `./scripts/build_app.sh` 验证。
