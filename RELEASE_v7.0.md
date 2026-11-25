# 灵动岛 Claude v7.0

> 用量额度 · 翻译卡片 · 刘海里答选择题 · 一键跳回终端 · 状态更准

v6.0 让刘海成了会话入口，v7.0 让它更「知情」：额度还剩多少、Claude 在问你什么、哪个终端在等你，扫一眼刘海就知道，点一下就过去。另外加了一个高频的日常工具——翻译。

> 效果截图见仓库 [README](README.md)。

## 新特性

### 用量额度 & 多 AI 状态（Claude Code · Codex · Antigravity）
- **多 AI 状态监控与切换**：状态卡片与收起态支持在 **全部 / Claude / Codex / Antigravity** 之间灵活切换；新增 `install-agent-hooks.sh` 合并式安装 Codex hooks（`~/.codex/hooks.json`，保留 Clawd on Desk 等已有 hook）与 Antigravity hooks（`~/.gemini/config/hooks.json` fail-open 组），外加 Codex rollout JSONL 被动兜底。
- **多 AI 用量额度切换**：「用量」组件支持一键切换 **Claude / Codex / AGY** 三个标签页：
  - **Claude Code**：statusline 透明桥读取 5 小时 / 7 天额度与实时上下文，超 5 分钟未更新时展开面板后台 `claude -p "/usage"` 兜底；5 小时用到 90% 发一次提醒。
  - **Codex**：优先被动解析 `~/.codex/sessions/**/rollout-*.jsonl` 里的 `rate_limits`（零凭据、零额外请求），支持手动刷新或开启在线刷新读取 `chatgpt.com/backend-api/wham/usage`。
  - **Antigravity**：优先读取 `agy` CLI statusLine 桥（`~/.gemini/antigravity-cli/settings.json`），无 CLI 推送时自动按需通过本机只读桌面凭据同步 Antigravity 桌面版 `Gemini 5h / 周` 与 Google 订阅内 `Claude 5h / 周` 配额（支持 Gemini / Claude 池切换及桌面同步开关）。

### 生词本 & 与翻译卡片联动（合并自「单词复习」）
- **新增「生词本」组件卡片**：展示待背数、死磕区火焰数，中间内置**原位翻面快背卡**（点一下翻中文+播真人发音），底部直达录词 / 刘海闪卡 / 形近词 PK / 独立词库工作台；零迁移复用本机已有词库与音频缓存。
- **`⌥Space` 极速录词**：全局快捷键呼出，输入实时还原原型、重逢琥珀预警（`这是你第 N 次栽在它手里`）、同根派生一键收编、词典前缀候选、Tab 笔记（支持一键填入最近翻译语境）、`⌘R` 真人发音、Enter 秒存收回；空输入时展示近期顽固词列表。
- **居中浮窗 / 刘海内即时动画切换**：极速录词、翻译卡片、会话管理默认以 Spotlight 式**屏幕居中浮窗**弹出（不抢 App 激活、点窗外或 Esc 关闭并归还焦点），顶栏按钮或右键菜单「居中浮窗」点完立刻在居中浮窗与刘海内之间平滑过渡切换（并保留当前输入内容）。
- **翻译 ↔ 生词本深度联动**：翻译卡查词命中词典时右上角可 `⌘S` 一键收词，已在生词本的词自动亮出琥珀重逢条并支持一键记重逢；同根派生升级为可点胶囊（点击查词 / 点 `+` 直接收编）；英文单词朗读升级为有道真人美/英音 MP3 缓存。
- **刘海碎片复习 + 独立词库工作台**：刘海内可直接刷闪卡（`Space`/`1-4`/`R`/`⌘Z` 撤销）与形近词 PK（内置 237 对形近题库 + 差异字母高亮）；完整工作台（30 天热力图、记忆漏斗、遮挡速刷表与 Markdown 导出、JSON/SQLite 备份恢复、CSV/Anki 导入导出）按需在独立窗口打开。

