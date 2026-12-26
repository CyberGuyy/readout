// Fetches clips a little ahead of time and plays them, with live speed, pause and skip.
import AVFoundation
import SwiftUI

struct Clip { let buffer: AVAudioPCMBuffer; let speed: Double; let times: [Double]?; let fellBack: String? }

@MainActor package final class Reader: ObservableObject {
    package enum State: Equatable { case idle, looking, playing, paused, finished, message(String) }

    @Published package private(set) var state: State = .idle {
        didSet { if (state == .playing) != (oldValue == .playing) { talking(state == .playing) } }
    }
    @Published package private(set) var queue: [Passage] = []
    @Published package private(set) var index = 0
    @Published package private(set) var word = 0          // which word of the current clip is being heard
    @Published package private(set) var notice: String?   // why it isn't the voice that was asked for
    @Published package private(set) var voices: [Voice] = Voice.kokoro
    @Published package private(set) var voice: Voice
    @Published package private(set) var trying: Voice?    // a voice being sampled in Settings, without choosing it
    @AppStorage package var speed: Double { willSet { objectWillChange.send() } didSet { applySpeed() } }
    @AppStorage("usageMonth") private var usageMonth = ""
    @AppStorage("usageGrok") private var grokCharacters = 0
    @AppStorage("usageEleven") private var elevenCredits = 0

    package var talking: (Bool) -> Void = { _ in }
    package var heard: () -> Void = {}                    // many times a second while there's a word to follow, and once when there isn't
    package var sounding: Bool { playing != nil }
    package private(set) var started = Date.distantPast   // when the last clip began, for the checks
    package var muted = false { didSet { engine.mainMixerNode.outputVolume = muted ? 0 : 1 } }
    package var quiet = 60.0                              // seconds of silence before it lets go of the speakers
    package var awake: Bool { engine.isRunning }

    private let lingers: Bool
    private var cache: [Int: Task<Clip, Error>] = [:]
    private var run: Task<Void, Never>?
    private var ticker: Timer?
    private var playing: Clip?
    private var warmed = false, lineOpened = Date.distantPast, rest: DispatchWorkItem?
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), stretch = AVAudioUnitTimePitch()
    private static let speedRange = 0.7...2.5

    /// `lingers`: stay on "finished" at the end, with everything still there to replay, instead of clearing.
    /// `borrowing`: settings to start from until some are chosen here.
    package init(lingers: Bool, speed: Double, borrowing other: UserDefaults? = nil) {
        self.lingers = lingers
        _speed = AppStorage(wrappedValue: other?.object(forKey: "speed") as? Double ?? speed, "speed")
        voice = (UserDefaults.standard.data(forKey: "chosenVoice") ?? other?.data(forKey: "chosenVoice"))
            .flatMap { try? JSONDecoder().decode(Voice.self, from: $0) } ?? .standard
        engine.attach(node); engine.attach(stretch)
        engine.connect(node, to: stretch, format: audioFormat)
        engine.connect(stretch, to: engine.mainMixerNode, format: audioFormat)
        // Plugging in or taking out headphones stops the engine; pick the clip up again.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state == .playing { self.play(from: self.index) } else if self.state == .paused { self.halt() }
            }
        }
    }

    // MARK: Voices

    package func choose(_ v: Voice) {
        guard v.id != voice.id else { return }
        voice = v
        UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: "chosenVoice")
        // The clip being heard finishes; everything after it is in the new voice.
        for (i, t) in cache where i != index { t.cancel(); cache[i] = nil }
        warmUp()
    }
    package func sample(_ v: Voice) {
        if trying == v { stop(); return }
        begin([Passage("The build is done and all the checks pass."), Passage("Should I delete the old backups, or keep them until Friday?")], with: v)
    }
    package func loadVoices() async {
        let eleven = (try? await Eleven.voices()) ?? voices.filter { $0.engine == .eleven }
        voices = Voice.kokoro + eleven + (Grok.key == nil ? [] : Voice.grok) + [.mac]
    }

    /// Does the slow parts of a first sentence early: loading the wording rules and the on-device voice,
    /// starting the sound, and opening the line to ElevenLabs.
    package func warmUp() {
        if !warmed { warmed = true; Task.detached(priority: .userInitiated) { _ = Pronounce.text("Ready in 1 minute.") } }
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        if voice.engine == .kokoro { Task { try? await Kokoro.shared.ready() } }
        if voice.engine == .eleven, let key = Eleven.key, Date().timeIntervalSince(lineOpened) > 45 {
            lineOpened = Date()
            var r = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/models")!, timeoutInterval: 10); r.setValue(key, forHTTPHeaderField: "xi-api-key")
            URLSession.shared.dataTask(with: r).resume()
        }
        settle()
    }

    /// A running engine keeps the speakers and the Mac awake, so it's let go after a quiet minute, paused or not.
    /// Carrying on after that starts the current clip again.
    private func settle() {
        rest?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.state != .playing, self.state != .looking else { return }
            if self.state == .paused { self.halt() }
            self.engine.stop()
        }
        rest = w; DispatchQueue.main.asyncAfter(deadline: .now() + quiet, execute: w)
    }

    package var usage: String? {
        guard usageMonth == Self.month else { return nil }
        var parts: [String] = []
        if elevenCredits > 0 { parts.append("\(elevenCredits.formatted()) ElevenLabs credits") }
        if grokCharacters > 0 { parts.append(String(format: "about $%.2f on Grok", Double(grokCharacters) * 15 / 1_000_000)) }
        return parts.isEmpty ? nil : "Used this month: " + parts.joined(separator: " and ") + "."
    }
    private static var month: String { Date().formatted(.iso8601.year().month()) }

    // MARK: Controls

    package func start(_ new: [Passage]) { begin(new, with: nil) }
    /// Says it now, or after whatever is still being said.
    package func add(_ new: [Passage]) {
        guard !new.isEmpty else { return }
        if trying == nil, state == .playing || state == .paused { queue += new; resume() } else { begin(new, with: nil) }
    }
    package func pause() { guard state == .playing else { return }; node.pause(); state = .paused; settle() }   // the ticker carries on, so the marker stays put while the page scrolls
    package func resume() {
        guard state == .paused else { return }
        if engine.isRunning, playing != nil { node.play(); state = .playing } else { play(from: index) }
    }
    package func toggle() { state == .playing ? pause() : state == .finished ? play(from: 0) : resume() }
    package func jump(to i: Int) { if queue.indices.contains(i) { play(from: i) } }
    package func skip(_ by: Int) {
        guard !queue.isEmpty else { return }
        // Like any player: the first press goes back to the start of this bit, the next to the one before.
        let to = by < 0 && state != .finished && word > 5 ? index : index + by
        if to >= queue.count { finish() } else { play(from: max(0, to)) }
    }
    package func stop() { clear(); state = .idle }
    package func look() { clear(); state = .looking }
    package func say(_ message: String) { clear(); state = .message(message); settle() }
    package func nudge(_ by: Double) { speed = min(max(((speed + by) * 10).rounded() / 10, Self.speedRange.lowerBound), Self.speedRange.upperBound) }

    private func clear() { halt(); cache.values.forEach { $0.cancel() }; cache = [:]; queue = []; index = 0; word = 0; trying = nil; notice = nil }
    private func begin(_ new: [Passage], with v: Voice?) {
        clear(); trying = v; queue = new
        new.isEmpty ? stop() : play(from: 0)
    }
    private func halt() { run?.cancel(); run = nil; ticker?.invalidate(); node.stop(); playing = nil; heard() }
    private func finish() {
        let n = notice
        if lingers, trying == nil { halt(); state = .finished } else { stop(); notice = n }
        settle()
    }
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
                    if !Task.isCancelled { self.say(error.localizedDescription) }
                    return
                }
                at += 1
            }
            if let self, !Task.isCancelled { self.finish() }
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
        if usageMonth != Self.month { usageMonth = Self.month; grokCharacters = 0; elevenCredits = 0 }
        switch v.engine {
        case .kokoro: (buffer, times) = try await Kokoro.shared.speak(text, voice: v.key, speed: speed)
        case .mac: (buffer, times) = (try await MacVoice.speak(text), nil)
        case .eleven:
            let r = try await Eleven.speak(text, voice: v.key, turbo: v.turbo, speed: speed, before: before.map(Pronounce.text), after: after.map(Pronounce.text))
            elevenCredits += r.credits
            (buffer, times) = (r.0, r.times)
        case .grok:
            (buffer, times) = (try await Grok.speak(text, voice: v.key, speed: speed), nil)
            grokCharacters += text.count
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
                guard let self else { return }
                if self.state == .playing, let r = self.node.lastRenderTime, let p = self.node.playerTime(forNodeTime: r) {
                    let heard = Double(p.sampleTime) / 24_000 - (late - 0.04) * self.speed / clip.speed
                    let now = max(0, (starts.firstIndex { $0 > heard } ?? starts.count) - 1)
                    if now != self.word { self.word = now }
                }
                self.heard()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }
}
