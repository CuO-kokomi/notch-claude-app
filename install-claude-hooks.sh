#!/usr/bin/env zsh
set -euo pipefail

# 安装 Claude Code hook 脚本，并把 hook 配置合并进全局 settings.json。
claude_dir="$HOME/.claude"
hooks_dir="$claude_dir/hooks"
settings_file="$claude_dir/settings.json"
hook_file="$hooks_dir/notch-status.sh"
mkdir -p "$hooks_dir"

# 权限审批 HTTP hook 的本地端点；必须与 app 内 PermissionServer 的端口一致。
PERMISSION_URL="http://127.0.0.1:23889/permission"

# 升级检测：安装前读旧 hook 的版本标记，安装后对比报告。
# 版本号唯一来源：写入 hook 时替换 heredoc 里的占位符，app 也从本脚本读取这一行。
HOOK_VERSION=6
prev_version=""
if [[ -f "$hook_file" ]]; then
  prev_version="$(grep -m1 'notch-hook-version:' "$hook_file" 2>/dev/null | sed -E 's/.*notch-hook-version:[[:space:]]*([0-9]+).*/\1/' || true)"
fi

cat > "$hook_file" <<'HOOK'
#!/usr/bin/env zsh
# notch-hook-version: __NOTCH_HOOK_VERSION__
set -euo pipefail

base_dir="$HOME/.claude-code-notch"
sessions_dir="$base_dir/sessions"
event="${1:-idle}"
mkdir -p "$sessions_dir"

# stdin 只能读一次，先整体抓进变量，后续从中提取工具上下文。
input="$(cat 2>/dev/null || true)"

# 从 hook JSON 取一个字段，失败/无 jq 时返回空串。
json_get() {
  printf '%s' "$input" | jq -r "$1" 2>/dev/null || true
}

# 每会话一个状态文件，避免多个 Claude Code 终端互相覆盖。
session_id="$(json_get '.session_id // empty')"
[[ -z "$session_id" ]] && session_id="default"
session_id="${session_id//[^a-zA-Z0-9._-]/_}"
session_file="$sessions_dir/$session_id.json"
# 子代理标记目录：每个运行中的子代理一个空文件。并行启停各删各的，
# 比在状态文件里读改写计数器没有竞态。
agents_dir="$sessions_dir/$session_id.agents"

# 读上一次写入的状态文件字段（压缩触发方式 / 错误类型等需要跨事件延续）。
prev_get() {
  [[ -f "$session_file" ]] || return 0
  jq -r "$1" "$session_file" 2>/dev/null || true
}

case "$event" in
  # 会话结束（含 /clear）：直接清掉该会话的状态文件与子代理标记。
  session_end)
    rm -f "$session_file"
    rm -rf "$agents_dir"
    exit 0
    ;;
  subagent_start|subagent_stop)
    agent_id="$(json_get '.agent_id // empty')"
    agent_id="${agent_id//[^a-zA-Z0-9._-]/_}"
    [[ -z "$agent_id" ]] && exit 0
    if [[ "$event" == "subagent_start" ]]; then
      mkdir -p "$agents_dir"
      : > "$agents_dir/$agent_id"
    else
      rm -f "$agents_dir/$agent_id"
    fi
    exit 0
    ;;
esac

# 向上找 claude 进程 PID，供 app 做存活检测（hook 可能隔着一层 sh 包装）。
# 找不到就留空，app 退回按文件时间判过期。
claude_pid=""
walk_pid="$PPID"
for _ in 1 2 3 4 5; do
  cmd="$(ps -o comm= -p "$walk_pid" 2>/dev/null | tr -d ' ' || true)"
  if [[ "$cmd" == *claude* || "$cmd" == *node* || "$cmd" == *bun* ]]; then
    claude_pid="$walk_pid"
    break
  fi
  next="$(ps -o ppid= -p "$walk_pid" 2>/dev/null | tr -d ' ' || true)"
  [[ -z "$next" || "$next" == "0" || "$next" == "1" ]] && break
  walk_pid="$next"
done

tool=""
detail=""
started=""
result=""
compact_trigger=""
error_type=""

# 压缩结束（PostCompact / SessionStart source=compact，两者先后不定，结论必须一致）：
# 自动压缩发生在回合中途，压完 Claude 接着干活；手动 /compact 压完就回到空闲。
after_compact() {
  compact_trigger="$(json_get '.trigger // empty')"
  [[ -z "$compact_trigger" ]] && compact_trigger="$(prev_get '.compactTrigger // empty')"
  if [[ "$compact_trigger" == "auto" ]]; then
    state="thinking"
  else
    state="idle"
  fi
}

