# 写句子（SentenceCoach）官网与服务器同步部署指南

本项目采用「**本地 Mac 构建打包 + Ubuntu 1 核服务器轻量静态托管**」方案：
- 官网源码位于 [website/](website/)（纯静态 HTML/CSS/JS，零构建依赖，支持中英双语、暗/亮主题与高拟真交互演示）。
- 服务器运行轻量调优后的 Nginx（`worker_processes 1`，常驻内存仅约 6–10 MB），只托管静态页面、最新/历史 `.dmg` 安装包与 `latest.json` 版本清单，**不上传源码与 3 GB 本地模型**。
- 服务器连接信息保存在本地 `.deploy.env`（已加入 `.gitignore`，不会提交到公开 GitHub 仓库；模板见 [.deploy.env.example](.deploy.env.example)）。

---

## GitHub 与服务器全自动同步（推荐）

仓库已配置两条 GitHub Actions 工作流，配好 Secrets 后**只要 `git push` 或打版本标签，服务器就会自动同步更新**：

- **网页自动更新**（[.github/workflows/deploy-web.yml](.github/workflows/deploy-web.yml)）：推送到 `main` 且修改了 `website/` 时，约 10 秒内自动 `rsync` 同步到服务器（也可在 GitHub Actions 页面手动触发）。
- **发版自动同步 DMG**（[.github/workflows/release.yml](.github/workflows/release.yml)）：推送语义化标签（如 `git tag v1.0.3 && git push origin v1.0.3`）时，GitHub Actions 在 `macos-26` 上自动测试、打包 `SentenceCoach.dmg` 并发布 GitHub Release，随后自动把 DMG、SHA-256、更新后的 `latest.json` 与 `website/` 一并同步到你的 VPS（自动保留最近 3 个历史版本）。

### 一次性配置 GitHub Secrets

打开仓库的 **Settings → Secrets and variables → Actions → New repository secret**，添加以下变量：

| Secret 名称 | 是否必填 | 说明 |
| :--- | :--- | :--- |
| `VPS_HOST` | 必填 | 服务器公网 IP（如 `103.232.92.252`） |
| `VPS_SSH_KEY` | 必填 | 已授权登录该服务器的 SSH 私钥全文（`-----BEGIN OPENSSH PRIVATE KEY-----` 开头） |
| `VPS_USER` | 可选 | 登录用户名，默认 `root` |
| `VPS_PORT` | 可选 | SSH 端口，默认 `22` |
| `VPS_REMOTE_DIR` | 可选 | 网站父目录，默认 `/var/www/sentencecoach` |

> 未配置 `VPS_HOST` / `VPS_SSH_KEY` 时，工作流会自动跳过 VPS 同步步骤，不会导致 CI 报错。

---

## 日常本地一键更新速查

### 1. 只修改了网页（`website/`）：秒级更新
```bash
./scripts/deploy.sh --web
```
通过 `rsync` 增量同步网页文件，通常 2 秒内生效，不会影响服务器上的 `/releases/` 安装包。

### 2. 本地改了 App 代码，需要发新版并同步服务器
```bash
./scripts/deploy.sh --release --version 1.0.2 --notes "修复划词兼容问题，优化卡词响应速度"
```
这条命令会自动完成：
1. 在本地 Mac 运行 `swift test`、构建 `SentenceCoach.app` 并打包 `dist/SentenceCoach.dmg` + SHA-256；
2. 将安装包上传至服务器 `/var/www/sentencecoach/releases/v1.0.2/`；
3. 原子切换 `/releases/latest` 软链到新版本，并自动清理更早的版本（默认保留最近 **3** 个版本）；
4. 自动生成 `/releases/latest.json`（网页会自动读取并刷新版本号、大小、SHA-256 与更新说明）；
5. 同步最新 `website/` 网页。

> 如果本地已经手动编好 `dist/SentenceCoach.dmg`，可加 `--skip-build` 直接上传：
> ```bash
> ./scripts/deploy.sh --release --version 1.0.1 --skip-build
> ```

### 3. 一键回滚到历史版本
```bash
./scripts/deploy.sh --rollback v1.0.1
```

### 4. 查看服务器状态、内存与已发布版本
```bash
./scripts/deploy.sh --status
```

---

## 后续可选升级

### 替换为真实 macOS 录屏动画
1. 用 macOS 录屏（`⌘⇧5`）录制对应功能片段（建议 10 秒以内 `.mov`）。
2. 用 `ffmpeg` 压成极小体积静音 MP4（通常仅 300KB–1MB）：
   ```bash
   ffmpeg -i input.mov -an -c:v libx264 -crf 26 -pix_fmt yuv420p -movflags +faststart website/assets/demo-bridge.mp4
   ```
3. 在 [website/app.js](website/app.js) 顶部的 `REAL_VIDEOS` 中填入对应路径（如 `bridge: "assets/demo-bridge.mp4"`），运行 `./scripts/deploy.sh --web` 即可生效。

### 以后绑定域名并开启免费 HTTPS
1. 在域名平台添加一条 `A` 记录指向你的服务器 IP。
2. 在 `.deploy.env` 填好 `DEPLOY_DOMAIN="你的域名"`，然后执行一次：
   ```bash
   ./scripts/deploy.sh --init-server --domain 你的域名 --https --email 你的邮箱
   ```
   Nginx 会自动配置域名并通过 Let's Encrypt 申请与自动续期免费 HTTPS 证书。
