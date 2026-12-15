# 灵动岛 Claude v7.0

> 多 AI 状态与剩余额度（Claude · Codex · Antigravity） · 居中浮窗 / 刘海双形态 · 翻译卡片 & 离线词典 · 生词本 & 自适应形近词 PK · 刘海答选择题 · 一键跳回终端

v6.0 让刘海成了会话入口，v7.0 把它升级成全天候的 **AI 驾驶舱 + 轻量化翻译与生词本工作流**：三家 AI 的状态、精确上下文与剩余额度扫一眼就清楚；翻译、会话管理、极速录词默认屏幕居中浮窗弹出，也能一键动画切回刘海内。

![展开态总览](https://raw.githubusercontent.com/CuO-kokomi/notch-claude-app/main/record/v7-panel.png)

## 新特性

### 多 AI 状态 & 剩余额度（Claude Code · Codex · Antigravity）
- **多 AI 状态监控与官方图标筛选**：状态卡片底部使用 Claude / OpenAI Codex / Antigravity 品牌图标一键筛选 **全部 / Claude / Codex / AGY**；多会话列表支持悬停实时预览该会话的上下文占比。
- **按会话精准上下文**：统一按会话实时读取 transcript（带文件 `mtime` 缓存，未变更零磁盘读取）——Antigravity 桌面版按 Gemini 512K（`524,288`，超水位自动升 1M）计算，Codex 仅取 `last_token_usage` 不回退跨轮累计 token，彻底杜绝跨会话与过期 statusline 串台。
- **剩余额度百分比环**：「额度」组件圆环与数字统一展示**剩余百分比**（满额 100% 随消耗递减，剩余 ≤30% 变黄、≤10% 变红，悬停可看剩余与已用对照）；套餐等级（`Pro` / `Plus` / `Ultra`）归入卡片标题避免挤占上下文行。支持一键切换三家平台：
  - **Claude Code**：statusline 透明桥读取 5 小时 / 7 天剩余额度与官方实时上下文（原 `statusLine` 命令逐字节透传）；超过 5 分钟未更新时展开面板后台跑 `claude -p "/usage"` 兜底（0 token、不调模型）；5 小时额度仅剩 ≤10% 时发系统通知提醒。
  - **Codex**：优先被动解析 `~/.codex/sessions/**/rollout-*.jsonl` 配额（零凭据、零请求），支持按需手动刷新或开启在线刷新读取 `chatgpt.com/backend-api/wham/usage`。
  - **Antigravity**：优先读取 `agy` CLI statusLine，无 CLI 推送时自动按需通过本机只读桌面凭据同步桌面版配额，并支持在 Google 订阅内的 **Gemini 5h / 周** 与 **Claude 5h / 周** 双额度池间自由切换。
- **合并式多 Agent Hook 安装**：新增 `install-agent-hooks.sh` 随 App 启动自动检测安装/升级 Codex（`~/.codex/hooks.json`）与 Antigravity（`~/.gemini/config/hooks.json`）hooks，保留 Clawd on Desk 等已有工具配置。

### 居中浮窗 + 刘海双形态（支持原生拖移）
- **重度功能默认屏幕居中浮窗**：翻译卡片、会话管理、`⌥Space` 极速录词默认以 Spotlight 式居中浮窗弹出（不抢前台激活、Esc / 点窗外收起并还回焦点）。
- **原生拖移 & 即时形态切换**：支持顶部拖手自由拖动挪位、按功能记忆位置、双击顶部平滑回正；点击顶栏「居中浮窗 / 刘海内」按钮或右键菜单开关，立即平滑动画切换形态并保留当前输入草稿。

### 生词本 & 与翻译卡片深度联动
- **新增「生词本」卡片**：展示今日待背与死磕区计数，内置**原位翻面快背卡**（点一下翻中文并播有道真人美/英音），底部直达录词 / 闪卡 / 形近词 PK / 独立词库工作台。
- **`⌥Space` 极速录词**：全局快捷键呼出，输入自动还原词形原型、重逢琥珀预警（`这是你第 N 次栽在它手里`）、同根派生家族一键收编、1.7 万词典前缀联想、Tab 笔记（支持一键填入最近翻译语境）、`⌘R` 真人发音、Enter 秒存收回。
- **自适应形近词 PK（4 梯队引擎）**：结合 237 组经典形近对与 1.7 万离线词典动态双胞胎（过滤词形变化与近义词），支持 `智能 / 生词本 / 精选库` 三档切换；错题与死磕词优先、熟题自动冷却、答错自动回炉，答题后支持一键 `+ 收编` 干扰词。
- **SF Rounded 圆润体 & 独立工作台**：默认切换为 **SF Rounded 圆润体**；独立工作台（30 天热力图、记忆漏斗、遮挡速刷表、JSON/SQLite 备份、CSV/Anki 导入导出）设置页支持实时切换 **圆润体 / 无衬线 / Avenir / 等宽体 / 衬线体** 5 种单词字体并即时预览。

| 翻译浮窗（离线词典 + 派生 + 收词） | `⌥Space` 极速录词（重逢预警 + SF Rounded） |
|------------------------------------|-------------------------------------------|
| ![翻译浮窗](https://raw.githubusercontent.com/CuO-kokomi/notch-claude-app/main/record/v7-translate.png) | ![极速录词](https://raw.githubusercontent.com/CuO-kokomi/notch-claude-app/main/record/v7-vocab-capture.png) |

| 刘海内自适应形近词 PK | 刘海内直接答 Claude 选择题 |
|-----------------------|---------------------------|
| ![形近词 PK](https://raw.githubusercontent.com/CuO-kokomi/notch-claude-app/main/record/v7-vocab-pk.png) | ![刘海答选择题](https://raw.githubusercontent.com/CuO-kokomi/notch-claude-app/main/record/v7-question.png) |

### 翻译卡片
- **Apple 系统翻译秒出**：离线、免费、不上传（macOS 26+；首次自动准备语言包并支持一键下载）。
- **内置离线词典（ECDICT 17k 词）**：单个英文词译中文毫秒级返回音标 / 词性胶囊 / 多义项 / 同根派生 / 词形还原（`enacted → enact`），未收录自动用有道补全并缓存；命中后可 `⌘S` 一键收词、已有生词亮出重逢条、派生词胶囊可点查或 `+` 收编。
- **一键精翻**：本机 `claude -p` 走订阅额度，或任意 OpenAI 兼容接口（DeepSeek / 智谱 GLM / 硅基流动 / Kimi / Ollama / 自建反代，流式输出，Key 存钥匙串）。
- **四种入口**：`⌥D` 划词、`⌥S` 截图 OCR、`⌥A` 输入、复制即译（只用本地系统翻译，剪贴板不外发）；目标语言可切换并记住，朗读 / 点击复制 / 最近 30 条历史。

### 刘海里答选择题 & 一键跳回终端 & Hook v6
- **刘海里答选择题**：Claude 调用 `AskUserQuestion` 时，展开面板直接变为题目 + 选项卡片，支持多题逐题作答、多选打勾确认，答案经 PermissionRequest hook 的 `updatedInput.answers` 回传；想补充说明点「去终端回答」自动切回对应终端。
- **一键跳回终端**：点状态卡片里的会话或点系统通知，直接切到该会话所在的终端标签页（Terminal / Otty / iTerm2 按 tty 精确选中标签页，Ghostty / kitty / WezTerm / VS Code / 桌面版切到对应 App）。
- **状态更准（hook v6）**：新增「压缩中」「等你回答」状态；匹配全部工具（Grep / Glob / MCP / Skill…）；子代理并行数；API 错误由 `StopFailure` 直接给出原因；普通工具失败不再误报出错，Esc 打断立即回空闲。

## 修复与体验打磨

- **压缩上下文后一直显示 Thinking（Issue #1）**：新开 / `/clear` / 手动 `/compact` 回空闲，仅回合中途自动压缩保持干活状态。
- **组件上限 6 → 9 & 分场景紧凑尺寸**：满 9 组件自动收紧卡片间距；刘海形近词 PK 紧凑至 `760×258` 消除底部留白，额度卡片锁定三端等高消除切换跳动，套餐标移入标题彻底解决上下文省略。
- **精翻 / 用量偶发把终端版 Claude Code 登出**：取消不再强杀正在刷新令牌的 `claude` 进程，避免 OAuth 一次性轮换令牌失效。
- **面板周期性卡顿 / 卡死**：音乐、端口、Docker、Git 的 AppleScript / CLI 调用全部移出主线程且按需轮询。
- **其它**：修复打开会话后面板不收起、无刘海屏探出行重复、再次打开 App 弹空白 Settings 窗口、GUI 启动 `claude` 403 缺代理、翻译框中文输入法回车变空行、语言包提示不明与繁体借用简体包。

## 安装

下载下方 `NotchClaude.dmg`，打开后将 `NotchClaudeApp.app` 拖入 `Applications`。首次启动会自动安装 / 升级 Claude Code、Codex 与 Antigravity hooks（合并式写入，保留其它工具配置）。

> 需要 **macOS 14.0+**；Apple 离线系统翻译需要 macOS 26+。划词需「辅助功能」权限，截图翻译首次会请求「屏幕录制」权限。

## 已知边界

- 额度监控需要对应平台订阅账号；Claude `/usage` 兜底依赖 CLI 文本格式，若上游文案变更会显示「读不到额度」而非误报错误数字。
- 跳回终端精确到标签页支持 Terminal / Otty / iTerm2；tmux 会话找不到宿主终端时切回常用终端。
- `⌥D` / `⌥S` / `⌥A` / `⌥Space` 注册为全局快捷键，如与其他 App 冲突可在对应设置里关闭。
