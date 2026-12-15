# 灵动岛 Claude

一个为 MacBook Notch 设计的 AI 状态与效率悬浮面板：收起时贴合刘海显示实时状态，鼠标悬停展开为可自由组合的模块化面板（支持 **Claude Code / Codex / Antigravity**），重度功能支持屏幕居中浮窗与刘海内双形态无缝切换。

## 效果

| 收起态 | 展开态（v7.0） |
|--------|----------------|
| ![收起](record/1.png) | ![展开](record/v7-panel.png) |

- **收起态**：贴合屏幕顶部 notch，显示 AI 实时状态（支持 Claude / Codex / Antigravity）+ 计时器进度
- **展开态**：鼠标悬停展开，显示用户自选的 **2–9 个组件**，支持拖拽排序与语义色高亮

## v7.0 新特性

### 1. 多 AI 状态 & 剩余额度（Claude Code · Codex · Antigravity）
- **多 AI 状态与精准上下文**：状态卡片底部采用官方品牌图标一键筛选 **全部 / Claude / Codex / Antigravity**；多会话列表支持悬停实时预览该会话的上下文占比。上下文统一按会话实时解析 transcript（Antigravity Gemini 512K 窗口、Claude 200k/1M、Codex `last_token_usage`），彻底杜绝跨会话或过期读数串台。
- **剩余额度环**：「额度」组件改为直观的**剩余百分比圆环**（满额 100% 随消耗递减，≤30% 变黄、≤10% 变红，悬停显示剩余与已用对照），套餐等级（`Pro` / `Plus` / `Ultra`）归入卡片标题避免挤占上下文行。一键切换三家平台：
  - **Claude Code**：statusline 透明桥读取 5 小时 / 7 天剩余额度与官方实时上下文，原 `statusLine` 命令（如 claude-hud）逐字节透传；无终端推送超过 5 分钟时展开面板后台跑 `claude -p "/usage"` 兜底（0 token、不调模型）；5 小时额度仅剩 ≤10% 时发一次系统提醒。
  - **Codex**：被动解析 `~/.codex/sessions/**/rollout-*.jsonl` 配额（零凭据、零请求），支持按需手动刷新或开启在线刷新读取 `wham/usage`。
  - **Antigravity**：优先读取 `agy` CLI statusLine，无 CLI 推送时自动按需通过本机只读桌面凭据同步 Antigravity 桌面版配额，并支持在 Google 订阅内的 **Gemini 5h / 周** 与 **Claude 5h / 周** 双额度池间切换。
- **自动合并式 Hook 安装**：启动时自动检测并升级 Claude Code（hook v6）、Codex（`~/.codex/hooks.json`）与 Antigravity（`~/.gemini/config/hooks.json`）hook，合并写入不覆盖 Clawd on Desk 等已有工具配置。

### 2. 居中浮窗 + 刘海双形态（支持原生拖移）
- **重度交互默认居中浮窗**：翻译卡片、会话管理、`⌥Space` 极速录词默认以 Spotlight 式**屏幕居中浮窗**弹出（不抢前台 App 激活，Esc / 点窗外收起并还回焦点），支持顶部拖手原生拖动挪位、按功能记忆位置、双击顶部平滑回正。
- **即时动画切换**：点击顶栏「居中浮窗 / 刘海内」按钮或右键菜单开关，立刻在居中浮窗与刘海内之间平滑过渡切换，同时保留当前输入框草稿。

### 3. 生词本 & 与翻译卡片深度联动
- **生词本卡片**：展示今日待背与死磕区计数，内置**原位翻面快背卡**（点一下翻中文并播有道真人美/英音），底部直达录词、刘海闪卡、形近词 PK 与独立词库工作台。
- **`⌥Space` 极速录词**：输入实时词形还原（如 `compromising → compromise`）、重逢琥珀预警（`这是你第 N 次栽在它手里`）、同根派生家族一键收编、1.7 万词典前缀联想、Tab 笔记（支持一键填入最近翻译语境）、`⌘R` 真人发音、Enter 秒存收回。
- **自适应形近词 PK（4 梯队引擎）**：融合 237 组精选形近对与 1.7 万离线词典动态双胞胎（自动过滤词形变化与近义词），支持 `智能 / 生词本 / 精选库` 三档切换；优先抽死磕词与错题回炉、熟题按间隔冷却，答题后可一键 `+ 收编` 干扰词。
- **SF Rounded 圆润体 & 独立工作台**：全模块默认采用 **SF Rounded 圆润体**，独立词库工作台（30 天热力图、记忆漏斗、遮挡速刷表、JSON/SQLite 备份、CSV/Anki 导入导出）设置页支持在 **圆润体 / 无衬线 / Avenir / 等宽体 / 衬线体** 之间实时切换并预览。

