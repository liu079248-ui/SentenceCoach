(() => {
  "use strict";

  // Optional drop-in real recordings: add { bridge: "assets/demo-bridge.mp4" } when ready.
  const REAL_VIDEOS = {};

  const I18N = {
    zh: {
      "page.title": "写句子 SentenceCoach — macOS 本地优先沉浸式英语写作教练",
      "brand.name": "写句子",
      "nav.demo": "交互演示",
      "nav.features": "核心能力",
      "nav.engines": "本地引擎",
      "nav.install": "安装指南",
      "nav.faq": "常见问题",
      "nav.download": "下载",
      "hero.badge": "macOS 14.0+ · 100% 本地优先 · 免费开源（MIT）",
      "hero.title": "敲出每一句地道英文，<br class=\"br-desktop\" />就在你的光标旁。",
      "hero.subtitle":
        "不是替你无脑代写的补全工具。写句子常驻 macOS 菜单栏，在你亲手打字的过程中提供 <strong>?拼音卡词搭桥</strong>、<strong>中式英语实时纠偏</strong>、<strong>句末地道重写</strong>与<strong>影子跟打内化</strong>——完全在你的 Mac 本地运行，无账号、无订阅、无隐私上传。",
      "hero.downloadCta": "下载 macOS 安装包",
      "common.copy": "复制",
      "common.copied": "已复制 ✓",
      "demo.worksIn": "任意软件输入框直接生效：",
      "demo.app.wechat": "微信",
      "demo.app.notes": "备忘录",
      "demo.offlineBadge": "断网离线可用 · 本地模型 0 上传",
      "demo.offlineMini": "离线运行",
      "demo.ai.mode": "和 Codex 一起工作",
      "demo.mail.send": "发送",
      "demo.wechat.tag": "⌥⇧Space 离线英译",
      "demo.wechat.send": "发送(S)",
      "demo.tab.bridge": "?拼音卡词搭桥",
      "demo.tab.collocation": "中式英语实时纠偏",
      "demo.tab.rewrite": "句末重写 + 影子跟打",
      "demo.tab.reading": "PDF 划词 + 速写框",
      "demo.recognized": "输入框已识别",
      "demo.replay": "重播",
      "demo.practiceMode": "练习模式",
      "strip.local": "本地推理，数据不出 Mac",
      "strip.memory": "闲置自动卸载显存，后台零负担",
      "strip.free": "MIT 开源免费，无账号无订阅",
      "strip.compat": "原生 SwiftUI，全局跨软件工作",
      "features.eyebrow": "核心能力",
      "features.title": "像母语同事坐在旁边，但从不抢你的键盘",
      "features.subtitle": "从卡词到落笔，再到复盘内化，所有反馈都收束在光标旁同一张轻巧的非激活悬浮卡里。",
      "feat.1.title": "?拼音 / 混输卡词搭桥",
      "feat.1.desc":
        "写英文突然卡壳？直接敲 <code>?tuichi</code> 或中文词，停顿 0.35 秒即给出区分语体（日常 Slack / 正式邮件）的地道短语与介词槽位，按 <kbd>Tab</kbd> 填入或自行回退练习。",
      "feat.2.title": "零延迟中式英语纠偏",
      "feat.2.desc":
        "本地确定性规则引擎瞬间捕获 <code>look forward to see</code>、<code>some advices</code>、<code>discuss about</code>、<code>more fast</code> 等高频陷阱，不等大模型、不打断打字节奏。",
      "feat.3.title": "句末词级 Diff + 影子跟打",
      "feat.3.desc":
        "敲完句号或按 <kbd>⌥Space</kbd> 弹出红绿词级对比与母语地道版；按 <kbd>⌘E</kbd> 开启幽灵底纹影子跟打，亲手逐字敲亮整句，真正练成肌肉记忆。",
      "feat.4.title": "中文整句实时英译预览",
      "feat.4.desc":
        "中文输入法正常选字不抢焦点，汉字上屏停顿后即在光标旁预览自然英文。可按 <kbd>⌘⌥Return</kbd> 直接替换，或按 <kbd>⌘E</kbd> 照着英文亲手敲一遍。",
      "feat.5.title": "划选英文中文解读（支持 PDF）",
      "feat.5.desc":
        "在浏览器、预览 Preview、Chrome PDF、Acrobat、Zotero 中双击单词或拖选英文句，自动合并 PDF 断行与连字符，轻巧展示中文释义与语法点拨。",
      "feat.6.title": "全局速写框 + 个人弱点本",
      "feat.6.desc":
        "微信等屏蔽辅助功能的软件？按 <kbd>⌥⇧Space</kbd> 唤起悬浮速写框，写完 <kbd>⌘Return</kbd> 自动贴回原窗口。菜单栏自动沉淀高频弱点榜与 <kbd>⌘S</kbd> 好句收藏，一键导出 Markdown。",
      "engines.eyebrow": "推理引擎与隐私",
      "engines.title": "三种后端自由切换，默认 100% 离线运行",
      "engines.subtitle": "开箱自带 4 步新手向导，国内用户无需折腾代理即可一键拉取精选本地模型。",
      "engines.recommended": "推荐 · macOS 14+ 全兼容",
      "engines.optional": "可选扩展",
      "engines.gguf.title": "本地 GGUF（llama.cpp Metal）",
      "engines.gguf.desc":
        "内置 Apple Metal GPU 加速引擎，应用内一键下载开源模型，原生支持 <strong>Hugging Face 官方源 / 国内加速镜像（hf-mirror.com）</strong>、断点续传与 SHA 校验。",
      "engines.gguf.m1": "轻量极速版：Qwen2.5-1.5B（~1.1 GB，8GB 内存友好）",
      "engines.gguf.m2": "推荐主力版：Qwen3-4B（~2.5 GB，16GB+ 最佳质量）",
      "engines.gguf.m3": "智能省内存：闲置 5 分钟自动卸载显存至 ~0 MB",
      "engines.apple.title": "Apple FoundationModels",
      "engines.apple.desc":
        "在支持 Apple Intelligence 的 macOS 26+ 设备上直接调用系统端侧大模型，无需额外下载任何模型权重，真正零体积开箱即用。",
      "engines.openai.title": "OpenAI 兼容接口",
      "engines.openai.desc":
        "支持自定义接入本机 Ollama、LM Studio、局域网模型服务或任意 OpenAI 协议接口；仅在你显式启用时才发送当前单句。",
      "privacy.title": "严格的隐私与安全边界",
      "privacy.desc":
        "所有密码框与安全输入框（<code>AXSecureTextField</code> 等）均在底层强制跳过，绝不监听、读取或提示。除你主动触发的「模型下载」「检查更新」或显式配置的远程接口外，不发送任何遥测或用户输入数据。",
      "install.eyebrow": "快速安装",
      "install.title": "30 秒在你的 Mac 上启动写句子",
      "install.subtitle": "提供本服务器高速直链 DMG 与 Homebrew Cask 两种安装方式，内置实战练习板无需授权即可先体验。",
      "install.opt1.badge": "方式一 · 直接下载（推荐）",
      "install.opt1.title": "高速直链下载 SentenceCoach.dmg",
      "install.opt1.s1": "点击下方按钮下载最新版 <code>SentenceCoach.dmg</code>，双击并将 <strong>写句子</strong> 拖入 <code>Applications</code>（应用程序）。",
      "install.opt1.s2": "若首次打开提示“无法验证开发者”（免费开源自签名包常见提示），在终端执行一次下方命令即可放行：",
      "install.downloadDmg": "下载 SentenceCoach.dmg",
      "install.opt2.badge": "方式二 · 终端一键安装",
      "install.opt2.title": "Homebrew Cask（免弹窗提示）",
      "install.opt2.desc": "如果你平时习惯用 Homebrew 管理 macOS 软件，运行以下两条命令即可一键安装并自动完成放行：",
      "install.opt2.upgrade": "后续升级只需运行：<code>brew upgrade --cask sentencecoach</code>",
      "release.defaultNotes": "最新稳定版本，包含完整本地 GGUF 引擎支持、PDF 划词解读与全局悬浮速写框。",
      "release.history": "历史存档",
      "keys.eyebrow": "快捷键速查",
      "keys.title": "双手不离键盘，行云流水",
      "keys.tab": "采纳首选词组 / 句中纠偏 / 替换为句末基础修正",
      "keys.shiftTab": "一键替换为「✨ 母语地道版」整句",
      "keys.cmdE": "开启影子跟打模式，逐字敲亮内化表达",
      "keys.cmdOptEnter": "将当前中文句替换为预览的英文译文",
      "keys.optSpace": "主动触发当前句末复盘与词级对比",
      "keys.optShiftSpace": "随时唤起全局悬浮速写框（微信 / 任意软件）",
      "keys.cmdS": "收藏当前「原句 → 地道版」到个人对照本",
      "keys.esc": "收起悬浮卡 / 退出影子跟打并还原原句",
      "faq.eyebrow": "常见问题",
      "faq.title": "使用前你可能想知道",
      "faq.q1": "首次打开提示“无法验证开发者”或“已损坏”怎么办？",
      "faq.a1":
        "写句子是完全免费开源的社区项目，暂未购买每年 $99 的 Apple 付费公证证书。在终端执行一次 <code>xattr -cr /Applications/SentenceCoach.app</code>（或使用 Homebrew 安装）即可永久放行，代码全部开源在 GitHub 可随时审计。",
      "faq.q2": "一定要授予“辅助功能”权限才能用吗？",
      "faq.a2":
        "不是必须。内置的「实战写作练习板」无需任何系统权限即可完整体验。只有当你希望在 Slack、Chrome、邮件、备忘录等外部软件中跨应用生效时，才需要在系统设置里授权辅助功能。",
      "faq.q3": "在微信里为什么无法直接识别输入框？",
      "faq.a3":
        "微信等部分软件主动屏蔽了 macOS 辅助功能接口。遇到这类应用时，直接按 <code>⌥ + ⇧ + Space</code> 唤起「全局悬浮速写框」，享受完整搭桥、纠偏和跟打后按 <code>⌘ + Return</code> 自动贴回微信。",
      "faq.q4": "8GB 内存的 Mac 能流畅跑本地模型吗？",
      "faq.a4":
        "完全可以。推荐在应用内选择轻量版 <code>Qwen2.5-1.5B</code>（约 1.1 GB），并且写句子默认开启「智能省内存」：闲置 5 分钟或系统内存紧张时会自动释放模型内存至 ~0 MB，平时后台常驻几乎零开销。",
      "footer.guide": "使用指南",
      "footer.note": "为中文母语者打造的本地优先 macOS 英语写作教练"
    },
    en: {
      "page.title": "SentenceCoach — Local-First macOS English Writing Coach",
      "brand.name": "SentenceCoach",
      "nav.demo": "Live Demo",
      "nav.features": "Features",
      "nav.engines": "Local AI",
      "nav.install": "Install",
      "nav.faq": "FAQ",
      "nav.download": "Download",
      "hero.badge": "macOS 14.0+ · 100% Local-First · Free & Open Source (MIT)",
      "hero.title": "Write natural English,<br class=\"br-desktop\" />coached right at your cursor.",
      "hero.subtitle":
        "Not another mindless ghostwriter. SentenceCoach lives quietly in your macOS menu bar, offering real-time <strong>?pinyin word bridging</strong>, <strong>Chinglish collocation fixes</strong>, <strong>native sentence rewrites</strong>, and <strong>shadow typing</strong>—100% on-device with zero accounts or telemetry.",
      "hero.downloadCta": "Download for macOS",
      "common.copy": "Copy",
      "common.copied": "Copied ✓",
      "demo.worksIn": "Works natively in any app input:",
      "demo.app.wechat": "WeChat",
      "demo.app.notes": "Notes",
      "demo.offlineBadge": "Works 100% Offline · Zero Uploads",
      "demo.offlineMini": "Offline",
      "demo.ai.mode": "Work with Codex",
      "demo.mail.send": "Send",
      "demo.wechat.tag": "⌥⇧Space Offline Translate",
      "demo.wechat.send": "Send",
      "demo.tab.bridge": "?pinyin Word Bridge",
      "demo.tab.collocation": "Live Collocation Fix",
      "demo.tab.rewrite": "Rewrite + Shadow Typing",
      "demo.tab.reading": "PDF Lookup + Quick Draft",
      "demo.recognized": "Field Active",
      "demo.replay": "Replay",
      "demo.practiceMode": "Practice Mode",
      "strip.local": "On-device inference, text never leaves Mac",
      "strip.memory": "Auto-unloads model memory after idle",
      "strip.free": "Free & open source (MIT), no subscriptions",
      "strip.compat": "Native SwiftUI, works across your Mac",
      "features.eyebrow": "Core Capabilities",
      "features.title": "Like a native-speaking teammate, without hijacking your keyboard",
      "features.subtitle": "Every cue—from word bridging to sentence review and shadow typing—lives inside one calm, non-activating HUD card right beside your cursor.",
      "feat.1.title": "?pinyin & Mixed-Input Word Bridge",
      "feat.1.desc":
        "Stuck on a word mid-sentence? Type <code>?tuichi</code> or Chinese directly and pause 0.35s for register-labeled idioms (Casual Slack vs. Formal Email) with preposition slots. Press <kbd>Tab</kbd> to insert or type it yourself.",
      "feat.2.title": "Zero-Latency Chinglish Fixes",
      "feat.2.desc":
        "A deterministic local rule engine catches high-frequency traps like <code>look forward to see</code>, <code>some advices</code>, <code>discuss about</code>, and <code>more fast</code> instantly—before any LLM runs.",
      "feat.3.title": "Word-Level Diff + Shadow Typing",
      "feat.3.desc":
        "Finish a sentence or hit <kbd>⌥Space</kbd> for a crisp word-level Diff and native rewrite. Press <kbd>⌘E</kbd> to turn the native version into ghost text and type through it to build real muscle memory.",
      "feat.4.title": "Live Chinese-to-English Preview",
      "feat.4.desc":
        "Keep typing with your Chinese IME uninterrupted. Pause briefly to preview natural English right beside your cursor—insert with <kbd>⌘⌥Return</kbd> or shadow-type it with <kbd>⌘E</kbd>.",
      "feat.5.title": "Selection Reading (PDF-Friendly)",
      "feat.5.desc":
        "Double-click a word or drag-select an English sentence in Preview, Chrome PDF, Acrobat, or Zotero. Automatically cleans broken PDF line wraps & hyphens and explains grammar cleanly in Chinese.",
      "feat.6.title": "Quick Draft Overlay + Weakness Ledger",
      "feat.6.desc":
        "In apps like WeChat that block Accessibility APIs, press <kbd>⌥⇧Space</kbd> to draft with full coaching and <kbd>⌘Return</kbd> to paste back. Track top recurring weak spots and export <kbd>⌘S</kbd> favorites to Markdown.",
      "engines.eyebrow": "Inference & Privacy",
      "engines.title": "Three backends, 100% offline by default",
      "engines.subtitle": "Includes a 4-step onboarding wizard with one-click in-app model downloads and built-in mirror acceleration.",
      "engines.recommended": "Recommended · macOS 14+",
      "engines.optional": "Optional",
      "engines.gguf.title": "Local GGUF (llama.cpp Metal)",
      "engines.gguf.desc":
        "Apple Metal GPU accelerated runtime bundled inside the app. One-click downloads with <strong>Hugging Face / hf-mirror.com</strong> switching, resumable transfers, and SHA verification.",
      "engines.gguf.m1": "Fast Lite: Qwen2.5-1.5B (~1.1 GB, great for 8GB Macs)",
      "engines.gguf.m2": "Primary Pick: Qwen3-4B (~2.5 GB, best quality for 16GB+)",
      "engines.gguf.m3": "Smart Memory: auto-unloads after 5 min idle to ~0 MB",
      "engines.apple.title": "Apple FoundationModels",
      "engines.apple.desc":
        "Uses macOS 26+ built-in on-device Apple Intelligence directly—zero model downloads, instant startup.",
      "engines.openai.title": "OpenAI-Compatible Endpoint",
      "engines.openai.desc":
        "Connect local Ollama, LM Studio, LAN servers, or any OpenAI-compatible API. Only sends the active sentence when explicitly enabled.",
      "privacy.title": "Strict Privacy & Security Boundaries",
      "privacy.desc":
        "Password and secure fields (<code>AXSecureTextField</code>) are unconditionally skipped. Zero analytics, zero telemetry—network calls happen only when you explicitly download models, check updates, or enable a custom endpoint.",
      "install.eyebrow": "Quick Install",
      "install.title": "Up and running on your Mac in 30 seconds",
      "install.subtitle": "Direct DMG download from this server or one-line Homebrew Cask. Try the built-in Practice Board immediately with no permissions required.",
      "install.opt1.badge": "Option 1 · Direct Download",
      "install.opt1.title": "Download SentenceCoach.dmg directly",
      "install.opt1.s1": "Download the latest <code>SentenceCoach.dmg</code> below, open it, and drag <strong>SentenceCoach</strong> into <code>Applications</code>.",
      "install.opt1.s2": "If macOS shows an unverified developer alert on first launch (standard for free ad-hoc signed open-source apps), run this once in Terminal:",
      "install.downloadDmg": "Download SentenceCoach.dmg",
      "install.opt2.badge": "Option 2 · Terminal",
      "install.opt2.title": "Homebrew Cask (No Gatekeeper prompt)",
      "install.opt2.desc": "Prefer managing macOS apps with Homebrew? Install in one step:",
      "install.opt2.upgrade": "Upgrade anytime with: <code>brew upgrade --cask sentencecoach</code>",
      "release.defaultNotes": "Latest stable release with bundled local GGUF runtime, PDF selection reading, and global quick-draft overlay.",
      "release.history": "Archive",
      "keys.eyebrow": "Shortcuts",
      "keys.title": "Stay in flow without touching the mouse",
      "keys.tab": "Adopt top phrase / inline fix / basic sentence fix",
      "keys.shiftTab": "Replace with the native rewrite in one keystroke",
      "keys.cmdE": "Start Shadow Typing to internalize the native sentence",
      "keys.cmdOptEnter": "Replace Chinese draft with live English translation",
      "keys.optSpace": "Trigger sentence review and word-level Diff anytime",
      "keys.optShiftSpace": "Open floating Quick Draft box (WeChat & any app)",
      "keys.cmdS": "Save original → native pair to your personal ledger",
      "keys.esc": "Dismiss card or exit Shadow Typing and restore draft",
      "faq.eyebrow": "FAQ",
      "faq.title": "Good to know before installing",
      "faq.q1": "Why does macOS say the app cannot be verified on first launch?",
      "faq.a1":
        "SentenceCoach is a free, MIT-licensed open-source project without a paid $99/yr Apple Developer notarization certificate yet. Run <code>xattr -cr /Applications/SentenceCoach.app</code> once (or install via Homebrew) to open it cleanly.",
      "faq.q2": "Is Accessibility permission mandatory?",
      "faq.a2":
        "No. The built-in Practice Board works out of the box with zero permissions. Accessibility permission is only needed if you want global coaching inside external apps like Slack, Chrome, Mail, or Notes.",
      "faq.q3": "What about apps like WeChat that block Accessibility APIs?",
      "faq.a3":
        "Press <code>⌥ + ⇧ + Space</code> anywhere to open the floating Quick Draft box with full coaching, then press <code>⌘ + Return</code> to paste your polished English straight back into WeChat.",
      "faq.q4": "Will local models run smoothly on an 8GB Mac?",
      "faq.a4":
        "Yes! Choose the lightweight <code>Qwen2.5-1.5B</code> (~1.1 GB) in Settings. Smart Memory automatically unloads model weights back to ~0 MB after 5 minutes of idle time or under memory pressure.",
      "footer.guide": "User Guide",
      "footer.note": "Local-first macOS English writing coach built for Chinese native speakers"
    }
  };

  let currentLang = (() => {
    const saved = localStorage.getItem("sc_lang");
    if (saved === "zh" || saved === "en") return saved;
    return (navigator.language || "").toLowerCase().startsWith("zh") ? "zh" : "en";
  })();

  let currentTheme = localStorage.getItem("sc_theme") || "auto";
  const SCENES = ["bridge", "collocation", "rewrite", "wechat"];
  const sceneTimers = { bridge: [], collocation: [], rewrite: [], wechat: [] };

  function clearSceneTimers(scene) {
    (sceneTimers[scene] || []).forEach((id) => clearTimeout(id));
    sceneTimers[scene] = [];
  }

  function laterIn(scene, fn, ms) {
    const id = setTimeout(fn, ms);
    sceneTimers[scene].push(id);
    return id;
  }

  function applyTheme(theme) {
    currentTheme = theme;
    document.documentElement.setAttribute("data-theme", theme);
    localStorage.setItem("sc_theme", theme);
  }

  function applyLang(lang) {
    currentLang = lang;
    localStorage.setItem("sc_lang", lang);
    document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
    const dict = I18N[lang];
    document.title = dict["page.title"];
    document.getElementById("lang-label").textContent = lang === "zh" ? "EN" : "中";
    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const key = el.getAttribute("data-i18n");
      if (dict[key] !== undefined) {
        el.innerHTML = dict[key];
      }
    });
    startAllScenes();
  }

  function formatBytes(bytes) {
    if (!bytes || Number.isNaN(bytes)) return "6.1 MB";
    const mb = bytes / (1024 * 1024);
    return `${mb.toFixed(1)} MB`;
  }

  async function hydrateReleaseInfo() {
    try {
      const res = await fetch("/releases/latest.json", { cache: "no-cache" });
      if (!res.ok) return;
      const data = await res.json();
      const ver = data.tag || (data.version ? `v${data.version}` : "v1.0.1");
      const sizeStr = formatBytes(data.size_bytes);
      const dmgUrl = data.dmg_url || "/releases/latest/SentenceCoach.dmg";

      document.querySelectorAll("[data-download-link]").forEach((a) => {
        a.setAttribute("href", dmgUrl);
      });

      const heroVer = document.getElementById("hero-version-pill");
      const instVer = document.getElementById("install-version-tag");
      const relVer = document.getElementById("rel-version");
      const heroSize = document.getElementById("hero-size-meta");
      const relSize = document.getElementById("rel-size");
      const relDate = document.getElementById("rel-date");
      const relNotes = document.getElementById("rel-notes");
      const relSha = document.getElementById("rel-sha");
      const relShaCopy = document.getElementById("rel-sha-copy");
      const heroShaBtn = document.getElementById("hero-sha-btn");
      const heroShaShort = document.getElementById("hero-sha-short");

      if (heroVer) heroVer.textContent = ver;
      if (instVer) instVer.textContent = ver;
      if (relVer) relVer.textContent = ver;
      if (heroSize) heroSize.textContent = `${sizeStr} DMG`;
      if (relSize) relSize.textContent = sizeStr;

      if (relDate && data.published_at) {
        relDate.textContent = data.published_at.slice(0, 10);
      }
      if (relNotes && data.notes) {
        relNotes.removeAttribute("data-i18n");
        relNotes.textContent = data.notes;
      }
      if (data.sha256) {
        if (relSha) relSha.textContent = data.sha256;
        if (relShaCopy) relShaCopy.setAttribute("data-copy", data.sha256);
        if (heroShaBtn) heroShaBtn.setAttribute("data-copy", data.sha256);
        if (heroShaShort) heroShaShort.textContent = `${data.sha256.slice(0, 12)}…`;
      }

      if (Array.isArray(data.history) && data.history.length > 1) {
        const histBox = document.getElementById("release-history");
        const histList = document.getElementById("release-history-list");
        if (histBox && histList) {
          histList.innerHTML = "";
          data.history.forEach((item) => {
            const li = document.createElement("li");
            const a = document.createElement("a");
            a.href = item.dmg_url;
            a.textContent = `${item.tag} (${formatBytes(item.size_bytes)})`;
            li.appendChild(a);
            histList.appendChild(li);
          });
          histBox.hidden = false;
        }
      }
    } catch (_) {
      // Offline / local file preview fallback keeps static defaults.
    }
  }

  function showCardToast(scene, toastEl, text) {
    if (!toastEl) return;
    toastEl.textContent = text;
    toastEl.hidden = false;
    laterIn(scene, () => {
      toastEl.hidden = true;
    }, 2100);
  }

  function typeIn(scene, el, prefixHtml, text, suffixHtml, speed, onDone) {
    let i = 0;
    function step() {
      i += 1;
      const slice = text.slice(0, i);
      el.innerHTML = `${prefixHtml}${slice}${suffixHtml}<span class="typing-caret"></span>`;
      if (i < text.length) {
        laterIn(scene, step, speed + Math.random() * 20);
      } else if (onDone) {
        onDone();
      }
    }
    step();
  }

  function startAllScenes() {
    SCENES.forEach((scene, idx) => {
      clearSceneTimers(scene);
      laterIn(scene, () => playScene(scene), idx * 450);
    });
  }

  function playScene(scene) {
    clearSceneTimers(scene);
    const win = document.querySelector(`.demo-stage-card[data-scene="${scene}"]`);
    if (!win) return;

    const titleEl = win.querySelector("[data-scene-title]");
    const lineEl = win.querySelector("[data-editor-line]");
    const cardEl = win.querySelector("[data-coach-card]");
    const toastEl = win.querySelector("[data-toast]");
    const zh = currentLang === "zh";

    toastEl.hidden = true;
    cardEl.classList.remove("is-visible");
    cardEl.innerHTML = "";

    if (REAL_VIDEOS[scene]) {
      const body = win.querySelector(".stage-card-body");
      if (body) {
        body.innerHTML = `<video src="${REAL_VIDEOS[scene]}" autoplay muted loop playsinline style="width:100%;border-radius:10px;display:block;"></video>`;
      }
      return;
    }

    if (scene === "bridge") {
      if (titleEl) titleEl.textContent = zh ? "Codex / AI 对话输入框" : "Codex / AI Chat Input";
      typeIn(scene, lineEl, "", "Help me ", "", 28, () => {
        typeIn(scene, lineEl, "Help me ", "?youhua", "", 72, () => {
          lineEl.innerHTML = `Help me <span class="token-query">?youhua</span><span class="typing-caret"></span>`;
          laterIn(scene, () => {
            cardEl.innerHTML = `
              <div class="coach-card-head">
                <span class="coach-card-title">💡 ${zh ? "词组搭桥 · 优化 (?youhua)" : "Word Bridge · 优化 (?youhua)"}</span>
                <span class="coach-tag coach-tag-green">${zh ? "离线词典 · 12ms" : "Offline · 12ms"}</span>
              </div>
              <div class="coach-options">
                <button class="coach-opt is-primary" type="button" data-pick="optimize">
                  <div>
                    <span class="coach-opt-main">1. optimize <span style="opacity:.6;font-weight:400">[query / performance]</span></span>
                    <span class="coach-opt-sub">${zh ? "技术提示词与开发场景最常用" : "Standard for engineering prompts"}</span>
                  </div>
                  <span class="coach-tag">${zh ? "技术 / 正式" : "Tech"}</span>
                </button>
                <button class="coach-opt" type="button" data-pick="speed up">
                  <div>
                    <span class="coach-opt-main">2. speed up <span style="opacity:.6;font-weight:400">[startup / build]</span></span>
                    <span class="coach-opt-sub">${zh ? "更偏自然口语与提速表达" : "Casual & action-oriented"}</span>
                  </div>
                  <span class="coach-tag coach-tag-amber">${zh ? "自然口语" : "Natural"}</span>
                </button>
              </div>
              <div class="coach-actions" style="margin-top:8px">
                <button class="coach-btn coach-btn-accent" type="button" data-pick="optimize">${zh ? "Tab 填入首选" : "Tab Insert #1"}</button>
              </div>
            `;
            cardEl.classList.add("is-visible");

            let adopted = false;
            const adopt = (phrase) => {
              if (adopted) return;
              adopted = true;
              clearSceneTimers(scene);
              lineEl.innerHTML = `Help me <span class="token-fixed">${phrase}</span> the startup speed of this app.<span class="typing-caret"></span>`;
              cardEl.classList.remove("is-visible");
              showCardToast(scene, toastEl, zh ? `✓ 已填入 “${phrase}”` : `✓ Inserted “${phrase}”`);
              laterIn(scene, () => playScene(scene), 3000);
            };

            cardEl.querySelectorAll("[data-pick]").forEach((btn) => {
              btn.addEventListener("click", () => adopt(btn.getAttribute("data-pick")));
            });

            laterIn(scene, () => adopt("optimize"), 2600);
          }, 320);
        });
      });
      return;
    }

    if (scene === "collocation") {
      if (titleEl) titleEl.textContent = "Slack · #product-sync";
      typeIn(scene, lineEl, "", "Hi Alex, I look forward to see your demo tomorrow.", "", 26, () => {
        lineEl.innerHTML = `Hi Alex, I <span class="token-error">look forward to see</span> your demo tomorrow.<span class="typing-caret"></span>`;
        laterIn(scene, () => {
          cardEl.innerHTML = `
            <div class="coach-card-head">
              <span class="coach-card-title">⚡ ${zh ? "句中搭配纠偏" : "Inline Collocation Fix"}</span>
              <span class="coach-tag coach-tag-green">${zh ? "离线规则 · 0ms" : "Offline Rule · 0ms"}</span>
            </div>
            <p class="coach-reason">${zh ? "📌 这里的 to 是介词，后面应接动名词 -ing 而非原形。" : "📌 “to” here is a preposition and takes a gerund (-ing)."}</p>
            <div class="coach-diff">
              <span class="diff-del">look forward to see</span> → <span class="diff-ins">look forward to seeing</span>
            </div>
            <div class="coach-actions">
              <button class="coach-btn coach-btn-accent" type="button" data-fix>${zh ? "Tab 一键纠偏" : "Tab Apply Fix"}</button>
            </div>
          `;
          cardEl.classList.add("is-visible");

          let fixed = false;
          const applyFix = () => {
            if (fixed) return;
            fixed = true;
            clearSceneTimers(scene);
            lineEl.innerHTML = `Hi Alex, I <span class="token-fixed">look forward to seeing</span> your demo tomorrow.<span class="typing-caret"></span>`;
            cardEl.classList.remove("is-visible");
            showCardToast(scene, toastEl, zh ? "🟢 Natural! 已记入弱点本" : "🟢 Natural! Logged to ledger");
            laterIn(scene, () => playScene(scene), 3000);
          };

          cardEl.querySelector("[data-fix]")?.addEventListener("click", applyFix);
          laterIn(scene, applyFix, 2700);
        }, 280);
      });
      return;
    }

    if (scene === "rewrite") {
      if (titleEl) titleEl.textContent = zh ? "Mail / Gmail 邮件输入框" : "Mail / Gmail Compose";
      const original = "Can you give me some advices to make it more fast?";
      const nativeSentence = "Could you share some advice on how to speed it up?";

      typeIn(scene, lineEl, "", original, "", 22, () => {
        laterIn(scene, () => {
          cardEl.innerHTML = `
            <div class="coach-card-head">
              <span class="coach-card-title">✨ ${zh ? "句末地道对比" : "Sentence Review"}</span>
              <span class="coach-tag coach-tag-green">${zh ? "离线 · 本地 GGUF" : "Offline · Local GGUF"}</span>
            </div>
            <div class="coach-diff">
              some <span class="diff-del">advices</span> <span class="diff-ins">advice</span> to make it <span class="diff-del">more fast</span> <span class="diff-ins">faster</span>?
            </div>
            <div class="coach-native">
              <small>✨ ${zh ? "母语地道版" : "Native Rewrite"}</small>
              ${nativeSentence}
            </div>
            <div class="coach-actions">
              <button class="coach-btn coach-btn-accent" type="button" data-shadow>⌘E ${zh ? "影子跟打" : "Shadow Type"}</button>
              <button class="coach-btn" type="button" data-native>⇧Tab ${zh ? "替换地道版" : "Apply Native"}</button>
            </div>
          `;
          cardEl.classList.add("is-visible");

          let started = false;
          const runShadow = () => {
            if (started) return;
            started = true;
            clearSceneTimers(scene);
            cardEl.classList.remove("is-visible");
            let idx = 0;
            function nextChar() {
              idx += 1;
              const typed = nativeSentence.slice(0, idx);
              const ghost = nativeSentence.slice(idx);
              lineEl.innerHTML = `<span class="shadow-typed">${typed}</span><span class="typing-caret"></span><span class="shadow-ghost">${ghost}</span>`;
              if (idx < nativeSentence.length) {
                laterIn(scene, nextChar, 42);
              } else {
                lineEl.innerHTML = `<span class="token-fixed">${nativeSentence}</span>`;
                showCardToast(scene, toastEl, zh ? "🎉 影子跟打完成！+1" : "🎉 Shadow typing done! +1");
                laterIn(scene, () => playScene(scene), 2800);
              }
            }
            nextChar();
          };

          const applyNative = () => {
            if (started) return;
            started = true;
            clearSceneTimers(scene);
            lineEl.innerHTML = `<span class="token-fixed">${nativeSentence}</span>`;
            cardEl.classList.remove("is-visible");
            showCardToast(scene, toastEl, zh ? "✨ 已替换为母语地道版" : "✨ Replaced with native");
            laterIn(scene, () => playScene(scene), 2800);
          };

          cardEl.querySelector("[data-shadow]")?.addEventListener("click", runShadow);
          cardEl.querySelector("[data-native]")?.addEventListener("click", applyNative);
          laterIn(scene, runShadow, 2600);
        }, 300);
      });
      return;
    }

    if (scene === "wechat") {
      if (titleEl) titleEl.textContent = zh ? "微信 WeChat 输入框" : "WeChat Input Box";
      const cnDraft = "刚改完最新版，方便帮我看下这个方案吗？";
      const enPreview = "Just finished the latest version—could you take a quick look at this proposal?";

      typeIn(scene, lineEl, "", cnDraft, "", 55, () => {
        laterIn(scene, () => {
          cardEl.innerHTML = `
            <div class="coach-card-head">
              <span class="coach-card-title">🌐 ${zh ? "中文整句实时英译" : "Live Offline Translation"}</span>
              <span class="coach-tag coach-tag-green">${zh ? "离线 · 断网可用" : "Offline · On-Device"}</span>
            </div>
            <div class="coach-native" style="margin-bottom:8px">
              <small>${zh ? "地道英文预览（可直接填入或跟打）" : "Natural English Preview"}</small>
              ${enPreview}
            </div>
            <div class="coach-actions">
              <button class="coach-btn coach-btn-accent" type="button" data-paste>⌘⌥Return ${zh ? "填入译文" : "Insert English"}</button>
            </div>
          `;
          cardEl.classList.add("is-visible");

          let pasted = false;
          const pasteToWeChat = () => {
            if (pasted) return;
            pasted = true;
            clearSceneTimers(scene);
            cardEl.classList.remove("is-visible");
            lineEl.innerHTML = `<span class="token-fixed">${enPreview}</span><span class="typing-caret"></span>`;
            showCardToast(scene, toastEl, zh ? "✓ 已替换为地道英文，直接回车发送" : "✓ Ready to send in WeChat");
            laterIn(scene, () => playScene(scene), 3200);
          };

          cardEl.querySelector("[data-paste]")?.addEventListener("click", pasteToWeChat);
          laterIn(scene, pasteToWeChat, 2700);
        }, 320);
      });
    }
  }

  // Event bindings
  document.addEventListener("DOMContentLoaded", () => {
    applyTheme(currentTheme);
    applyLang(currentLang);
    hydrateReleaseInfo();

    document.getElementById("lang-toggle")?.addEventListener("click", () => {
      applyLang(currentLang === "zh" ? "en" : "zh");
    });

    document.getElementById("theme-toggle")?.addEventListener("click", () => {
      const isDark =
        currentTheme === "dark" ||
        (currentTheme === "auto" && window.matchMedia("(prefers-color-scheme: dark)").matches);
      applyTheme(isDark ? "light" : "dark");
    });

    document.querySelectorAll("[data-replay]").forEach((btn) => {
      btn.addEventListener("click", () => {
        playScene(btn.getAttribute("data-replay"));
      });
    });

    // Copy buttons
    document.querySelectorAll("[data-copy]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const text = btn.getAttribute("data-copy");
        if (!text) return;
        try {
          await navigator.clipboard.writeText(text);
          const tag = btn.querySelector(".copy-tag") || btn;
          const prev = tag.textContent;
          tag.textContent = I18N[currentLang]["common.copied"];
          setTimeout(() => {
            tag.textContent = prev;
          }, 1600);
        } catch (_) {}
      });
    });
  });
})();
