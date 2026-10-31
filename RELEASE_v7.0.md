# 灵动岛 Claude v7.0

> 用量额度 · 翻译卡片 · 刘海里答选择题 · 一键跳回终端 · 状态更准

v6.0 让刘海成了会话入口，v7.0 让它更「知情」：额度还剩多少、Claude 在问你什么、哪个终端在等你，扫一眼刘海就知道，点一下就过去。另外加了一个高频的日常工具——翻译。

> 效果截图见仓库 [README](README.md)。

## 新特性

### 用量额度
新增「用量」组件：5 小时 / 7 天两个额度环，带重置倒计时；5 小时额度用到 90% 时提醒一次。Claude 卡片标题的上下文百分比改用 Claude Code 官方给的实时值，不再按 200k / 1M 推断。

数据来自 statusline 桥：Claude Code 刷新状态栏时会把上下文与额度经 stdin 交给 `statusLine` 命令，但这个位置只有一个（多半已被 claude-hud 之类占着）。v7 装一个透明的桥——先存一份输入，再把同一份输入原样交给你原来的命令，原 statusline 的显示逐字节不变。右键「用量额度」可关，关掉即还原原配置；被别的工具覆盖了，下次启动会自动重新接上。

statusline 只在终端里的交互式 Claude Code 刷新，只用 Claude 桌面版时没有这份数据。所以读数超过 5 分钟没更新时，展开面板会在后台跑一次 `claude -p "/usage"`：由官方客户端自己查额度（和你敲 `/usage` 一样，0 token、不调模型，不读也不碰登录凭据），每 5 分钟至多一次，只在「用量」组件放在面板上时才跑，收起时不会在后台轮询。终端里的 statusline 一刷新，就以那份实时数据为准。

### 翻译卡片
- **Apple 系统翻译秒出**：离线、免费、不上传（macOS 26+；首次需下载语言包，面板里一键下载）
- **一键精翻**：本机 `claude -p`（走 Claude 订阅额度，Haiku 约 5 秒 / Sonnet 更地道；关 hook、不留会话记录），或任意 OpenAI 兼容接口——DeepSeek、智谱 GLM（glm-4-flash 免费）、硅基流动、Kimi、Ollama 本地、自建反代，流式输出，Key 存钥匙串
- **四种入口**：⌥D 划词（任意 App 选中文字）、⌥S 截图 OCR（Vision 本地识别）、⌥A 输入、复制即译（只用本地系统翻译，剪贴板内容不会发给任何大模型）
- 目标语言可切换并记住，原文已是目标语言时自动反向；单词显示系统词典释义；原文 / 译文朗读；点击复制；最近 30 条历史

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
- **组件上限 6 → 8**：v7 组件变多，展开态最多可放 8 个（满 8 个约 1400pt 宽；屏幕放不下时按屏宽收窄）。
- **Claude 精翻报 403 Request not allowed**：从 GUI 启动的 claude 拿不到 shell 里配的代理，国内直连被拒。现在拉起前补上登录 shell 的代理 / `ANTHROPIC_*` / `CLAUDE_*` 变量，取不到用系统代理兜底。
- **中文输入法在翻译框里按回车上屏英文变空行**：SwiftUI TextEditor 刷新时会冲掉输入法正在组的字，换成组字期间不回写的原生输入框。
- **精翻 / 用量偶发把终端版 Claude Code 登出**（报「OAuth session expired and could not be refreshed」）：Claude Code 的登录令牌是一次性轮换的，取消精翻时灵动岛会杀掉正在跑的 claude，若它正好在刷新令牌，新令牌没存下、旧令牌已作废，终端版就被登出。现在取消只丢弃输出、让进程在后台跑完，`/usage` 也不再超时强杀，并且只在展开面板时才跑；登录失效时精翻和用量卡都直接提示「在终端运行 `claude auth login`」。
- **精翻偶发报「没找到 claude 命令」**：只在启动时找一次 claude 并一直记着结果，启动时恰好没找到（比如 Claude Code 正在升级）就会一直报错到重启 App。现在每次使用都确认路径有效，失效或没找到就重新查找。
- **授权每次构建后失效**：`build.sh` 检测到钥匙串里有自签名代码签名证书（「NotchClaude Dev」/「NotchClaudeDev」或 `NOTCH_SIGN_ID`）就用它签名，辅助功能 / 屏幕录制 / 自动化授权跨构建保留；没有证书时退回 ad-hoc 并提示。

## 工程
- hook 版本号只保留一处来源（安装脚本的 `HOOK_VERSION`），App 直接读内置脚本
- 改写 `settings.json` 的内置脚本走同一条串行队列（hook 安装与 statusline 桥并发时实测互相覆盖过）
- hook 写状态文件改为临时文件 + mv，轮询不会读到半截 JSON
- 新增测试目标：hook 状态机、statusline 桥透传 / 还原都在临时 HOME 里跑真脚本；外加选择题解析、额度倒计时、语言检测等单测，以及可选的离屏界面快照
- 拆分 NotchPanelView（Claude 卡片、拖拽容器独立成文件）

## 安装

下载 `NotchClaude.dmg`，打开后将 `NotchClaudeApp.app` 拖入 `Applications`。首次启动会自动升级 Claude Code hook 到 v6、接上 statusline 桥（均为合并式写入，保留其它工具的配置）。

> 需要 macOS 13.0+；翻译的系统秒出需要 macOS 26+。划词需「辅助功能」权限，截图翻译首次会请求「屏幕录制」权限。

## 已知边界

- 用量额度需要订阅账号，用 API Key 时没有额度数据。`/usage` 兜底解析的是给人看的英文输出，Claude Code 改了措辞就会读不到（卡片显示「读不到用量」，不会显示错数），读数最多晚 5 分钟。
- 跳回终端精确到标签页只支持 Terminal / Otty / iTerm2；tmux 里的会话找不到宿主终端时会把常用终端切到前台。
- ⌥D / ⌥S / ⌥A 被注册为全局快捷键后，这三个组合在其它 App 里打不出 ∂ / ß / å，不需要可在翻译设置里关掉。