### 翻译卡片
- **Apple 系统翻译秒出**：离线、免费、不上传（macOS 26+；首次需下载语言包，面板里自动准备并可一键下载）
- **内置离线词典（ECDICT 17k 词）**：单个英文词译中文优先查内置 SQLite 词典（音标 / 词性胶囊 / 多义项 / 同根派生 / 词形还原，如 `enacted → enact`、`compromising → compromise`，毫秒级出结果且跳过机器翻译语言包弹窗）；未收录时自动用有道在线补全并缓存、系统词典兜底
- **一键精翻**：本机 `claude -p`（走 Claude 订阅额度，Haiku 约 5 秒 / Sonnet 更地道；关 hook、不留会话记录），或任意 OpenAI 兼容接口——DeepSeek、智谱 GLM（glm-4-flash 免费）、硅基流动、Kimi、Ollama 本地、自建反代，流式输出，Key 存钥匙串
- **四种入口**：⌥D 划词（任意 App 选中文字）、⌥S 截图 OCR（Vision 本地识别）、⌥A 输入、复制即译（只用本地系统翻译，剪贴板内容不会发给任何大模型）
- 目标语言可切换并记住，原文已是目标语言时自动反向；原文 / 译文 / 单词朗读；点击复制；最近 30 条历史

### 刘海里答选择题
Claude 调用 AskUserQuestion 时，展开面板直接变成题目 + 选项卡片：多题逐题作答、多选打勾确认，答案经 PermissionRequest hook 的 `updatedInput.answers` 回传。想选「其它」或补充说明，点「去终端回答」交还终端并把那个终端切到前台。在终端先答了，刘海自动撤卡。

### 一键跳回终端
点 Claude 卡片里的会话、或点任务完成 / 需授权的系统通知，直接切到那个会话所在的终端：Terminal / Otty / iTerm2 按 tty 精确选中标签页，Ghostty / kitty / WezTerm / VS Code / Claude 桌面版等切到对应 App。

### 状态更准（hook v6）
- 新增「压缩中」（PreCompact / PostCompact）与「等你回答」（AskUserQuestion / 计划确认 / MCP 表单）两个状态
- 工具事件匹配全部工具：Grep / Glob / MCP（显示 server · tool）/ Skill / TodoWrite 期间也能看到在做什么
- 子代理并行数（SubagentStart / SubagentStop，每个子代理一个标记文件，并行启停无竞态）
- API 错误由 StopFailure 直接给出类型（限流 / 计费 / 过载 / 认证…），紧跟的 Stop 不会把它覆盖成「完成」
- 普通工具失败（命令非零退出）不再误报「出错」并弹通知；Esc 打断立即回空闲（工具中打断看 `is_interrupt`，思考中打断看 transcript 末尾的打断标记）
- 与 Claude 在干什么无关的通知（登录成功、computer use 进出等）不再改状态

## 修复

### 压缩上下文后一直显示 Thinking（Issue #1）
旧 hook 把 SessionStart 一律写成 thinking，而 SessionStart 在新开会话、`/clear`、`/compact` 之后都会触发——于是这三种情况刘海都会一直显示 Thinking，直到下一轮对话或 30 分钟过期。现在新开 / 清空 / 手动压缩后回到空闲；自动压缩发生在回合中途，压完继续显示干活。

### 打开会话后面板不收起
在会话组件或会话管理里点「打开」，终端起来后面板自动收起（留 0.45 秒「已打开」反馈），不用再手动点 ✗。收起动画落定后才退出会话管理模式，避免窗口改宽和收起形变同帧发生。

### 无刘海屏幕上探出行重复
外接显示器 / 无刘海机型开「贴顶显示」时，主行文字本来就看得见，探出行却又重复显示一遍。现在按面板所在屏幕的顶部安全区判断有无刘海：无刘海时不再探出文字行，只在有「始终允许」建议时探出按钮行，✓ / ✗ 与主行对齐。

### 面板周期性卡顿 / 卡死
音乐、端口监控、Docker、Git 几个组件原来在主线程同步跑 AppleScript / lsof / `docker ps` / git：端口监控每 5 秒连跑 6 次 lsof，Docker 守护进程没开时 `docker ps` 会卡好几秒；遇到系统弹「允许控制 Spotify」的授权框时，主线程一直等 Apple Event 回应，整个面板冻住。现在全部改为后台执行（AppleScript 另加 2 秒超时），并且只有放在面板上的组件才会轮询。

### 再次打开 App 弹出空白「Settings」窗口
入口从 SwiftUI `App`（只有一个空的 Settings 场景）改为纯 AppKit，再次打开 App 时什么都不弹。