case "$event" in
  # 这些状态名会被 Swift app 映射为图标、颜色和说明文字。
  session_start)
    # 新开 / resume / /clear 之后 Claude 什么都没在做——旧版写 thinking 会一直卡住。
    if [[ "$(json_get '.source // empty')" == "compact" ]]; then
      after_compact
    else
      state="idle"
    fi
    ;;
  prompt)
    state="thinking"
    ;;
  pre_tool)
    state="running"
    tool="$(json_get '.tool_name // empty')"
    case "$tool" in
      Bash)
        detail="$(json_get '.tool_input.command // empty')"
        ;;
      Edit|MultiEdit|Write|Read)
        fp="$(json_get '.tool_input.file_path // empty')"
        detail="${fp:t}"
        ;;
      NotebookEdit)
        fp="$(json_get '.tool_input.notebook_path // empty')"
        detail="${fp:t}"
        ;;
      Grep|Glob)
        detail="$(json_get '.tool_input.pattern // empty')"
        ;;
      Task|Agent)
        detail="$(json_get '.tool_input.subagent_type // .tool_input.description // empty')"
        ;;
      WebFetch|WebSearch)
        detail="$(json_get '.tool_input.url // .tool_input.query // empty')"
        ;;
      Skill)
        detail="$(json_get '.tool_input.skill // empty')"
        ;;
      TodoWrite)
        detail="更新待办"
        ;;
      # 选择题 / 计划确认：Claude 停下来等你，不算"运行中"。
      AskUserQuestion)
        state="question"
        detail="$(json_get '.tool_input.questions[0].question // empty')"
        ;;
      ExitPlanMode)
        state="question"
        detail="确认计划"
        ;;
      mcp__*)
        # mcp__<server>__<tool> → 工具位显示 server，目标位显示 tool。
        rest="${tool#mcp__}"
        detail="${rest##*__}"
        tool="${rest%%__*}"
        ;;
    esac
    # 工具开始时间，供 app 计算耗时。
    [[ "$state" == "running" ]] && started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    ;;
  post_tool)
    state="thinking"
    ;;
  failure)
    # 用户按 Esc 打断：Claude 停下等输入，且不会再有 Stop。
    # 普通工具失败（命令非零退出等）Claude 会自己处理，继续算思考中，不报错不通知。
    if [[ "$(json_get '.is_interrupt // false')" == "true" ]]; then
      state="idle"
    else
      state="thinking"
    fi
    ;;
  permission)
    # 兼容：升级前已启动的会话仍按旧配置调 command hook，至少把状态标成需授权。
    state="allow"
    tool="$(json_get '.tool_name // empty')"
    ;;
  notification)
    ntype="$(json_get '.notification_type // empty')"
    case "$ntype" in
      permission_prompt|worker_permission_prompt)
        # 任何权限对话框（含 AskUserQuestion 的选项框）弹出几秒后都会补发这条通知；
        # 正在等你回答时它说的就是那道题，保持「等你回答」，不能改写成需授权。
        if [[ "$(prev_get '.status // empty')" == "question" ]]; then
          exit 0
        fi
        state="allow"
        ;;
      elicitation_dialog|elicitation_url_dialog)
        state="question"
        ;;
      idle_prompt|agent_needs_input)
        # 一直显示活跃却等到了"空闲提醒"，说明中途被打断过：回空闲，不算任务完成。
        case "$(prev_get '.status // empty')" in
          thinking|running|compacting) state="idle" ;;
          *) state="waiting" ;;
        esac
        ;;
      "")
        # 兜底：旧版 Claude Code 没有 notification_type，按文案猜。
        msg="$(json_get '(.message // .notification // .title // "") | tostring')"
        if printf '%s' "$msg" | grep -Eiq 'permission|allow|权限|批准|确认|是否'; then
          state="allow"
        else
          state="waiting"
        fi
        ;;
      *)
        # 登录成功、computer use 进出等提示与 Claude 在干什么无关，不改状态。
        exit 0
        ;;
    esac
    ;;
  stop)
    # 完成门控：stop-hook 续跑 / 后台任务 / 会话内定时任务都说明任务还没真正交回，
    # 此时显示继续忙而不是"等待你"，避免误报完成。
    gated="$(json_get 'if (.stop_hook_active == true)
        or ((.background_tasks // []) | length > 0)
        or ((.session_crons // []) | length > 0)
      then "1" else empty end')"
    if [[ -n "$gated" ]]; then
      state="thinking"
    elif [[ -n "$(prev_get 'select(.status == "error") | .errorType // empty')" ]]; then
      # StopFailure 已把这一轮标成 API 错误，紧跟的 Stop 不能把它覆盖回"等待你"。
      exit 0
    else
      state="waiting"
      # Claude Code 直接给最后一条回复，比解析 transcript 可靠；截 400 字符够摘要用。
      result="$(json_get '(.last_assistant_message // "") | tostring | .[0:400]')"
    fi
    ;;
  stop_failure)
    # 这一轮因 API 错误结束（限流 / 计费 / 过载 / 认证等），app 按 errorType 显示原因。
    state="error"
    error_type="$(json_get '.error // empty')"
    [[ -z "$error_type" ]] && error_type="unknown"
    result="$(json_get '(.error_details // "") | tostring | .[0:200]')"
    ;;
  pre_compact)
    state="compacting"
    compact_trigger="$(json_get '.trigger // empty')"
    ;;
  post_compact)
    after_compact
    ;;
  *)
    state="$event"
    ;;
