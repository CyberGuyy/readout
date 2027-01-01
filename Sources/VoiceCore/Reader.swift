// Fetches clips a little ahead of time and plays them, with live speed, pause and skip.
import AVFoundation
import SwiftUI

/// One passage's sound. It can be played while the end of it is still being made.
@MainActor final class Clip {
    var parts: [AVAudioPCMBuffer] = [], speed: Double
    var times: [Double]?        // when each word starts; infinity for words that haven't arrived
    var fellBack: String?
    var log: [String] = []      // which voice was given what, for the recording
    var wanted = false          // someone is waiting for this one, rather than it being fetched ahead
    var done = false, problem: Error?, filling: Task<Void, Never>?
    let first: Int              // the word it starts at, when that isn't the start of the passage
    private var quiet: [AVAudioPCMBuffer] = []
    init(speed: Double, first: Int = 0) { self.speed = speed; self.first = first }
    /// Voices end each clip with up to 0.7 seconds of nothing, which on top of the pause after it sounds like they've
    /// lost their place. So silence is held back until there's sound after it, and dropped if there never is.
    func add(_ b: AVAudioPCMBuffer) {
        let s = b.floatChannelData![0], n = Int(b.frameLength)
        // By the loudness of each 10 ms, since some end on a tick too faint to hear.
        func silent(_ from: Int, _ to: Int) -> Bool { (from..<to).reduce(Float(0)) { $0 + s[$1] * s[$1] } < Float(to - from) * 0.002 * 0.002 }
        var end = n; while end > 0, silent(max(0, end - 240), end) { end = max(0, end - 240) }
        guard end > 0 else { quiet.append(b); return }
        parts += quiet; quiet = []
        end = min(n, end + 720)   // 30 ms for the last sound to fade
        if let a = b.part(0, end) { parts.append(a) }
        if let z = b.part(end, n) { quiet = [z] }
    }
    func close(_ pause: AVAudioPCMBuffer) { quiet = []; parts.append(pause); done = true }
    var length: Double { parts.reduce(0) { $0 + Double($1.frameLength) } / 24_000 }
    var made: Double { length + quiet.reduce(0) { $0 + Double($1.frameLength) } / 24_000 }   // with the silence held back
    var settled: Bool { done || problem != nil }
    /// Half a second in hand covers the gaps between pieces arriving.
    func ready(at speed: Double, word: Int) -> Bool {
        if done { return true }
        guard word > first else { return length * self.speed / speed >= 0.5 }
        return begins(word).map { (length - $0) * self.speed / speed >= 0.5 } ?? false
    }
    /// How many seconds in a word starts, a touch early so its first sound isn't cut. Nil until that's known.
    func begins(_ word: Int) -> Double? {
        guard word > first else { return 0 }
        guard let t = times, t.indices.contains(word), t[word].isFinite else { return done ? 0 : nil }
        return max(0, t[word] - 0.04)
    }
}

extension AVAudioPCMBuffer {
    func part(_ from: Int, _ to: Int) -> AVAudioPCMBuffer? {
        if from == 0, to == Int(frameLength) { return self }
        guard to > from, let c = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(to - from)) else { return nil }
        c.frameLength = AVAudioFrameCount(to - from)
        c.floatChannelData![0].update(from: floatChannelData![0] + from, count: to - from)
        return c
    }
}

