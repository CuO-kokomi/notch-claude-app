import AppKit
import Darwin

// 跳回会话所在终端：由 hook 记录的 claude 进程 PID 查控制终端 tty 与宿主 GUI app。
// Terminal / Otty / iTerm2 按 tty 精确切到对应标签页；其它终端（Ghostty、kitty、
// WezTerm、VS Code、Claude 桌面版等）没有按 tty 定位的接口，退回把整个 app 切到前台。
enum TerminalFocus {
    @MainActor
    @discardableResult
    static func focus(pid: Int32) -> Bool {
        guard pid > 0, let info = processInfo(pid) else { return false }
        let tty = ttyPath(info)
        guard let app = hostApp(startingAt: pid) else {
            // tmux 等脱离了终端 app 的进程树：至少把常用终端带到前台。
            return activatePreferredTerminal()
        }
        if let tty, let script = selectTabScript(bundleID: app.bundleIdentifier ?? "", tty: tty),
           runAppleScript(script) {
            return true
        }
        app.activate(options: [])
        return true
    }

    // MARK: - 进程信息

    private static func processInfo(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    private static func ttyPath(_ info: kinfo_proc) -> String? {
        let dev = info.kp_eproc.e_tdev
        guard dev != -1, let name = devname(dev, S_IFCHR) else { return nil }
        let tty = String(cString: name)
        return tty.isEmpty || tty == "??" ? nil : "/dev/\(tty)"
    }

    // 沿父进程链向上，第一个普通 GUI app 就是宿主终端（Terminal 中间隔着 login，所以要多走几层）。
    private static func hostApp(startingAt pid: Int32) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<16 {
            if let app = NSRunningApplication(processIdentifier: current),
               app.activationPolicy == .regular {
                return app
            }
            guard let info = processInfo(current) else { return nil }
            let parent = info.kp_eproc.e_ppid
            if parent <= 1 || parent == current { return nil }
            current = parent
        }
        return nil
    }

    // MARK: - 按 tty 选中标签页

    private static func selectTabScript(bundleID: String, tty: String) -> String? {
        switch bundleID {
        case "com.apple.Terminal":
            return """
            tell application id "com.apple.Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set selected tab of w to t
                            set index of w to 1
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            error "tab not found"
            """
        case "com.googlecode.iterm2":
            return """
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                tell w to select
                                tell t to select
                                tell s to select
                                activate
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            error "session not found"
            """
        default:
            // Otty 的脚本字典按 Terminal.app 兼容设计：tab 有 tty、可写的 selected。
            guard bundleID.lowercased().contains("otty") else { return nil }
            return """
            tell application id "\(bundleID)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            error "tab not found"
            """
        }
    }

    private static func runAppleScript(_ source: String) -> Bool {
        guard let script = NSAppleScript(source: source) else { return false }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        return error == nil
    }

    private static func activatePreferredTerminal() -> Bool {
        let name = SessionHistoryProvider.preferredTerminal.rawValue
        let app = NSWorkspace.shared.runningApplications.first {
            $0.localizedName == name || $0.bundleURL?.deletingPathExtension().lastPathComponent == name
        }
        return app?.activate(options: []) ?? false
    }
}