esac

cwd="$(json_get '.cwd // empty')"
transcript_path="$(json_get '.transcript_path // empty')"
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# 用 jq 构造输出：在 jq 里按 codepoint 截断 detail（避免 head -c 切坏 UTF-8），
# 空字段不写出，保持向后兼容。先写临时文件再 mv，app 轮询不会读到半截 JSON。
tmp_file="$session_file.$$"
jq -n \
  --arg status "$state" \
  --arg tool "$tool" \
  --arg detail "$detail" \
  --arg started "$started" \
  --arg now "$now" \
  --arg sid "$session_id" \
  --arg cwd "$cwd" \
  --arg pid "$claude_pid" \
  --arg transcript "$transcript_path" \
  --arg result "$result" \
  --arg trigger "$compact_trigger" \
  --arg errtype "$error_type" \
  '{status: $status, sessionId: $sid, source: "claude-code-hook", updatedAt: $now}
   + (if $tool       != "" then {tool: $tool} else {} end)
   + (if $detail     != "" then {detail: ($detail | gsub("\\s+"; " ") | .[0:56])} else {} end)
   + (if $started    != "" then {toolStartedAt: $started} else {} end)
   + (if $cwd        != "" then {cwd: $cwd} else {} end)
   + (if $pid        != "" then {pid: ($pid | tonumber)} else {} end)
   + (if $transcript != "" then {transcriptPath: $transcript} else {} end)
   + (if $result     != "" then {result: $result} else {} end)
   + (if $trigger    != "" then {compactTrigger: $trigger} else {} end)
   + (if $errtype    != "" then {errorType: $errtype} else {} end)' \
  > "$tmp_file" && mv -f "$tmp_file" "$session_file"
HOOK

sed -i '' "s/__NOTCH_HOOK_VERSION__/$HOOK_VERSION/" "$hook_file"
chmod +x "$hook_file"

if [[ ! -f "$settings_file" ]]; then
  printf '{}\n' > "$settings_file"
fi

tmp_file="$(mktemp)"
# 追加合并：保留 settings.json 里已有的其它 hook（如 Clawd on Desk），
# 只在对应事件数组后面追加 notch 的 hook；重复运行时先剔除旧的 notch 条目以防叠加。
# notch 条目识别：command 含本脚本路径，或 http url 指向本 app 的权限端口。
# 工具类事件 matcher 为空 = 匹配全部工具（含 Grep / Glob / MCP / Skill 等）。
jq --arg hook "$hook_file" --arg permurl "$PERMISSION_URL" '
  def is_notch:
    any(.hooks[]?;
      ((.command // "") | contains("hooks/notch-status.sh"))
      or ((.url // "") | contains("127.0.0.1:23889")));

  def add_notch($event; $entry):
    .hooks[$event] = (
      ((.hooks[$event] // []) | map(select(is_notch | not)))
      + [$entry]
    );

  def cmd($arg):
    {"hooks":[{"type":"command","command":($hook + " " + $arg + " 2>/dev/null || true"),"timeout":5}]};

  def tool_cmd($arg):
    {"matcher":""} + cmd($arg);

  .hooks = (.hooks // {})
  | add_notch("SessionStart"; cmd("session_start"))
  | add_notch("SessionEnd"; cmd("session_end"))
  | add_notch("UserPromptSubmit"; cmd("prompt"))
  | add_notch("PermissionRequest";
      {"matcher":"","hooks":[{"type":"http","url":$permurl,"timeout":600}]})
  | add_notch("PreToolUse"; tool_cmd("pre_tool"))
  | add_notch("PostToolUse"; tool_cmd("post_tool"))
  | add_notch("PostToolUseFailure"; tool_cmd("failure"))
  | add_notch("Notification"; cmd("notification"))
  | add_notch("Stop"; cmd("stop"))
  | add_notch("StopFailure"; cmd("stop_failure"))
  | add_notch("PreCompact"; cmd("pre_compact"))
  | add_notch("PostCompact"; cmd("post_compact"))
  | add_notch("SubagentStart"; cmd("subagent_start"))
  | add_notch("SubagentStop"; cmd("subagent_stop"))
' "$settings_file" > "$tmp_file"
mv "$tmp_file" "$settings_file"

# v5 起改为每会话文件，清理 v4 的单一状态文件。
rm -f "$HOME/.claude-code-notch/status.json"

# 报告这次是全新安装、升级还是同版本刷新。
if [[ -z "$prev_version" ]]; then
  echo "Installed notch hook (v$HOOK_VERSION)."
elif [[ "$prev_version" != "$HOOK_VERSION" ]]; then
  echo "Upgraded notch hook v$prev_version -> v$HOOK_VERSION."
else
  echo "Refreshed notch hook (already v$HOOK_VERSION)."
fi
echo "Merged into settings (existing hooks from other tools preserved):"
echo "  $hook_file"
echo "  $settings_file"
echo "Restart Claude Code or open /hooks once if the current session does not pick up changes."
