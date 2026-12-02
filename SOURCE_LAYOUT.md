# SentenceCoach 源码目录规范

本文件定义了仓库内每个目录的单一职责。新增文件时请优先按职责归位，避免堆入杂项目录。

```text
Sources/
├── CLlamaBridge/                       # llama.cpp C ABI 桥接层（运行时 dlopen llama.framework）
├── SentenceCoachApp/
│   └── main.swift                      # 应用入口、AppDelegate、菜单栏与 --ctl CLI 解析
└── SentenceCoachCore/
    ├── App/
    │   └── Coordinators/               # 顶层状态与窗口协调器
    │       ├── SentenceCoachCoordinator.swift
    │       ├── SettingsCoordinator.swift
    │       └── WelcomeCoordinator.swift
    ├── Models/                         # 领域模型、引擎配置、推荐模型目录
    ├── Services/
    │   ├── Accessibility/              # AX 读取/写入、全局键盘鼠标事件监听、Web 焦点查找
    │   ├── IPC/                        # --ctl 本地 Unix Socket 控制服务器与截图导出
    │   ├── Inference/                  # 三引擎路由与 Apple / GGUF / OpenAI 实现
    │   ├── ModelManagement/            # GGUF 模型下载器、镜像切换、校验与本地导入
    │   ├── Persistence/                # 个人弱点账本与新手向导进度持久化
    │   └── Updates/                    # GitHub Releases 轻量级版本检查服务
    ├── Support/
    │   ├── Pipeline/                   # 意图识别、双语草稿、词级 Diff、规则与词典
    │   ├── Reading/                    # 划选英文分类与提示词构造
    │   └── ShadowTyping/               # 影子跟打逐字推进状态机
    ├── UI/
    │   ├── Components/                 # 统一卡片表面、按钮、标签与设置开关行
    │   ├── MenuBar/                    # 菜单栏图标控制器与轻量日常面板
    │   ├── Onboarding/                 # 首次启动分步向导与 SwiftUI 辅助功能授权引导卡片
    │   ├── Overlay/                    # 统一非激活悬浮面板、全部 HUD 卡片视图与输入框标记
    │   ├── Practice/                   # 内置实战写作练习板窗口与自定义 NSTextView
    │   ├── QuickComposer/              # 全局悬浮速写框（⌥⇧Space，兼容微信及任意无 AX 应用）
    │   └── Settings/                   # 独立设置窗口与共享模型下载目录视图
    └── Resources/                      # SentenceCoach.icns 应用图标资源

Tests/
└── SentenceCoachTests/                 # Swift Testing 单元测试套件

scripts/
├── fetch_llama_framework.sh            # 拉取并校验固定版本官方 llama.cpp macOS xcframework
├── build_app.sh                        # 编译、组装并签名自包含 SentenceCoach.app
└── build_release_dmg.py                # 打包美观拖拽安装版 SentenceCoach.dmg（支持签名与公证开关）
```
