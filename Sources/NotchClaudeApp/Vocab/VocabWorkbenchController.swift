import AppKit
import SwiftUI

// MARK: - 独立生词工作台标签页

enum VocabWorkbenchTab: String, CaseIterable, Identifiable, Hashable {
    case dashboard
    case flashcards
    case pk
    case occlusion
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "工作台"
        case .flashcards: return "闪卡复习"
        case .pk: return "形近词 PK"
        case .occlusion: return "遮挡速刷"
        case .settings: return "设置与备份"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .flashcards: return "rectangle.on.rectangle"
        case .pk: return "bolt.horizontal"
        case .occlusion: return "eye.slash"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class VocabWorkbenchState: ObservableObject {
    @Published var selectedTab: VocabWorkbenchTab = .dashboard
    @Published var flashcardsStubbornOnly: Bool = false
    @Published var flashcardsSessionID: UUID = UUID()
}

// MARK: - 按需创建的独立生词工作台窗口控制器

/// 仅管理独立工作台窗口（940 × 680）；浅色/深色主题严格限定在 `workbenchWindow.appearance`，
/// 绝不修改 `NSApp.appearance` 或影响灵动岛面板外观。
@MainActor
final class VocabWorkbenchController: NSObject, NSWindowDelegate {
    static let shared = VocabWorkbenchController()
    static let themeKey = "vocabColorTheme"

    private var workbenchWindow: NSWindow?
    private let state = VocabWorkbenchState()

    /// 可选回调：从主应用注入最近一条翻译语境供工作台内速录弹窗一键填入。
    var latestTranslationContext: (() -> String?)?

    override init() {
        super.init()
        UserDefaults.standard.register(defaults: [
            Self.themeKey: true,
            VocabDatabaseManager.dailyNewLimitKey: 20,
            VocabAudioService.accentKey: "us",
        ])
    }

    func show(tab: VocabWorkbenchTab = .dashboard, stubbornOnly: Bool = false) {
        ensureEditMenuInstalled()

        state.selectedTab = tab
        if tab == .flashcards {
            state.flashcardsStubbornOnly = stubbornOnly
            state.flashcardsSessionID = UUID()
        }

        if let window = workbenchWindow {
            applyWorkbenchAppearance()
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "硬骨头词卡 · 生词工作台"
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 840, height: 600)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        let rootView = VocabWorkbenchView(
            db: .shared,
            state: state,
            latestTranslationContext: { [weak self] in self?.latestTranslationContext?() },
            onAppearanceChanged: { [weak self] in self?.applyWorkbenchAppearance() }
        )
        window.contentView = NSHostingView(rootView: rootView)

        self.workbenchWindow = window
        applyWorkbenchAppearance()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        workbenchWindow?.close()
    }

    func applyWorkbenchAppearance() {
        guard let window = workbenchWindow else { return }
        let isDark = UserDefaults.standard.object(forKey: Self.themeKey) as? Bool ?? true
        // 严格只作用于工作台窗口自身，绝不触碰 NSApp.appearance 或其它窗口。
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    // MARK: - `.accessory` 应用补全标准编辑菜单，保证 ⌘C/⌘V/⌘X/⌘A/⌘Z 正常生效

    private func ensureEditMenuInstalled() {
        guard NSApp.mainMenu == nil else { return }

        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关闭工作台", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