### 4. 翻译卡片
- **Apple 系统翻译秒出 + 内置离线词典**：系统翻译离线零成本（macOS 26+）；单个英文词优先查内置 SQLite 词典（ECDICT 17k 词：音标 / 词性胶囊 / 多义项 / 同根派生 / 词形还原，毫秒出结果），未收录自动用有道补全并缓存。
- **一键精翻 & 与生词本联动**：本机 `claude -p` 走订阅额度，或任意 OpenAI 兼容接口（DeepSeek / 智谱 GLM / 硅基流动 / Kimi / Ollama / 自建反代，流式输出，Key 存钥匙串）；查词命中后可 `⌘S` 一键收词、已有生词亮出重逢提示、派生词胶囊可点击查词或 `+` 收编。
- **四种入口**：`⌥D` 划词、`⌥S` 截图 OCR（Vision 本地识别）、`⌥A` 输入、复制即译（只走本地系统翻译，剪贴板不外发）；目标语言可切换并记住，朗读 / 点击复制 / 最近 30 条历史。

### 5. 刘海里答选择题 & 一键跳回终端 & 状态更准
- **刘海里答选择题**：Claude 调用 `AskUserQuestion` 时，展开面板直接变为题目 + 选项卡片，支持多题逐题作答、多选确认，答案经 hook 回传；想补充说明点「去终端回答」自动切到对应终端。
- **一键跳回终端**：点状态卡片里的会话或点系统通知，直接切回该会话所在的终端标签页（Terminal / Otty / iTerm2 按 tty 精确到标签，其余终端与桌面版切到 App）。
- **状态更准（hook v6）**：新增「压缩中」「等你回答」状态；覆盖全部工具（Grep / Glob / MCP / Skill…）；子代理并行数；API 错误由 `StopFailure` 直接给出原因；普通工具失败不再误报出错，Esc 打断立即回空闲。

### v7.0 效果预览

| 翻译浮窗（离线词典 + 派生 + 收词） | `⌥Space` 极速录词（重逢预警 + SF Rounded） |
|------------------------------------|-------------------------------------------|
| ![翻译浮窗](record/v7-translate.png) | ![极速录词](record/v7-vocab-capture.png) |

| 刘海内自适应形近词 PK | 刘海内直接答 Claude 选择题 |
|-----------------------|---------------------------|
| ![形近词 PK](record/v7-vocab-pk.png) | ![刘海答选择题](record/v7-question.png) |

### v7.0 主要修复

