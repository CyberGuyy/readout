// Readout's player, changed to queue: a new message waits its turn instead of cutting off the last one.
import AVFoundation
import SwiftUI

struct Clip { let buffer: AVAudioPCMBuffer; let speed: Double; let times: [Double]?; let fellBack: String? }

@MainActor final class Reader: ObservableObject {
    enum State: Equatable { case idle, playing, paused, message(String) }

    @Published private(set) var state: State = .idle { didSet { if (state == .playing) != (oldValue == .playing) { talking(state == .playing) } } }
    @Published private(set) var index = 0
    @Published private(set) var word = 0        // which word of the current clip is being heard
    @Published private(set) var queue: [Passage] = []
    @Published var notice: String?
    @Published var voices: [Voice] = Voice.kokoro
    @Published private(set) var voice: Voice
    @AppStorage("speed") var speed = Reader.readout?.object(forKey: "speed") as? Double ?? 1.2 { willSet { objectWillChange.send() } didSet { applySpeed() } }
    @AppStorage("usageMonth") private var usageMonth = ""
    @AppStorage("usageEleven") private var elevenCredits = 0
    var talking: (Bool) -> Void = { _ in }
    private(set) var started = Date.distantPast   // when the last clip began, for the checks

    private var trying: Voice?   // a voice being sampled in Settings, without choosing it
    private var cache: [Int: Task<Clip, Error>] = [:]
    private var run: Task<Void, Never>?
    private var ticker: Timer?
    private var playing: Clip?
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), stretch = AVAudioUnitTimePitch()
    var muted = false { didSet { engine.mainMixerNode.outputVolume = muted ? 0 : 1 } }
    static let speedRange = 0.7...2.5
    /// Until a voice is chosen here, it's whichever one Readout uses.
    static let readout = UserDefaults(suiteName: "local.readout.app")

    init() {
        let saved = UserDefaults.standard.data(forKey: "chosenVoice") ?? Self.readout?.data(forKey: "chosenVoice")
        voice = saved.flatMap { try? JSONDecoder().decode(Voice.self, from: $0) } ?? .standard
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
    func sample(_ v: Voice) { stop(); trying = v; begin(Script.passages("The tickets are open. Do you want the morning train, or the one after lunch?")) }
    /// Does the slow parts of a first sentence early, while it's still being typed: loading the wording rules, starting
    /// the sound, and opening the line to ElevenLabs.
    func warmUp() {
        if !warmed { warmed = true; Task.detached(priority: .userInitiated) { _ = Pronounce.text("Ready in 1 minute.") } }
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        if voice.engine == .kokoro { Task { try? await Kokoro.shared.ready() } }
        if voice.engine == .eleven, let key = Eleven.key, Date().timeIntervalSince(lineOpened) > 45 {
            lineOpened = Date()
            var r = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/models")!, timeoutInterval: 10); r.setValue(key, forHTTPHeaderField: "xi-api-key")
            URLSession.shared.dataTask(with: r).resume()
        }
        rest?.cancel()
        let w = DispatchWorkItem { [weak self] in if let self, self.state == .idle { self.engine.stop() } }   // gives the speakers back after a quiet minute
        rest = w; DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: w)
    }
    private var warmed = false, lineOpened = Date.distantPast, rest: DispatchWorkItem?
    func loadVoices() async {
        let eleven = (try? await Eleven.voices()) ?? voices.filter { $0.engine == .eleven }
        voices = Voice.kokoro + eleven + (Grok.key == nil ? [] : Voice.grok) + [.mac]
    }
    var usage: String? { usageMonth == Self.month && elevenCredits > 0 ? "Dive Radio has used \(elevenCredits.formatted()) ElevenLabs credits this month." : nil }
    private static var month: String { Date().formatted(.iso8601.year().month()) }

    // MARK: Controls

    /// Says it now, or after whatever is still being said.
    func add(_ new: [Passage]) {
        guard !new.isEmpty else { return }
        if trying == nil, state == .playing || state == .paused { queue += new; if state == .paused { resume() } } else { stop(); begin(new) }
    }
    func toggle() {
        if state == .playing { node.pause(); state = .paused } else { resume() }
    }
    func stop() { halt(); cache.values.forEach { $0.cancel() }; cache = [:]; queue = []; trying = nil; index = 0; notice = nil; state = .idle }
    func nudge(_ by: Double) { speed = min(max(((speed + by) * 10).rounded() / 10, Self.speedRange.lowerBound), Self.speedRange.upperBound) }

    private func begin(_ new: [Passage]) { queue = new; play(from: 0) }
    private func resume() {
        guard state == .paused else { return }
        if engine.isRunning, playing != nil { node.play(); state = .playing } else { play(from: index) }
    }
    private func halt() { run?.cancel(); run = nil; ticker?.invalidate(); node.stop(); playing = nil }
    private func applySpeed() { if let p = playing { stretch.rate = Float(speed / p.speed) } }

    // MARK: Playback

    private func play(from i: Int) {
        halt()
        index = i; word = 0; state = .playing
        run = Task { [weak self] in
            var at = i
            while let self, !Task.isCancelled, at < self.queue.count {   // the queue can grow while this runs
                self.index = at; self.word = 0
                let current = self.fetch(at)
                for ahead in 1...3 where at + ahead < self.queue.count { _ = self.fetch(at + ahead) }
                do {
                    let clip = try await current.value
                    if Task.isCancelled { return }
                    self.notice = clip.fellBack
                    try await self.sound(clip)
                } catch {
                    if !Task.isCancelled { self.stop(); self.state = .message(error.localizedDescription) }
                    return
                }
                self.cache[at] = nil
                at += 1
            }
            if let self, !Task.isCancelled { let n = self.notice; self.stop(); self.notice = n; self.warmUp() }
        }
    }

    private func sound(_ clip: Clip) async throws {
        if !engine.isRunning { engine.prepare(); try engine.start() }
        playing = clip; started = Date()
        applySpeed()
        node.stop()   // restarts the player's clock, which the word marker reads
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            node.scheduleBuffer(clip.buffer, completionCallbackType: .dataPlayedBack) { _ in done.resume() }
            if state == .playing { node.play() }
            tick()
        }
    }

    private func fetch(_ i: Int) -> Task<Clip, Error> {
        if let t = cache[i] { return t }
        let p = queue[i], v = trying ?? voice, range = v.speeds, want = min(max(speed, range.lowerBound), range.upperBound)
        let before = i > 0 ? queue[i - 1].text : nil, after = i + 1 < queue.count ? queue[i + 1].text : nil
        let t = Task { () -> Clip in
            do {
                let r = try await self.render(p.text, v, want, before, after)
                return Clip(buffer: self.rest(r.0, p.pause, want), speed: want, times: r.1, fellBack: nil)
            } catch {
                try Task.checkCancellation()
                var why = error is VoiceError ? error.localizedDescription : "\(v.engine.name) couldn't be reached"
                if v.engine != .kokoro, v.engine != .mac, let r = try? await self.render(p.text, .standard, want) {
                    return Clip(buffer: self.rest(r.0, p.pause, want), speed: want, times: r.1, fellBack: why + ", so this is \(Voice.standard.name) instead.")
                }
                if v.engine == .kokoro, !(error is VoiceError) { why = "This voice isn't ready yet" }
                return Clip(buffer: self.rest(try await MacVoice.speak(Pronounce.text(p.text)), p.pause, 1), speed: 1, times: nil, fellBack: why + ", so this is the Mac's voice.")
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
        let (buffer, times): (AVAudioPCMBuffer, [Double]?)
        switch v.engine {
        case .kokoro: (buffer, times) = try await Kokoro.shared.speak(text, voice: v.key, speed: speed)
        case .mac: (buffer, times) = (try await MacVoice.speak(text), nil)
        case .grok: (buffer, times) = (try await Grok.speak(text, voice: v.key, speed: speed), nil)
        case .eleven:
            let r = try await Eleven.speak(text, voice: v.key, turbo: v.turbo, speed: speed, before: before.map(Pronounce.text), after: after.map(Pronounce.text))
            if usageMonth != Self.month { usageMonth = Self.month; elevenCredits = 0 }
            elevenCredits += r.credits
            (buffer, times) = (r.0, r.times)
        }
        return (buffer, Timing.carry(written, text, times ?? Timing.guess(text, Double(buffer.frameLength) / 24_000)))
    }

    /// Works out which word is being heard.
    private func tick() {
        ticker?.invalidate()
        guard let clip = playing, index < queue.count else { return }
        let starts = clip.times ?? Timing.guess(queue[index].text, Double(clip.buffer.frameLength) / 24_000)
        let late = engine.outputNode.presentationLatency   // Bluetooth headphones play a moment late
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .playing, let r = self.node.lastRenderTime, let p = self.node.playerTime(forNodeTime: r) else { return }
                let heard = Double(p.sampleTime) / 24_000 - (late - 0.04) * self.speed / clip.speed
                let now = max(0, (starts.firstIndex { $0 > heard } ?? starts.count) - 1)
                if now != self.word { self.word = now }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }
}
