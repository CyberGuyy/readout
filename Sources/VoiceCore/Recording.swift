// Keeps what was heard, and the words the voice was given, so a strange noise can be looked into afterwards.
import AVFoundation

/// One reading: a sound file, and a text file beside it saying which voice was given what, and when.
@MainActor final class Recording {
    /// The sound comes in on the audio system's own thread.
    private final class Tape: @unchecked Sendable {
        private let lock = NSLock()
        private var file: AVAudioFile?, frames = 0.0, held = false
        init(_ url: URL) throws {
            file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
        }
        func add(_ b: AVAudioPCMBuffer) { lock.withLock { if !held, let file, (try? file.write(from: b)) != nil { frames += Double(b.frameLength) } } }
        func hold(_ on: Bool) { lock.withLock { held = on } }
        func end() { lock.withLock { file = nil } }   // letting go of the file is what finishes it
        var seconds: Double { lock.withLock { frames / 24_000 } }
    }
    private struct Entry { let at: Double, passage: Int, word: Int, speed: Double, clip: Clip }

    private let node: AVAudioNode, tape: Tape, sound: URL, words: URL, began = Date()
    private var entries: [Entry] = [], open = true

    init?(_ node: AVAudioNode, in folder: URL) {
        let name = Self.stamp.string(from: began), files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        Self.tidy(folder)
        var file = folder.appending(path: name + ".m4a"), n = 2
        while files.fileExists(atPath: file.path) { file = folder.appending(path: "\(name) (\(n)).m4a"); n += 1 }
        guard let t = try? Tape(file) else { return nil }
        self.node = node; tape = t; sound = file; words = file.deletingPathExtension().appendingPathExtension("txt")
        // After speeding up, so it's what the ears got and not only what the voice sent.
        node.installTap(onBus: 0, bufferSize: 2400, format: nil) { b, _ in t.add(b) }
    }

    func hold(_ on: Bool) { tape.hold(on) }   // a pause isn't worth recording
    func heard(_ clip: Clip, passage: Int, word: Int, speed: Double) {
        entries.append(Entry(at: tape.seconds, passage: passage, word: word, speed: speed, clip: clip)); write()
    }
    func close() {
        guard open else { return }
        open = false; node.removeTap(onBus: 0); tape.end()
        if entries.isEmpty || tape.seconds == 0 { for f in [sound, words] { try? FileManager.default.removeItem(at: f) } } else { write() }
    }

    private func write() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        var out = "\(Self.stamp.string(from: began)), version \(version)\n"
        for e in entries {
            out += String(format: "\n%d:%04.1f  passage %d, from word %d, played at %.1f×\n", Int(e.at) / 60, e.at.truncatingRemainder(dividingBy: 60), e.passage + 1, e.word + 1, e.speed)
            out += e.clip.log.map { $0 + "\n" }.joined()
        }
        try? out.write(to: words, atomically: true, encoding: .utf8)
    }

    // MARK: Where they're kept

    static let days = 30
    private static let stamp: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; return f }()
    /// Lets go of recordings older than a month. Goes by the name, so anything else put in the folder is left alone.
    static func tidy(_ folder: URL) {
        let old = Date().addingTimeInterval(-Double(days) * 86_400)
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where ["m4a", "txt"].contains(f.pathExtension) {
            let name = f.deletingPathExtension().lastPathComponent
            guard name.range(of: #"^[\d\- .]{19}( \(\d+\))?$"#, options: .regularExpression) != nil, let d = stamp.date(from: String(name.prefix(19))), d < old else { continue }
            try? FileManager.default.removeItem(at: f)
        }
    }
}
