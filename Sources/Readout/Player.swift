// Fetches clips a little ahead of time and plays them, with live speed, pause and skip.
import AVFoundation
import SwiftUI

struct Clip { let buffer: AVAudioPCMBuffer; let speed: Double; let times: [Double]?; let fellBack: String? }

@MainActor final class Reader: ObservableObject {
    enum State: Equatable { case idle, looking, playing, paused, finished, message(String) }

    @Published var state: State = .idle
    @Published var line = ""
    @Published var index = 0
    @Published var clips: [String] = []
    @Published var notice: String?
    var follow: (Cue?) -> Void = { _ in }   // told which words on screen are being spoken, or nil when there are none
    private var spots: [[Spot?]] = [], pauses: [Double] = []
    @Published var voices: [Voice] = Voice.kokoro
    @Published private(set) var voice: Voice
    @AppStorage("speed") var speed = 1.5 { willSet { objectWillChange.send() } didSet { applySpeed() } }
    @AppStorage("usageMonth") private var usageMonth = ""
    @AppStorage("usageGrok") private var grokCharacters = 0
    @AppStorage("usageEleven") private var elevenCredits = 0

    private var trying: Voice?   // a voice being sampled in Settings, without choosing it
    private var cache: [Int: Task<Clip, Error>] = [:]
    private var run: Task<Void, Never>?
    private var ticker: Timer?
    private var playing: Clip?
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), stretch = AVAudioUnitTimePitch()
    var muted = false { didSet { engine.mainMixerNode.outputVolume = muted ? 0 : 1 } }
    static let speedRange = 0.7...2.5

    init() {
        voice = UserDefaults.standard.data(forKey: "chosenVoice").flatMap { try? JSONDecoder().decode(Voice.self, from: $0) } ?? .standard
        engine.attach(node); engine.attach(stretch)
        engine.connect(node, to: stretch, format: audioFormat)
        engine.connect(stretch, to: engine.mainMixerNode, format: audioFormat)
        // Plugging in or taking out headphones stops the engine; pick the clip up again.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.state == .playing { self.play(from: self.index) } }
        }
    }

    func choose(_ v: Voice) {
        voice = v; cache.removeAll()
        UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: "chosenVoice")
        warmUp()
    }
    func sample(_ v: Voice) {
        start(["The build is done and all the checks pass. One thing needs you: should I delete the old backups, or keep them until Friday?"], with: v)
    }
    /// Loads the on-device voice ahead of the first sentence.
    func warmUp() { if voice.engine == .kokoro { Task { try? await Kokoro.shared.ready() } } }

    func loadVoices() async {
        let eleven = (try? await Eleven.voices()) ?? voices.filter { $0.engine == .eleven }
        voices = Voice.kokoro + eleven + (Grok.key == nil ? [] : Voice.grok) + [.mac]
    }

    var usage: String? {
        guard usageMonth == Self.month else { return nil }
        var parts: [String] = []
        if elevenCredits > 0 { parts.append("\(elevenCredits.formatted()) ElevenLabs credits") }
        if grokCharacters > 0 { parts.append(String(format: "about $%.2f on Grok", Double(grokCharacters) * 15 / 1_000_000)) }
        return parts.isEmpty ? nil : "Used this month: " + parts.joined(separator: " and ") + "."
    }
    private static var month: String { Date().formatted(.iso8601.year().month()) }

    // MARK: Controls

    func start(_ new: [String], with v: Voice? = nil) { start(new.map { Passage(text: $0) }, with: v) }
    func start(_ new: [Passage], with v: Voice? = nil) {
        trying = v
        halt(); cache.values.forEach { $0.cancel() }; cache = [:]
        clips = new.map(\.text); spots = new.map(\.spots); pauses = new.map(\.pause); notice = nil
        play(from: 0)
    }
    func pause() { guard state == .playing else { return }; node.pause(); state = .paused }   // the ticker carries on, so the marker stays put while David scrolls
    func resume() {
        guard state == .paused else { return }
        if engine.isRunning, playing != nil { node.play(); state = .playing } else { play(from: index) }
    }
    func toggle() { state == .playing ? pause() : (state == .finished ? play(from: 0) : resume()) }
    func skip(_ by: Int) {
        guard !clips.isEmpty else { return }
        let to = index + by
        if to >= clips.count { finish() } else { play(from: max(0, to)) }
    }
    func close() { halt(); cache.values.forEach { $0.cancel() }; cache = [:]; clips = []; state = .idle }
    func say(_ message: String) { halt(); clips = []; state = .message(message) }
    func nudge(_ by: Double) { speed = min(max(((speed + by) * 10).rounded() / 10, Self.speedRange.lowerBound), Self.speedRange.upperBound) }

    private func halt() { run?.cancel(); run = nil; ticker?.invalidate(); node.stop(); playing = nil; follow(nil) }
    private func finish() { halt(); state = .finished; line = "Done" }
    private func applySpeed() { if let p = playing { stretch.rate = Float(speed / p.speed) } }

    // MARK: Playback

    private func play(from i: Int) {
        halt()
        index = i; state = .playing; line = Script.sentences(clips[i]).first ?? clips[i]
        run = Task { [weak self] in
            var at = i
            while let self, !Task.isCancelled, at < self.clips.count {
                self.index = at
                let current = self.fetch(at)
                for ahead in 1...3 where at + ahead < self.clips.count { _ = self.fetch(at + ahead) }
                do {
                    let clip = try await current.value
                    if Task.isCancelled { return }
                    if let why = clip.fellBack { self.notice = why }
                    try await self.sound(clip)
                } catch {
                    if !Task.isCancelled { self.cache[at] = nil; self.say(error.localizedDescription) }
                    return
                }
                at += 1
            }
            if let self, !Task.isCancelled { self.finish() }
        }
    }

    private func sound(_ clip: Clip) async throws {
        if !engine.isRunning { engine.prepare(); try engine.start() }
        playing = clip
        applySpeed()
        // The line tracker needs positions relative to this clip, so restart the player's clock.
        node.stop()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            node.scheduleBuffer(clip.buffer, completionCallbackType: .dataPlayedBack) { _ in done.resume() }
            if state == .playing { node.play() }
            tick()
        }
    }

    private func fetch(_ i: Int) -> Task<Clip, Error> {
        if let t = cache[i] { return t }
        let text = clips[i], pause = i < pauses.count ? pauses[i] : 0, v = trying ?? voice
        let before = i > 0 ? clips[i - 1] : nil, after = i + 1 < clips.count ? clips[i + 1] : nil
        let range = v.speeds, want = min(max(speed, range.lowerBound), range.upperBound)
        let t = Task { () -> Clip in
            do {
                let r = try await self.render(text, v, want, before, after)
                return Clip(buffer: self.rest(r.0, pause, want), speed: want, times: r.1, fellBack: nil)
            } catch {
                try Task.checkCancellation()
                var why = error is VoiceError ? error.localizedDescription : "\(v.engine.name) couldn't be reached"
                if v.engine != .kokoro, v.engine != .mac, let r = try? await self.render(text, .standard, want) {
                    return Clip(buffer: self.rest(r.0, pause, want), speed: want, times: r.1, fellBack: why + ", so this is \(Voice.standard.name) instead.")
                }
                if v.engine == .kokoro, !(error is VoiceError) { why = "This voice isn't ready yet" }
                return Clip(buffer: self.rest(try await MacVoice.speak(Pronounce.text(text)), pause, 1), speed: 1, times: nil, fellBack: why + ", so this is the Mac's voice.")
            }
        }
        cache[i] = t
        return t
    }

    /// Adds silence after a clip, long enough that it's still a real pause at the chosen speed.
    private func rest(_ b: AVAudioPCMBuffer, _ seconds: Double, _ rendered: Double) -> AVAudioPCMBuffer {
        let extra = AVAudioFrameCount(seconds * speed / rendered * 24_000), n = Int(b.frameLength)
        guard extra > 0, let out = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: b.frameLength + extra) else { return b }
        out.frameLength = b.frameLength + extra
        out.floatChannelData![0].update(from: b.floatChannelData![0], count: n)
        (out.floatChannelData![0] + n).update(repeating: 0, count: Int(extra))
        return out
    }

    private func render(_ written: String, _ v: Voice, _ speed: Double, _ before: String? = nil, _ after: String? = nil) async throws -> (AVAudioPCMBuffer, [Double]?) {
        let text = Pronounce.text(written)
        let (buffer, times) = try await speak(text, v, speed, before.map(Pronounce.text), after.map(Pronounce.text))
        return (buffer, Timing.carry(written, text, times ?? Timing.guess(text, Double(buffer.frameLength) / 24_000)))
    }

    private func speak(_ text: String, _ v: Voice, _ speed: Double, _ before: String?, _ after: String?) async throws -> (AVAudioPCMBuffer, [Double]?) {
        switch v.engine {
        case .kokoro: return try await Kokoro.shared.speak(text, voice: v.key, speed: speed)
        case .mac: return (try await MacVoice.speak(text), nil)
        case .eleven:
            let (b, times, credits) = try await Eleven.speak(text, voice: v.key, turbo: v.turbo, speed: speed, before: before, after: after)
            count { elevenCredits += credits }
            return (b, times)
        case .grok:
            let b = try await Grok.speak(text, voice: v.key, speed: speed)
            count { grokCharacters += text.count }
            return (b, nil)
        }
    }

    private func count(_ add: () -> Void) {
        if usageMonth != Self.month { usageMonth = Self.month; grokCharacters = 0; elevenCredits = 0 }
        add()
    }

    /// Works out which word is being heard, then shows its sentence in the player and marks it on screen.
    private func tick() {
        ticker?.invalidate()
        guard let clip = playing, index < clips.count else { return }
        let text = clips[index], places = index < spots.count ? spots[index] : []
        let starts = clip.times ?? Timing.guess(text, Double(clip.buffer.frameLength) / 24_000)
        var lines: [String] = [], cues: [(words: [Spot], at: Int)?] = []
        for s in Script.sentences(text) {
            let first = lines.count, n = Match.words(s).count
            let mine = (first..<first + n).map { $0 < places.count ? places[$0] : nil }, known = mine.compactMap { $0 }
            for i in 0..<n { lines.append(s); cues.append(known.count == n ? (known, i) : nil) }
        }
        // Bluetooth headphones play a moment late, so the marker waits for them.
        let late = engine.outputNode.presentationLatency
        var word = 0
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state == .playing, let r = self.node.lastRenderTime, let p = self.node.playerTime(forNodeTime: r) {
                    let heard = Double(p.sampleTime) / 24_000 - (late - 0.04) * self.speed / clip.speed
                    word = max(0, (starts.firstIndex { $0 > heard } ?? starts.count) - 1)
                    if word < lines.count, self.line != lines[word] { self.line = lines[word] }
                }
                self.follow((word < cues.count ? cues[word] : nil).map { Cue(words: $0.words, at: $0.at, paused: self.state == .paused) })
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }
}