### 其它
- **组件上限 6 → 9**：v7 组件变多，展开态最多可放 9 个（满 9 个约 1570pt 宽，8–9 格时自动收紧卡片间距；屏幕放不下时按屏宽等比收窄）。
- **会话管理与翻译模式独立拉高 + 弹簧形变**：普通组件面板维持 188pt 高度；翻译模式调整为更紧凑的 760×260（单字词典不空洞、长句也能多展几行），会话管理调整为 860×340（列表一次看更多会话）；窗口常驻最大包络尺寸，模式切换全程在 SwiftUI 内部做宽高弹簧形变 + 交叉淡化，不再用 `NSWindow.setFrame` 动画，过渡顺滑且彻底避免约束重入崩溃。
- **Claude 精翻报 403 Request not allowed**：从 GUI 启动的 claude 拿不到 shell 里配的代理，国内直连被拒。现在拉起前补上登录 shell 的代理 / `ANTHROPIC_*` / `CLAUDE_*` 变量，取不到用系统代理兜底。
- **中文输入法在翻译框里按回车上屏英文变空行**：SwiftUI TextEditor 刷新时会冲掉输入法正在组的字，换成组字期间不回写的原生输入框。
- **精翻 / 用量偶发把终端版 Claude Code 登出**（报「OAuth session expired and could not be refreshed」）：Claude Code 的登录令牌是一次性轮换的，取消精翻时灵动岛会杀掉正在跑的 claude，若它正好在刷新令牌，新令牌没存下、旧令牌已作废，终端版就被登出。现在取消只丢弃输出、让进程在后台跑完，`/usage` 也不再超时强杀，并且只在展开面板时才跑；登录失效时精翻和用量卡都直接提示「在终端运行 `claude auth login`」。
- **精翻偶发报「没找到 claude 命令」**：只在启动时找一次 claude 并一直记着结果，启动时恰好没找到（比如 Claude Code 正在升级）就会一直报错到重启 App。现在每次使用都确认路径有效，失效或没找到就重新查找。
- **明明下载过语言包，还提示要下载**：系统语言包按语言对安装，装了「英文 ↔ 简体」不等于装了「日语 → 简体」，旧提示又不说缺的是哪一对。现在提示会写明语言对；繁体原文没有专用语言包时借用简体语言包（实测可用，夹一个繁体字的简体中文也不再报错）；下载失败时明确告知并给出手动下载的位置，不再无声地弹回同一条提示。
- **授权每次构建后失效**：`build.sh` 检测到钥匙串里有自签名代码签名证书（「NotchClaude Dev」/「NotchClaudeDev」或 `NOTCH_SIGN_ID`）就用它签名，辅助功能 / 屏幕录制 / 自动化授权跨构建保留；没有证书时退回 ad-hoc 并提示。

## 工程
- hook 版本号只保留一处来源（安装脚本的 `HOOK_VERSION`），App 直接读内置脚本
- 改写 `settings.json` 的内置脚本走同一条串行队列（hook 安装与 statusline 桥并发时实测互相覆盖过）
- hook 写状态文件改为临时文件 + mv，轮询不会读到半截 JSON
- 新增测试目标：hook 状态机、statusline 桥透传 / 还原都在临时 HOME 里跑真脚本；外加选择题解析、额度倒计时、语言检测等单测，以及可选的离屏界面快照
- 拆分 NotchPanelView（Claude 卡片、拖拽容器独立成文件）

## 安装

下载 `NotchClaude.dmg`，打开后将 `NotchClaudeApp.app` 拖入 `Applications`。首次启动会自动升级 Claude Code hook 到 v6、接上 statusline 桥（均为合并式写入，保留其它工具的配置）。

> 需要 macOS 14.0+；翻译的系统秒出需要 macOS 26+。划词需「辅助功能」权限，截图翻译首次会请求「屏幕录制」权限。

## 已知边界

- 用量额度需要订阅账号，用 API Key 时没有额度数据。`/usage` 兜底解析的是给人看的英文输出，Claude Code 改了措辞就会读不到（卡片显示「读不到用量」，不会显示错数），读数最多晚 5 分钟。
- 跳回终端精确到标签页只支持 Terminal / Otty / iTerm2；tmux 里的会话找不到宿主终端时会把常用终端切到前台。
- ⌥D / ⌥S / ⌥A 被注册为全局快捷键后，这三个组合在其它 App 里打不出 ∂ / ß / å，不需要可在翻译设置里关掉。
