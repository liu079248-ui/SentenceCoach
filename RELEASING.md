# 发布流程（Releasing SentenceCoach）

SentenceCoach 通过 GitHub Actions 工作流（`.github/workflows/release.yml`）自动化完成编译、DMG 打包与 GitHub Release 发布。

## 发布新版本

1. 更新版本号（可选：推送标签会自动注入 `CFBundleShortVersionString` 与 `CFBundleVersion`）。
2. 打语义化版本标签并推送：

```bash
git tag v1.0.0
git push origin v1.0.0
```

也可以在 GitHub Actions 页面手动触发 `Release` workflow（支持 `publish: false` 进行试跑验证）。

## 流水线阶段

1. **Fetch Runtime**：运行 `scripts/fetch_llama_framework.sh` 拉取固定版本的 `llama.cpp` macOS 推理框架。
2. **Build & Test**：运行 `swift test` 与 `./scripts/build_app.sh` 构建 Release 版自包含 `SentenceCoach.app`。
3. **Sign & Package DMG**：运行 `scripts/build_release_dmg.py` 生成带 `Applications` 快捷方式的 `SentenceCoach.dmg` 并计算 SHA-256。
   - **默认模式（无 Apple Developer 证书）**：使用 ad-hoc 签名，配合 Homebrew Cask 免 Gatekeeper 拦截安装。
   - **完整公证模式（可选）**：在仓库 Secrets 配置以下变量后自动启用 Developer ID 签名与 Apple Notarization：
     - `APPLE_DEVELOPER_ID_CERT_BASE64`
     - `APPLE_DEVELOPER_ID_CERT_PASSWORD`
     - `APPLE_SIGNING_IDENTITY`
     - `APPLE_NOTARY_APPLE_ID`
     - `APPLE_NOTARY_TEAM_ID`
     - `APPLE_NOTARY_APP_PASSWORD`
4. **GitHub Release**：上传 `SentenceCoach.dmg`、`SentenceCoach.dmg.sha256` 并自动生成发行说明（含 Homebrew 更新指引）。

## 同步 Homebrew Cask

仓库提供标准模板 [packaging/homebrew/sentencecoach.rb](packaging/homebrew/sentencecoach.rb)。发布新版本后，将 Release 中的 `version` 与 `sha256` 更新至你的 Tap 仓库（例如 `liu079248-ui/homebrew-sentencecoach`）即可。