@MainActor package final class Reader: ObservableObject {
    package enum State: Equatable { case idle, looking, playing, paused, finished, message(String) }

    @Published package private(set) var state: State = .idle {
        didSet { if (state == .playing) != (oldValue == .playing) { talking(state == .playing) }; recording?.hold(state == .paused) }
    }
    @Published package private(set) var queue: [Passage] = []
    @Published package private(set) var index = 0
    @Published package private(set) var word = 0          // which word of the current clip is being heard
    @Published package private(set) var notice: String?   // why it isn't the voice that was asked for
    @Published package private(set) var voices: [Voice] = Voice.kokoro
    @Published package private(set) var voice: Voice
    @Published package private(set) var plan: Eleven.Plan?      // what's left at ElevenLabs
    @Published package private(set) var planHidden = false      // the key may speak, but not say what's left
    @Published package private(set) var trying: Voice?    // a voice being sampled in Settings, without choosing it
    @AppStorage package var speed: Double { willSet { objectWillChange.send() } didSet { applySpeed() } }
    @AppStorage("usageMonth") private var usageMonth = ""
    @AppStorage("usageGrok") private var grokCharacters = 0
    @AppStorage("usageEleven") private var elevenCredits = 0

    package var talking: (Bool) -> Void = { _ in }
    package var heard: () -> Void = {}                    // many times a second while there's a word to follow, and once when there isn't
    package var recordTo: () -> URL? = { nil }             // the folder to keep recordings in, if they're wanted
    package var sounding: Bool { playing != nil }
    package private(set) var started = Date.distantPast   // when the last clip began, for the checks
    package var muted = false { didSet { engine.mainMixerNode.outputVolume = muted ? 0 : 1 } }
    package var quiet = 60.0                              // seconds of silence before it lets go of the speakers
    package var awake: Bool { engine.isRunning }

    private let lingers: Bool, shared: UserDefaults, me = UUID().uuidString
    private var cache: [Int: Clip] = [:]
    private var run: Task<Void, Never>?
    private var ticker: Timer?
    private var playing: Clip?
    private var recording: Recording?, wrapping = false
    private var queued = 0.0, gap = 0.0   // frames given to the player, and frames it spent waiting for more
    private var opening = 0.0             // seconds of the current clip passed over, to start at a later word
    package var waited: Double { gap / 24_000 }           // seconds of the current clip spent waiting for more of it, for the checks
    private var warmed = false, lineOpened = Date.distantPast, rest: DispatchWorkItem?
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), stretch = AVAudioUnitTimePitch()
    private static let speedRange = 0.7...2.5
    package var ears: AVAudioNode { stretch }   // what's heard, for the checks

    /// `lingers`: stay on "finished" at the end, with everything still there to replay, instead of clearing.
    /// `sharing`: where the voice is kept. Both apps use Readout's settings, so there's one voice between them.
    /// The speed is only borrowed from there until one is chosen here.
    package init(lingers: Bool, speed: Double, sharing: UserDefaults = .standard) {
        self.lingers = lingers; shared = sharing
        _speed = AppStorage(wrappedValue: sharing.object(forKey: "speed") as? Double ?? speed, "speed")
        voice = sharing.data(forKey: "chosenVoice").flatMap { try? JSONDecoder().decode(Voice.self, from: $0) } ?? .standard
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
        // The new voice comes with the message, since the other app's settings can take a moment to show up here.
        DistributedNotificationCenter.default().addObserver(forName: Self.voiceChanged, object: nil, queue: .main) { [weak self] n in
            let from = n.object as? String, v = (n.userInfo?["voice"] as? String).flatMap { try? JSONDecoder().decode(Voice.self, from: Data($0.utf8)) }
            MainActor.assumeIsolated { if let self, let v, from != self.me, v.id != self.voice.id { self.use(v) } }
        }
    }
    private static var voiceChanged: Notification.Name { .init(Floor.channel + ".voice") }

    // MARK: Voices

    package func choose(_ v: Voice) {
        guard v.id != voice.id, let data = try? JSONEncoder().encode(v) else { return }
        use(v)
        shared.set(data, forKey: "chosenVoice")
        DistributedNotificationCenter.default().postNotificationName(Self.voiceChanged, object: me, userInfo: ["voice": String(decoding: data, as: UTF8.self)], deliverImmediately: true)
        warmUp()
    }
    /// The clip being heard finishes; everything after it is in the new voice.
    private func use(_ v: Voice) {
        voice = v
        for (i, c) in cache where i != index { c.filling?.cancel(); cache[i] = nil }
    }
    package func sample(_ v: Voice) {
        if trying == v { stop(); return }
        begin([Passage("The build is done and all the checks pass."), Passage("Should I delete the old backups, or keep them until Friday?")], with: v)
    }
    package func loadPlan() async {
        do { plan = try await Eleven.plan(); planHidden = false } catch VoiceError.notAllowed { plan = nil; planHidden = true } catch {}   // offline: keep the last one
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
            self.endRecording()
            self.engine.stop()
        }
        rest = w; DispatchQueue.main.asyncAfter(deadline: .now() + quiet, execute: w)
    }

    package var usage: String? {
        guard usageMonth == Self.month else { return nil }
        var parts: [String] = []
        if elevenCredits > 0 { parts.append("\(elevenCredits.formatted()) ElevenLabs credits") }
        if grokCharacters > 0 { parts.append(String(format: "about $%.2f on Grok", Double(grokCharacters) * 15 / 1_000_000)) }
        return parts.isEmpty ? nil : "Used by this app this month: " + parts.joined(separator: " and ") + "."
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
        // Like any player: the first press goes back to the start of this line, the next to the one before.
        let all = queue.enumerated().flatMap { i, p in p.stops.map { (index: i, word: $0) } }
        let here = state == .finished ? all.count : all.lastIndex { ($0.index, $0.word) <= (index, word) } ?? 0
        let to = by < 0 && state != .finished && word > all[here].word + 5 ? here : here + by
        if to >= all.count { finish() } else { let s = all[max(0, to)]; play(from: s.index, word: s.word) }
    }
    package func stop() { clear(); state = .idle }
    package func look() { clear(); state = .looking }
    package func say(_ message: String) { clear(); state = .message(message); settle() }
    package func nudge(_ by: Double) { speed = min(max(((speed + by) * 10).rounded() / 10, Self.speedRange.lowerBound), Self.speedRange.upperBound) }

    private func clear() { halt(); wrapUp(); cache.values.forEach { $0.filling?.cancel() }; cache = [:]; queue = []; index = 0; word = 0; trying = nil; notice = nil }
    private func begin(_ new: [Passage], with v: Voice?, at i: Int = 0, word: Int = 0) {
        clear(); trying = v; queue = new
        new.isEmpty ? stop() : play(from: min(i, new.count - 1), word: word)
    }
    private func halt() { run?.cancel(); run = nil; ticker?.invalidate(); node.stop(); playing = nil; heard() }
    private func finish() {
        let n = notice
        wrapUp()
        if lingers, trying == nil { halt(); state = .finished } else { stop(); notice = n }
        settle()
    }
    /// The last moment of sound is still on its way to the recording when a reading ends.
    private func wrapUp() {
        guard let r = recording, !wrapping else { return }
        wrapping = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in if let self, self.recording === r { self.endRecording() } }
    }
    package func endRecording() { recording?.close(); recording = nil; wrapping = false }
    private func applySpeed() { if let p = playing { stretch.rate = Float(speed / p.speed) } }

    // MARK: Playback

    private func play(from i: Int, word first: Int = 0) {
        halt()
        index = i; word = first; state = .playing
        if wrapping { endRecording() }
        if recording == nil, trying == nil, let folder = recordTo() { recording = Recording(stretch, in: folder) }
        run = Task { [weak self] in
            var at = i
            while let self, !Task.isCancelled, at < self.queue.count {   // the queue can grow while this runs
                let from = at == i ? first : 0
                self.index = at; self.word = from
                let clip = self.fetch(at, from: from); clip.wanted = true
                // Enough ahead to never be waited for, and no more: a paid voice charges for all of it, heard or not.
                var ahead = at + 1, ready = 0
                while ahead < self.queue.count, ahead <= at + 3, ready < Script.usual / 2 { _ = self.fetch(ahead); ready += self.queue[ahead].text.count; ahead += 1 }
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
        recording?.heard(clip, passage: index, word: word, speed: speed)
        node.stop()   // restarts the player's clock, which the word marker reads
        queued = 0; gap = 0; opening = seconds
        tick(from: max(word, clip.first))   // over Bluetooth the marker would otherwise step back a word or two first
        var next = 0, skip = Int(seconds * 24_000), begun = false
        /// What's left of a piece once the part before the first word is taken off.
        func rest(_ b: AVAudioPCMBuffer, last: Bool = false) -> AVAudioPCMBuffer? {
            let n = Int(b.frameLength), off = last ? min(skip, n - 1) : skip
            if off <= 0 { return b }
            skip -= min(off, n)
            guard off < n, let c = b.part(off, n) else { return last ? b : nil }
            for i in 0..<min(120, Int(c.frameLength)) { c.floatChannelData![0][i] *= Float(i) / 120 }   // starting mid-sentence would click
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

    /// `from`: the word that's wanted. A clip that hasn't got that far is made again from the start of its sentence,
    /// so pointing at a word late in a long passage doesn't mean waiting for everything before it.
    private func fetch(_ i: Int, from word: Int = 0) -> Clip {
        if let c = cache[i] {
            let reached = c.done ? Int.max : c.times.map { $0.firstIndex(of: .infinity) ?? $0.count } ?? c.first
            if word >= c.first, word - 25 < reached { return c }
            c.filling?.cancel(); cache[i] = nil
        }
        var first = 0
        if word > 25 { for s in Script.sentences(queue[i].text) { let n = Match.words(s).count; if first + n > word { break }; first += n } }
        let p = queue[i], v = trying ?? voice, range = v.speeds, want = min(max(speed, range.lowerBound), range.upperBound)
        let before = i > 0 ? queue[i - 1].text : nil, after = i + 1 < queue.count ? queue[i + 1].text : nil
        let clip = Clip(speed: want, first: first), earlier = cache[i - 1]
        cache[i] = clip
        clip.filling = Task {
            do {
                // This Mac makes one clip at a time, so clips fetched ahead mustn't slow down the one being waited for.
                if v.engine == .kokoro { while !clip.wanted, let e = earlier, !e.settled { try await Task.sleep(for: .milliseconds(20)) } }
                try await self.fill(clip, p.text, v, before, after)
                clip.close(self.silence(p.pause, clip.speed))
            } catch { clip.problem = error }
        }
        return clip
    }

    /// Makes the clip in the voice asked for, or failing that in one that works.
    private func fill(_ clip: Clip, _ text: String, _ v: Voice, _ before: String?, _ after: String?) async throws {
        let words = Match.words(text), first = clip.first, skipped = Array(repeating: 0.0, count: first)
        func from(_ n: Int) -> String { n < words.count ? String(text[words[n].range.lowerBound...]) : "" }
        let sofar = first > 0 ? text[..<words[first].range.lowerBound] : ""
        do { try await render(from(first), v, into: clip, (before.map { $0 + "\n" } ?? "") + sofar, after, after: skipped) } catch {
            try Task.checkCancellation()
            clip.log.append("  stopped: \(error)")
            var why = error is VoiceError ? error.localizedDescription : "\(v.engine.name) couldn't be reached"
            // If it broke off halfway, carry on from the word it was in.
            let here = clip.times.map { $0.firstIndex(of: .infinity) ?? words.count } ?? first, at = max(first, here - 1)
            let known = at == first ? skipped : Array((clip.times ?? []).prefix(at)), rest = from(at)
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
        let text = Pronounce.text(written), count = Match.words(text).count, start = clip.made
        func carried(_ t: [Double]) -> [Double]? { Timing.carry(written, text, t).map { known + $0.map { $0 + start } } }
        var all: [Double]?
        clip.log.append("  \(v.name) (\(v.engine.name)\(v.engine == .eleven ? " " + v.modelName : "")), made at \(String(format: "%.1f", clip.speed))×, was given:\n" + text.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
        func got(_ p: Snippet) {
            clip.add(p.buffer); elevenCredits += p.credits
            all = p.words
            clip.times = p.words.flatMap { carried($0 + Array(repeating: .infinity, count: max(0, count - $0.count))) }
        }
        if usageMonth != Self.month { usageMonth = Self.month; grokCharacters = 0; elevenCredits = 0 }
        switch v.engine {
        case .kokoro: try await Kokoro.shared.stream(text, voice: v.key, speed: clip.speed, got: got)
        case .mac: got(Snippet(buffer: try await MacVoice.speak(text), words: nil))
        case .eleven:
            let before = before.flatMap { $0.isEmpty ? nil : Pronounce.text(String($0.suffix(400))) }
            try await Eleven.stream(text, voice: v.key, model: v.model ?? .flash, speed: clip.speed, before: before, after: next.map { Pronounce.text(String($0.prefix(400))) }, got: got)
        case .grok:
            for part in Kokoro.parts(text) {   // it sends nothing until it has made everything, so the opening goes first
                got(Snippet(buffer: try await Grok.speak(part, voice: v.key, speed: clip.speed), words: nil))
                grokCharacters += part.count
            }
        }
        try Task.checkCancellation()
        if all?.count != count { clip.times = carried(Timing.guess(text, max(0.1, clip.length - start))) }
    }

    /// Works out which word is being heard.
    private func tick(from: Int) {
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
                    let now = max(from, (starts.firstIndex { $0 > heard } ?? starts.count) - 1)
                    if now != self.word { self.word = now }
                }
                self.heard()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }
}