- **压缩上下文后一直显示 Thinking / 新开会话就显示 Thinking**（[Issue #1](../../issues/1)）：新开 / `/clear` / 手动 `/compact` 后回空闲，仅回合中途自动压缩保持干活状态
- **打开会话后面板不收起**：在会话组件或会话管理点「打开」后自动平滑收起
- **无刘海屏幕上探出行重复**：按顶部安全区判断有无刘海，无刘海屏不再重复探出文字行
- **面板周期性卡顿 / 卡死**：音乐、端口、Docker、Git 的 AppleScript / CLI 调用移出主线程，仅面板上已启用的组件才轮询
- **精翻 / 用量偶发把终端版 Claude Code 登出**：取消任务不再强杀正在刷新令牌的 `claude` 进程，避免 OAuth 轮换令牌失效
- **其它**：修复再次打开 App 弹空白 Settings 窗口、GUI 启动 `claude` 403 缺代理环境、翻译框中文输入法回车变空行、切换 AGY 额度时卡片高度跳动、以及 `AGY` / `Codex` 套餐标挤占导致上下文省略

## v6.0 新特性

- **会话管理（ccsm 集成）**：「会话」组件显示最近会话，一键在新终端 `claude --resume`；进入完整会话管理模式按项目分组浏览、Spotlight 式键盘搜索 + 全文搜索（支持 ripgrep）、持久化「跳过权限」选项，支持 Terminal / Otty / iTerm2 / Ghostty / kitty / Alacritty / WezTerm
- **项目色 & 全组件语义色**：路径哈希生成稳定项目强调色；每个组件保留专属语义色
- **修复**：终端先回答权限后刘海自动撤卡；CPU 改为双采样差值；内存口径对齐活动监视器；网速排除 TUN 隧道双计并修正 32 位回绕

| 会话组件 | 会话管理模式（项目分组 + 搜索） |
|----------|--------------------------------|
| ![会话组件](record/v6-widget.png) | ![会话管理](record/v6-manager.png) |

## v5.0 新特性

- **刘海直接批准权限**：收起态左右变为 ✓ / ✗，展开态支持「允许 / 始终允许 / 拒绝」；App 未运行时自动回退终端确认
- **多会话并行追踪**：每会话独立状态文件，收起态显示 `×N` 角标，按需授权 > 出错 > 运行中优先级聚合
- **原生玻璃质感 & 弹性展开动画**：macOS 暗色振动玻璃（右键可切厚 / 薄两档）+ 纯 SwiftUI 弹簧形变
- **完成摘要、上下文水位与贴顶探出提醒**

| 权限审批（收起态） | 多会话列表 | 结果摘要 + 上下文 |
|--------------------|------------|-------------------|
| ![权限审批](record/image-20260623190426246.png)![权限审批2](record/image-20260623191316445.png) | ![多会话](record/image-20260623190654645.png) | ![结果摘要](record/image-20260623190911859.png) |

## v4.0 & v3.0 亮点

- **细化状态与走开即用**：显示当前工具与目标 + 实时耗时，任务交回触发系统通知 + 绿光完成动画；自动检测安装/升级 hook；右键「关于灵动岛」一键检查更新
- **模块化组件系统**：自由组合拖拽排序、窗口宽度自适应、左下角锁定模式

| 细化状态（运行中） | 完成动画（绿光 + 双勾） | 关于 & 检查更新 |
|--------------------|------------------------|-----------------|
| ![细化状态](record/v4-status.png) | ![完成动画](record/v4-complete.png) | ![关于更新](record/v4-about.png) |

## 组件列表（共 18 个，最多同时展示 9 个）

| 组件 | 功能 |
|------|------|
| AI 状态 | Claude Code / Codex / Antigravity 运行状态实时监控、图标筛选与悬停看单会话上下文 |
| 额度 | Claude / Codex / Antigravity 剩余额度环自由切换 + 重置倒计时 + 套餐等级 + 当前会话上下文 |
| 会话 | 最近 Claude Code 会话一键恢复，入口进完整会话管理（支持居中浮窗 / 刘海内切换） |
| 翻译 | 离线系统秒出 + 1.7 万词典 + 一键精翻（`⌥D` 划词 / `⌥S` 截图 / `⌥A` 输入 / 复制即译），联动收词 |
| 生词本 | 待背与死磕区计数、原位翻面快背、`⌥Space` 极速录词、刘海闪卡 / 自适应形近词 PK、独立词库工作台 |
| 日历 | 当月月历，今天高亮 |
| 计时器 | 正计时 / 倒计时，快捷预设，分秒独立调节 |
| 系统监控 | CPU、内存（对齐活动监视器）、物理网卡上传 / 下载网速 |
| 天气 | 当前温度、天气状况、所在城市（中文） |
| 电池 | 电量百分比、充电状态、剩余时间 |
| 音乐 | 当前曲目、播放控制（Spotify / Apple Music） |
| Git | 当前分支、未提交数、最近 commit，可切换仓库 |
| 端口监控 | 本地常用端口活跃状态 |
| Docker | 容器运行状态 |
| 剪贴板 | 最近 5 条复制记录，点击重新复制 |
| 番茄钟 | 25 分钟专注 + 休息循环 |
| 音量 | 系统音量滑块，点击图标静音 |
| 快捷启动 | 一键打开终端 / 浏览器 / Finder / 活动监视器 |

## 安装

### 方式一：DMG 安装（推荐）

从 [Releases](../../releases) 下载 `NotchClaude.dmg`，打开后将 `NotchClaudeApp.app` 拖入 `Applications` 即可。首次启动 App 会自动配置 / 升级 Claude Code、Codex 与 Antigravity hooks（合并式写入，不影响 Clawd on Desk 等其它工具的 hook），无需手动运行脚本。

### 方式二：从源码构建

```sh
git clone https://github.com/CuO-kokomi/notch-claude-app.git
cd notch-claude-app
chmod +x build.sh && ./build.sh
# 将生成的 NotchClaudeApp.app 拖入 /Applications
```

> 自己反复构建时，建议在「钥匙串访问 → 证书助理 → 创建证书」建一张名为 `NotchClaude Dev`（或 `NotchClaudeDev`）的自签名「代码签名」证书，`build.sh` 会自动用它签名；否则每次构建后辅助功能 / 屏幕录制授权都要重新给。

运行测试（hook 状态机 / statusline 桥都在临时 HOME 里跑，不碰真实配置）：

```sh
swift test
# 可选：离屏渲染关键界面与 v7.0 展示图（2x Retina）
NOTCH_SNAPSHOT_DIR=/tmp/notch-shots swift test --filter SnapshotTests
```

### 手动安装 / 升级 Hooks（可选）

通常无需手动运行（App 启动自动检测安装），如需独立执行：

```sh
./install-claude-hooks.sh   # Claude Code hooks + PermissionRequest HTTP hook
./install-statusline.sh     # Claude Code statusline 透明桥
./install-agent-hooks.sh    # Codex & Antigravity hooks + agy statusLine 桥
```

## 操作

- **鼠标悬停 notch 区域**：展开面板；移走自动收起（左下角锁定按钮可保持展开）
- **拖拽组件**：左右拖拽排序，上下拖出删除；右下角 `+` 按钮管理组件（2–9 个）
- **点状态卡片里的会话 / 点系统通知**：跳回那个会话所在的终端标签页
- **`⌥D` / `⌥S` / `⌥A` / `⌥Space`**：划词翻译 / 截图识别翻译 / 输入翻译 / 极速录词（默认屏幕居中浮窗，支持顶部拖拽挪位与双击回正；顶栏按钮或右键「居中浮窗」可即时动画切回刘海内；Esc、✗ 或点窗外收起）
- **右键面板**：重置状态 / 安装升级 AI Hook（Claude · Codex · AGY） / 贴顶显示 / 探出提醒 / 完成通知 / 提示声音 / 上下文按 1M 计算 / 用量额度（桥接 statusline）/ 展开玻璃质感（厚 · 薄）/ 居中浮窗开关 / 会话打开终端 / 极速录词 / 打开生词工作台 / 关于 / 退出

## 兼容性

- **macOS 14.0+**（Apple 离线系统翻译需要 macOS 26+，更早系统可直接使用内置词典与大模型精翻）
- 带 notch 的 MacBook（非 notch 机型与外接显示器同样可用）
- 划词翻译需「辅助功能」权限，截图翻译首次请求「屏幕录制」权限；跳回终端 / resume 需对终端的「自动化」授权

## 技术栈

- SwiftUI + AppKit，零第三方依赖；模块化 Widget 注册表 + `NSPanel` borderless / nonactivating
- Claude Code / Codex / Antigravity 多源状态同步（hooks + rollout JSONL + 按文件 mtime 缓存的实时 transcript 上下文解析）
- Network.framework 本地 HTTP 服务承接 PermissionRequest / AskUserQuestion 双向 hook
- 额度体系：Claude statusline 透明桥 + `claude -p "/usage"` 兜底；Codex rollout + 可选 `wham/usage`；Antigravity CLI statusLine + 桌面版 Cloud Code API 只读刷新
- Translation.framework（离线系统翻译）、Vision（截图 OCR）、SQLite3（内置 17k 词 ECDICT 词典 + 生词本 SRS 与 PK 统计表）、AVAudioPlayer / AVSpeechSynthesizer（有道真人发音缓存 + 系统朗读）、Carbon 全局快捷键、AX API 读选区
- sysctl / AppleScript 精确终端标签页跳转与多终端 resume；Mach API / `getifaddrs` / CoreAudio / IOPowerSources / MediaRemote

## 反馈与联系

如有问题、建议或想参与贡献，欢迎提 [Issue](../../issues) 或联系我：

> chenkokomicuo@gmail.com

## 许可

MIT

内置离线词典数据派生自 [ECDICT](https://github.com/skywind3000/ECDICT)（MIT License），仅分发清洗后的常用词子集，授权原文见 `Resources/ECDICT-LICENSE.txt`。
