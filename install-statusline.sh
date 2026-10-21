#!/usr/bin/env zsh
set -euo pipefail

# 用量额度桥：Claude Code 每次刷新 statusline 都会把上下文用量 / 5 小时与 7 天额度
# 通过 stdin 交给 statusLine 命令。statusLine 只有一个位置（多半已被 claude-hud 之类占着），
# 所以这里装一个透明的桥：先存一份 stdin 给 app，再把同一份 stdin 原样交给你原来的命令，
# 原来的 statusline 显示完全不变。
#
#   install-statusline.sh install    接管 statusLine（原配置备份到 statusline-original.json）
#   install-statusline.sh uninstall  还原原来的 statusLine
claude_dir="$HOME/.claude"
settings_file="$claude_dir/settings.json"
bridge_file="$claude_dir/hooks/notch-statusline.sh"
base_dir="$HOME/.claude-code-notch"
original_file="$base_dir/statusline-original.json"
mode="${1:-install}"
mkdir -p "$claude_dir/hooks" "$base_dir"
[[ -f "$settings_file" ]] || printf '{}\n' > "$settings_file"

is_bridged() {
  [[ "$(jq -r '.statusLine.command // ""' "$settings_file" 2>/dev/null)" == *notch-statusline.sh* ]]
}

write_settings() {
  local tmp_file
  tmp_file="$(mktemp)"
  jq "$@" "$settings_file" > "$tmp_file"
  mv "$tmp_file" "$settings_file"
}

if [[ "$mode" == "uninstall" ]]; then
  if is_bridged; then
    if [[ -f "$original_file" && "$(jq -c '.' "$original_file" 2>/dev/null)" != "null" ]]; then
      write_settings --slurpfile orig "$original_file" '.statusLine = $orig[0]'
    else
      write_settings 'del(.statusLine)'
    fi
  fi
  rm -f "$original_file" "$bridge_file"
  echo "Statusline bridge removed; original statusLine restored."
  exit 0
fi

cat > "$bridge_file" <<'BRIDGE'
#!/bin/sh
# notch-statusline-bridge
# 灵动岛用量桥：存一份 statusline 输入给 app，再原样交给原来的 statusline 命令。
# 这里任何一步失败都不能影响原 statusline 的输出。
input="$(cat)"
dir="$HOME/.claude-code-notch/statusline"
mkdir -p "$dir" 2>/dev/null
sid="$(printf '%s' "$input" | jq -j '.session_id // "default"' 2>/dev/null | tr -c 'a-zA-Z0-9._-' '_')"
[ -n "$sid" ] || sid="default"
tmp="$dir/.$sid.$$"
printf '%s' "$input" > "$tmp" 2>/dev/null && mv -f "$tmp" "$dir/$sid.json" 2>/dev/null

orig="$HOME/.claude-code-notch/statusline-original.json"
cmd="$(jq -r 'if type == "object" then .command // empty else empty end' "$orig" 2>/dev/null)"
if [ -n "$cmd" ]; then
  printf '%s' "$input" | /bin/sh -c "$cmd"
fi
BRIDGE
chmod +x "$bridge_file"

if is_bridged; then
  echo "Statusline bridge already installed."
  exit 0
fi

# 备份当前 statusLine（可能为 null），再换成桥；保留 padding 等其它字段。
jq '.statusLine // null' "$settings_file" > "$original_file"
write_settings --arg bridge "$bridge_file" \
  '.statusLine = ((if (.statusLine | type) == "object" then .statusLine else {} end)
                  + {"type": "command", "command": $bridge})'
echo "Statusline bridge installed (original command preserved)."
