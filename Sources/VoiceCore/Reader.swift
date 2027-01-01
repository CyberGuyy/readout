// Fetches clips a little ahead of time and plays them, with live speed, pause and skip.
import AVFoundation
import SwiftUI

/// One passage's sound. It can be played while the end of it is still being made.
@MainActor final class Clip {
    var parts: [AVAudioPCMBuffer] = [], speed: Double
    var times: [Double]?        // when each word starts; infinity for words that haven't arrived
    var fellBack: String?
    var wanted = false          // someone is waiting for this one, rather than it being fetched ahead
    var done = false, problem: Error?, filling: Task<Void, Never>?
    init(speed: Double) { self.speed = speed }
    var length: Double { parts.reduce(0) { $0 + Double($1.frameLength) } / 24_000 }
    var settled: Bool { done || problem != nil }
    /// Half a second in hand covers the gaps between pieces arriving.
    func ready(at speed: Double, word: Int) -> Bool {
        if done { return true }
        guard word > 0 else { return length * self.speed / speed >= 0.5 }
        return begins(word).map { (length - $0) * self.speed / speed >= 0.5 } ?? false
    }
    /// How many seconds in a word starts, a touch early so its first sound isn't cut. Nil until that's known.
    func begins(_ word: Int) -> Double? {
        guard word > 0 else { return 0 }
        guard let t = times, t.indices.contains(word), t[word].isFinite else { return done ? 0 : nil }
        return max(0, t[word] - 0.04)
    }
}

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
    private var cache: [Int: Clip] = [:]
    private var run: Task<Void, Never>?
    private var ticker: Timer?
    private var playing: Clip?
    private var queued = 0.0, gap = 0.0   // frames given to the player, and frames it spent waiting for more
    private var opening = 0.0             // seconds of the current clip passed over, to start at a later word
    package var waited: Double { gap / 24_000 }           // seconds of the current clip spent waiting for more of it, for the checks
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
        for (i, c) in cache where i != index { c.filling?.cancel(); cache[i] = nil }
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

    package func start(_ new: [Passage], at i: Int = 0, word: Int = 0) { begin(new, with: nil, at: i, word: word) }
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
    package func jump(to i: Int, word: Int = 0) { if queue.indices.contains(i) { play(from: i, word: word) } }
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

    private func clear() { halt(); cache.values.forEach { $0.filling?.cancel() }; cache = [:]; queue = []; index = 0; word = 0; trying = nil; notice = nil }
    private func begin(_ new: [Passage], with v: Voice?, at i: Int = 0, word: Int = 0) {
        clear(); trying = v; queue = new
        new.isEmpty ? stop() : play(from: min(i, new.count - 1), word: word)
    }
    private func halt() { run?.cancel(); run = nil; ticker?.invalidate(); node.stop(); playing = nil; heard() }
    private func finish() {
        let n = notice
        if lingers, trying == nil { halt(); state = .finished } else { stop(); notice = n }
        settle()
    }
    private func applySpeed() { if let p = playing { stretch.rate = Float(speed / p.speed) } }

    // MARK: Playback

    private func play(from i: Int, word first: Int = 0) {
        halt()
        index = i; word = first; state = .playing
        run = Task { [weak self] in
            var at = i
            while let self, !Task.isCancelled, at < self.queue.count {   // the queue can grow while this runs
                let from = at == i ? first : 0
                self.index = at; self.word = from
                let clip = self.fetch(at); clip.wanted = true
                for ahead in 1...3 where at + ahead < self.queue.count { _ = self.fetch(at + ahead) }
                do {
                    while !clip.ready(at: self.speed, word: from) {
                        if let p = clip.problem { throw p }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    if Task.isCancelled { return }
                    self.notice = clip.fellBack
                    try await self.sound(clip, from: clip.begins(from) ?? 0)
                } catch {
                    if !Task.isCancelled { self.say(error.localizedDescription) }
                    return
                }
                at += 1
            }
            if let self, !Task.isCancelled { self.finish() }
        }
    }

    private func sound(_ clip: Clip, from seconds: Double) async throws {
        if !engine.isRunning { engine.prepare(); try engine.start() }
        playing = clip; started = Date()
        applySpeed()
        node.stop()   // restarts the player's clock, which the word marker reads
        queued = 0; gap = 0; opening = seconds
        tick()
        var next = 0, skip = Int(seconds * 24_000), begun = false
        /// What's left of a piece once the part before the first word is taken off.
        func rest(_ b: AVAudioPCMBuffer, last: Bool = false) -> AVAudioPCMBuffer? {
            let n = Int(b.frameLength), off = last ? min(skip, n - 1) : skip
            if off <= 0 { return b }
            skip -= min(off, n)
            guard off < n, let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(n - off)) else { return last ? b : nil }
            c.frameLength = AVAudioFrameCount(n - off)
            c.floatChannelData![0].update(from: b.floatChannelData![0] + off, count: n - off)
            return c
        }
        func go() { if !begun, state == .playing { begun = true; node.play() } }
        while !(clip.done && next == clip.parts.count - 1) {
            if next < clip.parts.count {
                let b = rest(clip.parts[next]); next += 1
                if let b { push(b) {}; go() }
            } else {
                if let p = clip.problem { throw p }
                try await Task.sleep(for: .milliseconds(10)); try Task.checkCancellation()
            }
        }
        await withCheckedContinuation { (over: CheckedContinuation<Void, Never>) in
            push(rest(clip.parts[next], last: true)!) { over.resume() }
            go()
        }
    }

    private func push(_ b: AVAudioPCMBuffer, played: @escaping @Sendable () -> Void) {
        // If the sound ran out before this arrived, the player's clock kept counting. The words shouldn't.
        if node.isPlaying, let t = clock { gap += max(0, t - gap - queued) }
        queued += Double(b.frameLength)
        node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { _ in played() }
    }
    private var clock: Double? { node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0) }.map { Double($0.sampleTime) } }

    private func fetch(_ i: Int) -> Clip {
        if let c = cache[i] { return c }
        let p = queue[i], v = trying ?? voice, range = v.speeds, want = min(max(speed, range.lowerBound), range.upperBound)
        let before = i > 0 ? queue[i - 1].text : nil, after = i + 1 < queue.count ? queue[i + 1].text : nil
        let clip = Clip(speed: want), earlier = cache[i - 1]
        cache[i] = clip
        clip.filling = Task {
            do {
                // This Mac makes one clip at a time, so clips fetched ahead mustn't slow down the one being waited for.
                if v.engine == .kokoro { while !clip.wanted, let e = earlier, !e.settled { try await Task.sleep(for: .milliseconds(20)) } }
                try await self.fill(clip, p.text, v, before, after)
                clip.parts.append(self.silence(p.pause, clip.speed))
                clip.done = true
            } catch { clip.problem = error }
        }
        return clip
    }

    /// Makes the clip in the voice asked for, or failing that in one that works.
    private func fill(_ clip: Clip, _ text: String, _ v: Voice, _ before: String?, _ after: String?) async throws {
        do { try await render(text, v, into: clip, before, after) } catch {
            try Task.checkCancellation()
            var why = error is VoiceError ? error.localizedDescription : "\(v.engine.name) couldn't be reached"
            // If it broke off halfway, carry on from the word it was in.
            let words = Match.words(text).map(\.text), here = clip.times.map { $0.firstIndex(of: .infinity) ?? words.count } ?? 0
            let from = max(0, here - 1)
            let known = Array((clip.times ?? []).prefix(from)), rest = from == 0 ? text : words[from...].joined(separator: " ")
            func tell(_ s: String) { clip.fellBack = s; if playing === clip { notice = s } }
            if v.engine != .kokoro, v.engine != .mac {
                do {
                    try await render(rest, .standard, into: clip, after: known)
                    return tell(why + ", so this is \(Voice.standard.name) instead.")
                } catch { try Task.checkCancellation() }
            }
            if v.engine == .kokoro, !(error is VoiceError) { why = "This voice isn't ready yet" }
            if clip.parts.isEmpty { clip.speed = 1 }
            try await render(rest, .mac, into: clip, after: known)
            tell(why + ", so this is the Mac's voice.")
        }
    }

    /// The silence after a clip, long enough that it's still a real pause at the chosen speed.
    private func silence(_ seconds: Double, _ rendered: Double) -> AVAudioPCMBuffer {
        let n = AVAudioFrameCount(max(0.01, seconds * speed / rendered) * 24_000), b = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: n)!
        b.frameLength = n
        b.floatChannelData![0].update(repeating: 0, count: Int(n))
        return b
    }

    /// Adds the sound of `written` to the clip as it's made. `known`: the times of the words already there.
    private func render(_ written: String, _ v: Voice, into clip: Clip, _ before: String? = nil, _ next: String? = nil, after known: [Double] = []) async throws {
        let text = Pronounce.text(written), count = Match.words(text).count, start = clip.length
        func carried(_ t: [Double]) -> [Double]? { Timing.carry(written, text, t).map { known + $0.map { $0 + start } } }
        var all: [Double]?
        func got(_ p: Snippet) {
            clip.parts.append(p.buffer); elevenCredits += p.credits
            all = p.words
            clip.times = p.words.flatMap { carried($0 + Array(repeating: .infinity, count: max(0, count - $0.count))) }
        }
        if usageMonth != Self.month { usageMonth = Self.month; grokCharacters = 0; elevenCredits = 0 }
        switch v.engine {
        case .kokoro where clip.wanted: try await Kokoro.shared.stream(text, voice: v.key, speed: clip.speed, got: got)
        case .kokoro: let r = try await Kokoro.shared.speak(text, voice: v.key, speed: clip.speed); got(Snippet(buffer: r.buffer, words: r.times))
        case .mac: got(Snippet(buffer: try await MacVoice.speak(text), words: nil))
        case .eleven:
            try await Eleven.stream(text, voice: v.key, turbo: v.turbo, speed: clip.speed, before: before.map(Pronounce.text), after: next.map(Pronounce.text), got: got)
        case .grok:
            got(Snippet(buffer: try await Grok.speak(text, voice: v.key, speed: clip.speed), words: nil))
            grokCharacters += text.count
        }
        try Task.checkCancellation()
        if all?.count != count { clip.times = carried(Timing.guess(text, clip.length - start)) }
    }

    /// Works out which word is being heard.
    private func tick() {
        ticker?.invalidate()
        guard let clip = playing, index < queue.count else { return }
        let text = queue[index].text
        let late = engine.outputNode.presentationLatency   // Bluetooth headphones play a moment late
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state == .playing, let t = self.clock {
                    let heard = self.opening + min(t - self.gap, self.queued) / 24_000 - (late - 0.04) * self.speed / clip.speed
                    // Until the times are known, go by how long this much text usually takes.
                    let starts = clip.times ?? Timing.guess(text, clip.done ? clip.length : max(clip.length, Double(text.count) / 15 / clip.speed))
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
