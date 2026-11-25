import AppKit
import AVFoundation
import Foundation

// 双轨英文真人发音服务：优先播放本地缓存的有道美/英真人 MP3，断网自动退回系统 AVSpeechSynthesizer。
// 复用 ~/Library/Application Support/CET6HardCore/AudioCache/，与原独立 App 共享缓存。
@MainActor
final class VocabAudioService: NSObject, ObservableObject {
    static let shared = VocabAudioService()
    static let accentKey = "audioAccent"

    private let speechSynthesizer = AVSpeechSynthesizer()
    private var currentSound: NSSound?
    private let cacheDir: URL

    private override init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.cacheDir = appSupport.appendingPathComponent("CET6HardCore/AudioCache")
        super.init()
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    var preferredIsUK: Bool {
        UserDefaults.standard.string(forKey: Self.accentKey) == "uk"
    }

    func play(word: String, isUK: Bool? = nil) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return }

        let useUK = isUK ?? preferredIsUK
        let localFile = cacheFileURL(for: clean, isUK: useUK)

        if FileManager.default.fileExists(atPath: localFile.path) {
            playLocalFile(url: localFile, fallbackWord: clean, isUK: useUK)
            return
        }

        guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://dict.youdao.com/dictvoice?type=\(useUK ? 1 : 0)&audio=\(encoded)") else {
            fallbackSpeech(clean, isUK: useUK)
            return
        }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            if let data, data.count > 1024, error == nil {
                try? data.write(to: localFile, options: .atomic)
                Task { @MainActor [weak self] in
                    self?.playLocalFile(url: localFile, fallbackWord: clean, isUK: useUK)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.fallbackSpeech(clean, isUK: useUK)
                }
            }
        }.resume()
    }

    /// 预缓存下一张闪卡的音频，切卡时零延迟发声。
    func prefetch(word: String) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return }
        let useUK = preferredIsUK
        let localFile = cacheFileURL(for: clean, isUK: useUK)
        guard !FileManager.default.fileExists(atPath: localFile.path) else { return }
        guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://dict.youdao.com/dictvoice?type=\(useUK ? 1 : 0)&audio=\(encoded)") else {
            return
        }
        URLSession.shared.dataTask(with: url) { data, _, error in
            guard let data, data.count > 1024, error == nil else { return }
            try? data.write(to: localFile, options: .atomic)
        }.resume()
    }

    private func cacheFileURL(for cleanWord: String, isUK: Bool) -> URL {
        // 清理斜杠/非法文件名字符，避免带标点或短语写入失败。
        let safe = cleanWord.replacingOccurrences(of: #"[^a-z0-9\-']"#, with: "_", options: .regularExpression)
        let suffix = isUK ? "uk" : "us"
        return cacheDir.appendingPathComponent("\(safe)_\(suffix).mp3")
    }

    private func playLocalFile(url: URL, fallbackWord: String, isUK: Bool) {
        currentSound?.stop()
        if let sound = NSSound(contentsOf: url, byReference: true) {
            currentSound = sound
            sound.play()
        } else {
            fallbackSpeech(fallbackWord, isUK: isUK)
        }
    }

    private func fallbackSpeech(_ word: String, isUK: Bool) {
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: word)
        utterance.voice = AVSpeechSynthesisVoice(language: isUK ? "en-GB" : "en-US")
        utterance.rate = 0.5
        speechSynthesizer.speak(utterance)
    }
}
