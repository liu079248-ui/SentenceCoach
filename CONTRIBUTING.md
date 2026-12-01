# 参与贡献（Contributing）

欢迎向 SentenceCoach 提交 Issue、规则词库改进或 Pull Request！

## 本地开发环境

- **系统要求**：macOS 14.0+（推荐 Apple Silicon）
- **工具链**：Xcode Command Line Tools（Swift 6.0+），无需打开完整 Xcode 即可编译与测试

### 1. 拉取本地推理框架（首次）

```bash
./scripts/fetch_llama_framework.sh
```

脚本会从官方 `ggml-org/llama.cpp` Release 下载固定版本的 `llama.xcframework` 并提取至 `Frameworks/llama.framework`（本地已存在时自动跳过）。

### 2. 运行单元测试

```bash
export TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache
swift test --disable-index-store --disable-sandbox \
  --scratch-path /tmp/sentence-coach-build \
  -Xswiftc -module-cache-path -Xswiftc /tmp/swift-cache \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks
```

### 3. 编译并运行 `.app`

```bash
./scripts/build_app.sh
open dist/SentenceCoach.app
```

### 4. 打包本地测试 `.dmg`

```bash
python3 scripts/build_release_dmg.py --app dist/SentenceCoach.app --output dist/SentenceCoach.dmg
```

## 提交规范

- 请遵守 [AGENTS.md](AGENTS.md) 中的分层边界与视觉统一规范。
- 提交前确保所有单元测试通过，且不包含本地 `models/`、`data/`、`dist/` 或个人密钥文件。
