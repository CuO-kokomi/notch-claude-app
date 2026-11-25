#!/usr/bin/env zsh
set -euo pipefail

# 安装多 Agent（Codex + Antigravity）状态 hook 与 agy CLI statusLine 透明桥。
# 合并式写入：保留 ~/.codex/hooks.json 与 ~/.gemini/config/hooks.json 中已有工具（如 Clawd on Desk）的 hook。
#
#   install-agent-hooks.sh            安装 / 升级全部已检测到的 Agent hook（默认）
#   install-agent-hooks.sh install    同上
#   install-agent-hooks.sh uninstall  卸载 notch 的 Codex / Antigravity hook 并还原 agy statusLine

# 升级检测：版本号唯一来源，app 的 MultiAgentHookInstaller 也从本脚本读取这一行。
AGENT_HOOK_VERSION=1

mode="${1:-install}"
base_dir="$HOME/.claude-code-notch"
mkdir -p "$base_dir/sessions"

# ------------------------------------------------------------------------------
# 卸载模式
# ------------------------------------------------------------------------------
if [[ "$mode" == "uninstall" ]]; then
  # 1. Codex hooks
  codex_hooks_json="$HOME/.codex/hooks.json"
  codex_hook_script="$HOME/.codex/hooks/notch-codex-status.sh"
  if [[ -f "$codex_hooks_json" ]] && command -v jq >/dev/null 2>&1; then
    tmp="$(mktemp)"
    jq '
      if (.hooks | type) == "object" then
        .hooks |= with_entries(
          if (.value | type) == "array" then
            .value |= map(select((any(.hooks[]?; (.command // "") | contains("notch-codex-status.sh"))) | not))
          else . end
        )
      else . end
    ' "$codex_hooks_json" > "$tmp" && mv "$tmp" "$codex_hooks_json"
  fi
  rm -f "$codex_hook_script"

  # 2. Antigravity hooks
  agy_hooks_json="$HOME/.gemini/config/hooks.json"
  agy_hook_script="$HOME/.gemini/hooks/notch-agy-status.sh"
  if [[ -f "$agy_hooks_json" ]] && command -v jq >/dev/null 2>&1; then
    tmp="$(mktemp)"
    jq 'del(.notch)' "$agy_hooks_json" > "$tmp" && mv "$tmp" "$agy_hooks_json"
  fi
  rm -f "$agy_hook_script"

  # 3. Antigravity CLI statusLine bridge
  agy_settings="$HOME/.gemini/antigravity-cli/settings.json"
  agy_bridge="$HOME/.gemini/hooks/notch-agy-statusline.sh"
  agy_orig="$base_dir/agy-statusline-original.json"
  if [[ -f "$agy_settings" ]] && command -v jq >/dev/null 2>&1; then
    if [[ "$(jq -r '.statusLine.command // ""' "$agy_settings" 2>/dev/null)" == *notch-agy-statusline.sh* ]]; then
      tmp="$(mktemp)"
      if [[ -f "$agy_orig" && "$(jq -c '.' "$agy_orig" 2>/dev/null)" != "null" ]]; then
        jq --slurpfile orig "$agy_orig" '.statusLine = $orig[0]' "$agy_settings" > "$tmp" && mv "$tmp" "$agy_settings"
      else
        jq 'del(.statusLine)' "$agy_settings" > "$tmp" && mv "$tmp" "$agy_settings"
      fi
    fi
  fi
  rm -f "$agy_bridge" "$agy_orig"
  echo "Uninstalled notch multi-agent hooks (Codex & Antigravity)."
  exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "jq is required to install multi-agent hooks." >&2
  exit 1
fi

installed_any=0

# ------------------------------------------------------------------------------
# 1. Codex hooks（仅当 ~/.codex 存在或系统有 codex 命令时安装）
# ------------------------------------------------------------------------------
if [[ -d "$HOME/.codex" ]] || command -v codex >/dev/null 2>&1; then
  codex_dir="$HOME/.codex"
  codex_hooks_dir="$codex_dir/hooks"
  codex_hooks_json="$codex_dir/hooks.json"
  codex_hook_file="$codex_hooks_dir/notch-codex-status.sh"
  mkdir -p "$codex_hooks_dir"

  prev_codex_ver=""
  if [[ -f "$codex_hook_file" ]]; then
    prev_codex_ver="$(grep -m1 'notch-agent-hook-version:' "$codex_hook_file" 2>/dev/null | sed -E 's/.*notch-agent-hook-version:[[:space:]]*([0-9]+).*/\1/' || true)"
  fi

  cat > "$codex_hook_file" <<'CODEX_HOOK'
#!/usr/bin/env zsh
# notch-agent-hook-version: __NOTCH_AGENT_HOOK_VERSION__

# Fail-open：任何内部异常都不能影响 Codex，总是向 stdout 输出 {} 并以 0 退出。
run_codex_hook() {
  local base_dir="$HOME/.claude-code-notch"
  local sessions_dir="$base_dir/sessions"
  mkdir -p "$sessions_dir" 2>/dev/null || return 0

  local input=""
  input="$(cat 2>/dev/null || true)"

  json_get() {
    printf '%s' "$input" | jq -r "$1" 2>/dev/null || true
  }

  local event=""
  event="$(json_get '.hook_event_name // .hookEventName // empty')"
  [[ -z "$event" ]] && event="${1:-}"
  [[ -z "$event" ]] && return 0

  local transcript_path=""
  transcript_path="$(json_get '.transcript_path // .transcriptPath // empty')"

  local raw_sid=""
  raw_sid="$(json_get '.session_id // .sessionId // empty')"
  if [[ -z "$raw_sid" && -n "$transcript_path" ]]; then
    local base_name="${transcript_path:t}"
    if [[ "$base_name" =~ ([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}) ]]; then
      raw_sid="${match[1]}"
    fi
  fi
  [[ -z "$raw_sid" ]] && raw_sid="default"
  raw_sid="${raw_sid//[^a-zA-Z0-9._-]/_}"

  local sid="codex-${raw_sid}"
  local session_file="$sessions_dir/${sid}.json"

  if [[ "$event" == "SessionEnd" ]]; then
    rm -f "$session_file" 2>/dev/null || true
    return 0
  fi

  # 向上找 codex / node / bun 进程 PID，供 app 做存活检测。
  local agent_pid=""
  local walk_pid="$PPID"
  local _ cmd next
  for _ in 1 2 3 4 5 6; do
    cmd="$(ps -o comm= -p "$walk_pid" 2>/dev/null | tr -d ' ' || true)"
    if [[ "$cmd" == *codex* || "$cmd" == *node* || "$cmd" == *bun* ]]; then
      agent_pid="$walk_pid"
      break
    fi
    next="$(ps -o ppid= -p "$walk_pid" 2>/dev/null | tr -d ' ' || true)"
    [[ -z "$next" || "$next" == "0" || "$next" == "1" ]] && break
    walk_pid="$next"
  done

  local state=""
  local tool=""
  local detail=""
  local started=""
  local result=""

  case "$event" in
    SessionStart|Interrupt)
      state="idle"
      ;;
    UserPromptSubmit|PostToolUse|PostCompact)
      state="thinking"
      ;;
    PreToolUse)
      state="running"
      tool="$(json_get '.tool_name // .toolName // empty')"
      local raw_detail=""
      raw_detail="$(json_get '
        (.tool_input // .toolInput // {}) as $ti |
        if ($ti | type) == "object" then
          ($ti.command // $ti.cmd // $ti.file_path // $ti.path // $ti.pattern // $ti.query // $ti.url // empty)
        else empty end
      ')"
      if [[ -n "$raw_detail" && "$raw_detail" == /* && "$tool" != *Bash* && "$tool" != *shell* && "$tool" != *exec* ]]; then
        detail="${raw_detail:t}"
      else
        detail="$raw_detail"
      fi
      started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      ;;
    PermissionRequest)
      state="allow"
      tool="$(json_get '.tool_name // .toolName // empty')"
      ;;
    PreCompact)
      state="compacting"
      ;;
    Stop)
      state="waiting"
      result="$(json_get '(.last_assistant_message // .lastAssistantMessage // "") | tostring | .[0:400]')"
      ;;
    *)
      return 0
      ;;
  esac

  local cwd=""
  cwd="$(json_get '.cwd // empty')"
  local now=""
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local tmp_file="${session_file}.$$"

  jq -n \
    --arg status "$state" \
    --arg sid "$sid" \
    --arg now "$now" \
    --arg tool "$tool" \
    --arg detail "$detail" \
    --arg started "$started" \
    --arg cwd "$cwd" \
    --arg pid "$agent_pid" \
    --arg transcript "$transcript_path" \
    --arg result "$result" \
    '{status: $status, sessionId: $sid, agent: "codex", source: "codex-hook", updatedAt: $now}
     + (if $tool       != "" then {tool: $tool} else {} end)
     + (if $detail     != "" then {detail: ($detail | gsub("\\s+"; " ") | .[0:56])} else {} end)
     + (if $started    != "" then {toolStartedAt: $started} else {} end)
     + (if $cwd        != "" then {cwd: $cwd} else {} end)
     + (if $pid        != "" then {pid: ($pid | tonumber)} else {} end)
     + (if $transcript != "" then {transcriptPath: $transcript} else {} end)
     + (if $result     != "" then {result: $result} else {} end)' \
    > "$tmp_file" 2>/dev/null && mv -f "$tmp_file" "$session_file" 2>/dev/null || rm -f "$tmp_file" 2>/dev/null
}

run_codex_hook "$@" >/dev/null 2>&1 || true
printf '{}\n'
exit 0
CODEX_HOOK

  sed -i '' "s/__NOTCH_AGENT_HOOK_VERSION__/$AGENT_HOOK_VERSION/" "$codex_hook_file"
  chmod +x "$codex_hook_file"

  if [[ ! -f "$codex_hooks_json" ]]; then
    printf '{"hooks":{}}\n' > "$codex_hooks_json"
  fi

  tmp_file="$(mktemp)"
  # 跳过 PermissionRequest，避免非交互命令 hook 干扰 Codex 权限审批流或其它工具的审批 hook。
  jq --arg hook "$codex_hook_file" '
    def is_notch:
      any(.hooks[]?; ((.command // "") | contains("notch-codex-status.sh")));

    def add_notch($event):
      .hooks[$event] = (
        ((.hooks[$event] // []) | map(select(is_notch | not)))
        + [{"hooks": [{"type": "command", "command": ($hook + " " + $event), "timeout": 5}]}]
      );

    .hooks = (.hooks // {})
    | add_notch("SessionStart")
    | add_notch("UserPromptSubmit")
    | add_notch("PreToolUse")
    | add_notch("PostToolUse")
    | add_notch("PreCompact")
    | add_notch("PostCompact")
    | add_notch("Interrupt")
    | add_notch("Stop")
    | add_notch("SessionEnd")
  ' "$codex_hooks_json" > "$tmp_file"
  mv "$tmp_file" "$codex_hooks_json"

  installed_any=1
  if [[ -z "$prev_codex_ver" ]]; then
    echo "Installed Codex notch hook (v$AGENT_HOOK_VERSION)."
  elif [[ "$prev_codex_ver" != "$AGENT_HOOK_VERSION" ]]; then
    echo "Upgraded Codex notch hook v$prev_codex_ver -> v$AGENT_HOOK_VERSION."
  else
    echo "Refreshed Codex notch hook (already v$AGENT_HOOK_VERSION)."
  fi
fi

# ------------------------------------------------------------------------------
# 2. Antigravity (agy) hooks（仅当 ~/.gemini 存在时安装）
# ------------------------------------------------------------------------------
if [[ -d "$HOME/.gemini" ]]; then
  gemini_dir="$HOME/.gemini"
  gemini_hooks_dir="$gemini_dir/hooks"
  gemini_config_dir="$gemini_dir/config"
  agy_hooks_json="$gemini_config_dir/hooks.json"
  agy_hook_file="$gemini_hooks_dir/notch-agy-status.sh"
  mkdir -p "$gemini_hooks_dir" "$gemini_config_dir"

  prev_agy_ver=""
  if [[ -f "$agy_hook_file" ]]; then
    prev_agy_ver="$(grep -m1 'notch-agent-hook-version:' "$agy_hook_file" 2>/dev/null | sed -E 's/.*notch-agent-hook-version:[[:space:]]*([0-9]+).*/\1/' || true)"
  fi

  cat > "$agy_hook_file" <<'AGY_HOOK'
#!/usr/bin/env zsh
# notch-agent-hook-version: __NOTCH_AGENT_HOOK_VERSION__

# CRITICAL: Antigravity 将非零退出码或非法 JSON stdout 视为 agent 失败。
# 因此全部逻辑包在函数里并兜底吞错，最后无条件输出 {} 并 exit 0。
run_agy_hook() {
  local base_dir="$HOME/.claude-code-notch"
  local sessions_dir="$base_dir/sessions"
  mkdir -p "$sessions_dir" 2>/dev/null || return 0

  local input=""
  input="$(cat 2>/dev/null || true)"

  json_get() {
    printf '%s' "$input" | jq -r "$1" 2>/dev/null || true
  }

  local event=""
  event="${1:-}"
  [[ -z "$event" ]] && event="$(json_get '.hookEventName // .hook_event_name // empty')"
  [[ -z "$event" ]] && return 0

  local transcript_path=""
  transcript_path="$(json_get '.transcriptPath // .transcript_path // empty')"

  local raw_cid=""
  raw_cid="$(json_get '.conversationId // .conversation_id // .session_id // .sessionId // empty')"
  if [[ -z "$raw_cid" && -n "$transcript_path" ]]; then
    raw_cid="${transcript_path:h:t}"
  fi
  [[ -z "$raw_cid" ]] && raw_cid="default"
  raw_cid="${raw_cid//[^a-zA-Z0-9._-]/_}"

  local sid="agy-${raw_cid}"
  local session_file="$sessions_dir/${sid}.json"

  local agent_pid=""
  local walk_pid="$PPID"
  local _ cmd next
  for _ in 1 2 3 4 5 6; do
    cmd="$(ps -o comm= -p "$walk_pid" 2>/dev/null | tr -d ' ' || true)"
    if [[ "$cmd" == *agy* || "$cmd" == *antigravity* || "$cmd" == *Antigravity* || "$cmd" == *node* ]]; then
      agent_pid="$walk_pid"
      break
    fi
    next="$(ps -o ppid= -p "$walk_pid" 2>/dev/null | tr -d ' ' || true)"
    [[ -z "$next" || "$next" == "0" || "$next" == "1" ]] && break
    walk_pid="$next"
  done

  local has_error=""
  has_error="$(json_get 'if (.error != null and .error != false and .error != "") then "1" else empty end')"
  local err_text=""
  if [[ -n "$has_error" ]]; then
    err_text="$(json_get '(.error | if type == "string" then . else tojson end) | .[0:200]')"
  fi

  local state=""
  local tool=""
  local detail=""
  local started=""
  local result=""

  case "$event" in
    PreInvocation)
      state="thinking"
      ;;
    PostToolUse)
      tool="$(json_get '.toolCall.name // .toolCall.toolName // .toolName // .tool_name // empty')"
      if [[ -n "$has_error" ]]; then
        state="error"
        result="$err_text"
      else
        state="running"
        local raw_detail=""
        raw_detail="$(json_get '
          (.toolCall.args // .toolInput // .tool_input // {}) as $a |
          if ($a | type) == "object" then
            ($a.CommandLine // $a.command // $a.Path // $a.AbsolutePath // $a.TargetFile // $a.Query // $a.Url // empty)
          else empty end
        ')"
        if [[ -n "$raw_detail" && "$raw_detail" == /* && "$tool" != *command* && "$tool" != *Command* ]]; then
          detail="${raw_detail:t}"
        else
          detail="$raw_detail"
        fi
        started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      fi
      ;;
    PostInvocation)
      state="idle"
      ;;
    Stop)
      local term_reason=""
      term_reason="$(json_get '(.terminationReason // "") | tostring | ascii_downcase')"
      local fully_idle=""
      fully_idle="$(json_get 'if .fullyIdle == false then "false" else "" end')"
      if [[ -n "$has_error" || "$term_reason" == *error* || "$term_reason" == *fail* ]]; then
        state="error"
        result="${err_text:-$term_reason}"
      elif [[ "$fully_idle" == "false" ]]; then
        state="running"
      else
        state="waiting"
      fi
      ;;
    *)
      return 0
      ;;
  esac

  local cwd=""
  cwd="$(json_get '.toolCall.args.Cwd // (.workspacePaths[0]? // empty) // .cwd // empty')"
  local now=""
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local tmp_file="${session_file}.$$"

  jq -n \
    --arg status "$state" \
    --arg sid "$sid" \
    --arg now "$now" \
    --arg tool "$tool" \
    --arg detail "$detail" \
    --arg started "$started" \
    --arg cwd "$cwd" \
    --arg pid "$agent_pid" \
    --arg transcript "$transcript_path" \
    --arg result "$result" \
    '{status: $status, sessionId: $sid, agent: "antigravity", source: "antigravity-hook", updatedAt: $now}
     + (if $tool       != "" then {tool: $tool} else {} end)
     + (if $detail     != "" then {detail: ($detail | gsub("\\s+"; " ") | .[0:56])} else {} end)
     + (if $started    != "" then {toolStartedAt: $started} else {} end)
     + (if $cwd        != "" then {cwd: $cwd} else {} end)
     + (if $pid        != "" then {pid: ($pid | tonumber)} else {} end)
     + (if $transcript != "" then {transcriptPath: $transcript} else {} end)
     + (if $result     != "" then {result: $result} else {} end)' \
    > "$tmp_file" 2>/dev/null && mv -f "$tmp_file" "$session_file" 2>/dev/null || rm -f "$tmp_file" 2>/dev/null
}

run_agy_hook "$@" >/dev/null 2>&1 || true
printf '{}\n'
exit 0
AGY_HOOK

  sed -i '' "s/__NOTCH_AGENT_HOOK_VERSION__/$AGENT_HOOK_VERSION/" "$agy_hook_file"
  chmod +x "$agy_hook_file"

  if [[ ! -f "$agy_hooks_json" ]]; then
    printf '{}\n' > "$agy_hooks_json"
  fi

  tmp_file="$(mktemp)"
  # 在顶层以命名组 "notch" 合并写入，完全保留 "clawd" 及其他已有分组。
  jq --arg hook "$agy_hook_file" '
    .notch = {
      "PreInvocation": [
        {"type": "command", "command": ($hook + " PreInvocation"), "timeout": 5}
      ],
      "PostToolUse": [
        {"matcher": "*", "hooks": [{"type": "command", "command": ($hook + " PostToolUse"), "timeout": 5}]}
      ],
      "PostInvocation": [
        {"type": "command", "command": ($hook + " PostInvocation"), "timeout": 5}
      ],
      "Stop": [
        {"type": "command", "command": ($hook + " Stop"), "timeout": 5}
      ]
    }
  ' "$agy_hooks_json" > "$tmp_file"
  mv "$tmp_file" "$agy_hooks_json"

  installed_any=1
  if [[ -z "$prev_agy_ver" ]]; then
    echo "Installed Antigravity notch hook (v$AGENT_HOOK_VERSION)."
  elif [[ "$prev_agy_ver" != "$AGENT_HOOK_VERSION" ]]; then
    echo "Upgraded Antigravity notch hook v$prev_agy_ver -> v$AGENT_HOOK_VERSION."
  else
    echo "Refreshed Antigravity notch hook (already v$AGENT_HOOK_VERSION)."
  fi
fi

# ------------------------------------------------------------------------------
# 3. Antigravity CLI (agy) statusLine 透明桥（仅当 ~/.gemini/antigravity-cli 存在时安装）
# ------------------------------------------------------------------------------
if [[ -d "$HOME/.gemini/antigravity-cli" ]]; then
  agy_cli_dir="$HOME/.gemini/antigravity-cli"
  agy_settings="$agy_cli_dir/settings.json"
  agy_bridge_dir="$HOME/.gemini/hooks"
  agy_bridge_file="$agy_bridge_dir/notch-agy-statusline.sh"
  agy_orig_file="$base_dir/agy-statusline-original.json"
  mkdir -p "$agy_bridge_dir" "$base_dir/agy-statusline"
  [[ -f "$agy_settings" ]] || printf '{}\n' > "$agy_settings"

  cat > "$agy_bridge_file" <<'AGY_BRIDGE'
#!/bin/sh
# notch-agent-hook-version: __NOTCH_AGENT_HOOK_VERSION__
# Antigravity CLI statusLine 透明桥：保存 stdin 快照给灵动岛，再原样转发给原 statusLine 命令。
input="$(cat 2>/dev/null)"
dir="$HOME/.claude-code-notch/agy-statusline"
mkdir -p "$dir" 2>/dev/null
cid="$(printf '%s' "$input" | jq -j '.conversation_id // .conversationId // .session_id // .sessionId // "default"' 2>/dev/null | tr -c 'a-zA-Z0-9._-' '_')"
[ -n "$cid" ] || cid="default"
tmp="$dir/.$cid.$$"
printf '%s' "$input" > "$tmp" 2>/dev/null && mv -f "$tmp" "$dir/$cid.json" 2>/dev/null

orig="$HOME/.claude-code-notch/agy-statusline-original.json"
cmd="$(jq -r 'if type == "object" then .command // empty else empty end' "$orig" 2>/dev/null)"
if [ -n "$cmd" ]; then
  printf '%s' "$input" | /bin/sh -c "$cmd"
fi
exit 0
AGY_BRIDGE

  sed -i '' "s/__NOTCH_AGENT_HOOK_VERSION__/$AGENT_HOOK_VERSION/" "$agy_bridge_file"
  chmod +x "$agy_bridge_file"

  if [[ "$(jq -r '.statusLine.command // ""' "$agy_settings" 2>/dev/null)" != *notch-agy-statusline.sh* ]]; then
    jq '.statusLine // null' "$agy_settings" > "$agy_orig_file"
    tmp_file="$(mktemp)"
    jq --arg bridge "$agy_bridge_file" '
      .statusLine = (
        (if (.statusLine | type) == "object" then .statusLine else {} end)
        + {"type": "command", "command": $bridge}
      )
    ' "$agy_settings" > "$tmp_file"
    mv "$tmp_file" "$agy_settings"
    echo "Installed Antigravity CLI statusLine bridge (original command preserved)."
  else
    echo "Refreshed Antigravity CLI statusLine bridge."
  fi
  installed_any=1
fi

if [[ "$installed_any" -eq 0 ]]; then
  echo "Neither Codex (~/.codex) nor Antigravity (~/.gemini) detected; nothing installed."
fi
