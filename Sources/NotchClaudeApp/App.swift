import AppKit
import SwiftUI

// 纯 AppKit 入口：不用 SwiftUI App 生命周期。
// 之前的 `Settings { EmptyView() }` 场景会在 App 被再次打开（双击 / 重复启动）时弹出一个空白设置窗口。
@main
enum NotchClaudeMain {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: NotchPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 尽早注册通知/声音/弹窗位置开关默认值，确保右键菜单勾选与实际默认一致。
        NotificationManager.registerDefaults()
        OverlayPlacement.registerDefaults()
        UserDefaults.standard.register(defaults: [
            UsageProvider.bridgeEnabledKey: true,
            UsageProvider.antigravityDesktopSyncKey: true,
        ])
        // 启动即确保 Claude Code / Codex / Antigravity hook 安装/升级到当前版本（合并式，保留其它工具 hook）。
        HookInstaller.ensureInstalled()
        MultiAgentHookInstaller.ensureInstalled()
        // 用量额度要 statusline 桥；开关开着但桥被别的工具覆盖了就重新接上。
        StatuslineBridge.ensureState()
        panelController = NotchPanelController()
        panelController?.show()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // 再次打开 App（访达双击等）时什么都不弹，刘海一直在。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }
}
