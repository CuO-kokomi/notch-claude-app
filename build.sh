#!/usr/bin/env zsh
set -euo pipefail

# ——— 构建可执行文件 ———
swift build -c release

# ——— 图标 ———
# 优先用 ico.png，否则尝试 $ICON_SRC
ICON_SRC="myico.png"
[[ -f "$ICON_SRC" ]] || ICON_SRC="$ICON_SRC"
if [[ -f "$ICON_SRC" ]]; then
    rm -rf icon.iconset
    mkdir -p icon.iconset
    sips -z 16 16   "$ICON_SRC" --out icon.iconset/icon_16x16.png
    sips -z 32 32   $ICON_SRC --out icon.iconset/icon_16x16@2x.png
    sips -z 32 32   $ICON_SRC --out icon.iconset/icon_32x32.png
    sips -z 64 64   $ICON_SRC --out icon.iconset/icon_32x32@2x.png
    sips -z 128 128 $ICON_SRC --out icon.iconset/icon_128x128.png
    sips -z 256 256 $ICON_SRC --out icon.iconset/icon_128x128@2x.png
    sips -z 256 256 $ICON_SRC --out icon.iconset/icon_256x256.png
    sips -z 512 512 $ICON_SRC --out icon.iconset/icon_256x256@2x.png
    sips -z 512 512 $ICON_SRC --out icon.iconset/icon_512x512.png
    sips -z 1024 1024 $ICON_SRC --out icon.iconset/icon_512x512@2x.png
    iconutil -c icns icon.iconset -o AppIcon.icns
    rm -rf icon.iconset
fi

# ——— 组装 .app ———
rm -rf NotchClaudeApp.app
mkdir -p NotchClaudeApp.app/Contents/MacOS NotchClaudeApp.app/Contents/Resources
cp .build/release/NotchClaudeApp NotchClaudeApp.app/Contents/MacOS/

if [[ -f AppIcon.icns ]]; then
    cp AppIcon.icns NotchClaudeApp.app/Contents/Resources/
fi

# 内置安装脚本，供 app 启动时自动安装/升级 Claude Code / Codex / Antigravity hook 与 statusline 桥。
cp install-claude-hooks.sh install-statusline.sh install-agent-hooks.sh NotchClaudeApp.app/Contents/Resources/
chmod +x NotchClaudeApp.app/Contents/Resources/install-claude-hooks.sh NotchClaudeApp.app/Contents/Resources/install-statusline.sh NotchClaudeApp.app/Contents/Resources/install-agent-hooks.sh

# ——— 内置离线词库（ECDICT 子集，17k 词 / 3.5MB）+ 许可证 + AI 品牌图标 ———
cp Resources/dictionary.sqlite3 Resources/ECDICT-LICENSE.txt NotchClaudeApp.app/Contents/Resources/
cp -R Resources/icons NotchClaudeApp.app/Contents/Resources/icons

# ——— 写入 Info.plist ———
cat > NotchClaudeApp.app/Contents/Info.plist << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>NotchClaudeApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.notchclaude.app</string>
    <key>CFBundleName</key>
    <string>灵动岛 Claude</string>
    <key>CFBundleDisplayName</key>
    <string>灵动岛 Claude</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>7.0</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>灵动岛需要控制音乐播放器以显示当前播放信息，并打开终端恢复 Claude 会话</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

# ——— 签名 ———
# ad-hoc 签名（-）的身份就是二进制哈希，每次构建都变：系统会把新构建当成另一个 App，
# 辅助功能 / 屏幕录制 / 自动化授权全部失效。钥匙串里有固定的代码签名证书就用它
# （默认找名为 "NotchClaude Dev" / "NotchClaudeDev" 的自签名证书，可用 NOTCH_SIGN_ID 指定），授权就能跨构建保留。
chmod +x NotchClaudeApp.app/Contents/MacOS/NotchClaudeApp
SIGN_ID="${NOTCH_SIGN_ID:-}"
if [[ -z "$SIGN_ID" ]]; then
    for candidate in "NotchClaude Dev" "NotchClaudeDev"; do
        if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$candidate\""; then
            SIGN_ID="$candidate"
            break
        fi
    done
fi
if [[ -n "$SIGN_ID" ]] && security find-identity -p codesigning 2>/dev/null | grep -qF "\"$SIGN_ID\""; then
    codesign --force --deep --sign "$SIGN_ID" NotchClaudeApp.app
    echo "Signed with: $SIGN_ID"
else
    codesign --force --deep --sign - NotchClaudeApp.app
    echo "Signed ad-hoc（未找到签名证书，每次重新构建都需要重新授权）"
fi

echo "Done: NotchClaudeApp.app"
