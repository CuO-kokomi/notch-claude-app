import Foundation

@MainActor
final class MusicProvider: ObservableObject {
    @Published private(set) var trackName = ""
    @Published private(set) var artistName = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var lyrics = ""
    @Published private(set) var playerName = ""

    private var timer: Timer?
    private var isRefreshing = false
    // AppleScript 跑在专用串行队列上：主线程同步等 Apple Event 回应时，一旦系统在弹
    //「允许控制 Spotify / 音乐」的授权框（每次重新构建都会再弹），整个面板就冻住了。
    private static let scriptQueue = DispatchQueue(label: "local.notchclaude.music-applescript")

    // 音乐组件不在面板上就不轮询：既省资源，也不会去碰播放器、触发自动化授权。
    private var isWidgetActive: Bool {
        UserDefaults.standard.stringArray(forKey: "activeWidgetIDs")?.contains("music") ?? false
    }

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.refresh()
        }
    }

    private func refresh() {
        guard isWidgetActive, !isRefreshing else { return }
        isRefreshing = true
        Self.scriptQueue.async {
            let spotify = Self.runAppleScript(Self.spotifyScript)
            let music = Self.parse(spotify, player: "Spotify") == nil ? Self.runAppleScript(Self.appleMusicScript) : ""
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isRefreshing = false
                self.apply(Self.parse(spotify, player: "Spotify") ?? Self.parse(music, player: "Apple Music"))
            }
        }
    }

    private struct NowPlaying {
        var track: String
        var artist: String
        var playing: Bool
        var lyrics: String
        var player: String
    }

    private func apply(_ state: NowPlaying?) {
        trackName = state?.track ?? ""
        artistName = state?.artist ?? ""
        isPlaying = state?.playing ?? false
        lyrics = state?.lyrics ?? ""
        playerName = state?.player ?? ""
    }

    private nonisolated static func parse(_ result: String, player: String) -> NowPlaying? {
        if result == "NOT_RUNNING" || result == "STOPPED" || result.isEmpty { return nil }
        let parts = result.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        return NowPlaying(
            track: String(parts[0]),
            artist: String(parts[1]),
            playing: parts[2] == "playing",
            lyrics: parts.count >= 4 ? String(parts[3]) : "",
            player: player
        )
    }

    private nonisolated static let spotifyScript: String = {
        """
        tell application "System Events"
            if not (exists process "Spotify") then return "NOT_RUNNING"
        end tell
        tell application "Spotify"
            if player state is playing then
                set t to name of current track
                set a to artist of current track
                return t & "|" & a & "|playing"
            else if player state is paused then
                set t to name of current track
                set a to artist of current track
                return t & "|" & a & "|paused"
            else
                return "STOPPED"
            end if
        end tell
        """
    }()

    private nonisolated static let appleMusicScript: String = {
        """
        tell application "System Events"
            if not (exists process "Music") then return "NOT_RUNNING"
        end tell
        tell application "Music"
            if player state is playing then
                set t to name of current track
                set a to artist of current track
                set l to ""
                try
                    set l to lyrics of current track
                end try
                return t & "|" & a & "|playing|" & l
            else if player state is paused then
                set t to name of current track
                set a to artist of current track
                set l to ""
                try
                    set l to lyrics of current track
                end try
                return t & "|" & a & "|paused|" & l
            else
                return "STOPPED"
            end if
        end tell
        """
    }()

    func togglePlayPause() {
        switch playerName {
        case "Spotify":
            runAsync("tell application \"Spotify\" to playpause")
        default:
            runAsync("tell application \"Music\" to playpause")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
    }

    func nextTrack() {
        switch playerName {
        case "Spotify":
            runAsync("tell application \"Spotify\" to next track")
        default:
            runAsync("tell application \"Music\" to next track")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
    }

    func previousTrack() {
        switch playerName {
        case "Spotify":
            runAsync("tell application \"Spotify\" to previous track")
        default:
            runAsync("tell application \"Music\" to previous track")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() }
    }

    private func runAsync(_ source: String) {
        Self.scriptQueue.async { _ = Self.runAppleScript(source) }
    }

    // 只在 scriptQueue 上调用。2 秒超时：播放器卡住时不至于把队列一直堵着。
    private nonisolated static func runAppleScript(_ source: String) -> String {
        guard let script = NSAppleScript(source: "with timeout of 2 seconds\n\(source)\nend timeout") else { return "" }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        guard error == nil else { return "" }
        return result.stringValue ?? ""
    }
}
