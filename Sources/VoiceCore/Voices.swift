// Every voice the two apps can use: Kokoro (free, on this Mac), ElevenLabs (optional key), Grok (optional key),
// and the built-in Mac voice as a safety net.
import AVFoundation
import FluidAudio
import NaturalLanguage
import Security

package struct Voice: Identifiable, Hashable, Codable {
    package enum Engine: String, Codable, CaseIterable {
        case kokoro, eleven, grok, mac
        /// Speeds the engine can speak at itself. Anything beyond is stretched during playback.
        var speeds: ClosedRange<Double> {
            switch self {
            case .grok: 0.7...1.5
            case .eleven: 0.7...1.2
            case .kokoro: 0.8...1.2   // faster than this and it swallows short first words ("The build" became "Build")
            case .mac: 1...1
            }
        }
        package var name: String { switch self { case .kokoro: "Kokoro"; case .eleven: "ElevenLabs"; case .grok: "Grok"; case .mac: "The Mac's voice" } }
    }
    /// The ElevenLabs models a voice can speak with. They cost the same.
    package enum Model: String, Codable, CaseIterable { case turbo = "eleven_v4_turbo", flash = "eleven_flash_v2_5"
        var name: String { self == .turbo ? "v4 Turbo" : "Flash v2.5" }
    }
    package let engine: Engine, key: String, name: String, note: String, model: Model?
    package init(engine: Engine, key: String, name: String, note: String, model: Model? = nil) {
        self.engine = engine; self.key = key; self.name = name; self.note = note; self.model = model ?? Self.usual(engine, key)
    }
    /// Voices chosen before 2.7 were saved without a model, so they keep the one they had.
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(engine: try c.decode(Engine.self, forKey: .engine), key: try c.decode(String.self, forKey: .key), name: try c.decode(String.self, forKey: .name),
                  note: try c.decode(String.self, forKey: .note), model: try c.decodeIfPresent(Model.self, forKey: .model))
    }
    package var id: String { "\(engine.rawValue):\(key)" + (model.map { ":\($0.rawValue)" } ?? "") }
    /// What to call the model beside the voice's name.
    package var modelName: String {
        switch engine { case .kokoro: "Kokoro"; case .eleven: model?.name ?? ""; case .grok: "Grok"; case .mac: "macOS" }
    }
    /// The orders the list can be in, as they're named in Settings.
    package static let orders = ["Best first", "Name", "Model"]
    package static func sorted(_ list: [Voice], by order: Int) -> [Voice] {
        func before(_ a: Voice, _ b: Voice) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        // Voices that tie stay as they came, which is newest model first.
        let named = { list.enumerated().sorted { before($0.element, $1.element) || (!before($1.element, $0.element) && $0.offset < $1.offset) }.map(\.element) }
        switch order {
        case 1: return named()
        case 2: let all = named(); return all.filter { $0.model != .flash } + all.filter { $0.model == .flash }
        default: return list
        }
    }
    /// The voices that stayed easy to understand on Eleven v4 Turbo, fast and in noise, so that's what they were on
    /// before there was a choice. The rest came out worse or weren't compared on both, and were on Flash.
    package static let river = "SAz9YHcvj6GT2YYXdXww", sarah = "EXAVITQu4vr4xnSDxMaL", bill = "pqHfZKP75CvOlQylNhV4", adam = "pNInz6obpgDQGcFmaJgB", george = "JBFqnCBsd6RMkjVDRZzb"
    private static let settled = [river, sarah, bill, adam, george]
    private static func usual(_ engine: Engine, _ key: String) -> Model? { engine != .eleven ? nil : settled.contains(key) ? .turbo : .flash }
    /// The same voice on each model it can use, newest first. Only ElevenLabs has more than one.
    package var onEachModel: [Voice] { engine == .eleven ? Model.allCases.map { Voice(engine: engine, key: key, name: name, note: note, model: $0) } : [self] }
    /// v4 Turbo accepts a speed but ignores it, so the player does all of the speeding up.
    var speeds: ClosedRange<Double> { model == .turbo ? 1...1 : engine.speeds }

    package static let kokoro: [Voice] = [
        ("bm_george", "George", "British, measured"), ("am_michael", "Michael", "American, calm"), ("bm_fable", "Fable", "British, storyteller"),
        ("am_fenrir", "Fenrir", "American, deeper"), ("am_puck", "Puck", "American, lively"), ("af_heart", "Heart", "American, warm"),
        ("af_bella", "Bella", "American, expressive"), ("bf_emma", "Emma", "British, clear"),
    ].map { Voice(engine: .kokoro, key: $0.0, name: $0.1, note: $0.2) }
    package static let grok: [Voice] = ["lux", "altair", "ara", "atlas", "carina", "castor", "celeste", "cosmo", "eve", "helios", "helix", "iris", "kepler",
                                "leo", "lumen", "luna", "naksh", "orion", "perseus", "rex", "rigel", "sal", "sirius", "ursa", "zagan", "zenith"]
        .map { Voice(engine: .grok, key: $0, name: $0.capitalized, note: $0 == "lux" ? "Your usual in Grok" : "") }
    package static let mac = Voice(engine: .mac, key: "system", name: "Mac voice", note: "Robotic, always works")
    package static let standard = kokoro[0]
}

package enum VoiceError: LocalizedError {
    case rejectedKey(String), notAllowed(String), noCredit(String), busy(String, Int), noAudio(String), onlyEnglish
    package var errorDescription: String? {
        switch self {
        case .rejectedKey(let n): "\(n) didn't accept the key"
        case .notAllowed(let n): "The \(n) key isn't allowed to do that"
        case .noCredit(let n): "\(n) is out of credit"
        case .busy(let n, let c): "\(n) isn't answering (\(c))"
        case .noAudio(let n): "\(n) sent back no sound"
        case .onlyEnglish: "This voice only speaks English"
        }
    }
}

package let audioFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!

/// Some of a clip's sound, as soon as there is some.
package struct Snippet: @unchecked Sendable {
    package let buffer: AVAudioPCMBuffer
    package let words: [Double]?   // when each word so far starts, counted from the start of the clip
}

package func pcm16(_ data: Data, least: Int = 200) -> AVAudioPCMBuffer? {
    let n = data.count / 2
    guard n > least, let b = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(n)) else { return nil }
    b.frameLength = AVAudioFrameCount(n)
    let out = b.floatChannelData![0]
    data.withUnsafeBytes { raw in
        for i in 0..<n { out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768 }
    }
    return b
}

// MARK: - Kokoro, on this Mac

package actor Kokoro {
    package static let shared = Kokoro()
    private var manager: KokoroAneManager?
    private var loading: Task<KokoroAneManager, Error>?
    private var idle: Task<Void, Never>?

    /// Loads the voice, downloading it the first time. It's let go after ten quiet minutes to give the memory back.
    @discardableResult package func ready() async throws -> KokoroAneManager {
        idle?.cancel()
        defer {
            idle = Task { [weak self] in
                try? await Task.sleep(for: .seconds(600))
                if !Task.isCancelled { await self?.unload() }
            }
        }
        if let manager { return manager }
        if let loading { return try await loading.value }
        let t = Task { let m = KokoroAneManager(); try await m.initialize(); return m }
        loading = t
        defer { loading = nil }
        let m = try await t.value
        manager = m
        return m
    }
    private func unload() async { await manager?.cleanup(); manager = nil }

    package func speak(_ text: String, voice: String, speed: Double) async throws -> (buffer: AVAudioPCMBuffer, times: [Double]?) {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        guard letters.filter({ $0.value > 0x24F }).count * 3 < max(1, letters.count) else { throw VoiceError.onlyEnglish }
        let text = Pronounce.latin(text)
        let r = try await ready().synthesizeDetailed(text: text, voice: voice, speed: Float(speed)), n = r.samples.count
        guard n > 200, let b = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(n)) else { throw VoiceError.noAudio("Kokoro") }
        b.frameLength = AVAudioFrameCount(n)
        r.samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: n) }
        return (b, Timing.sounds(text, normalized: r.normalizedText, ids: r.inputIds, durations: r.predictedDurations, seconds: Double(n) / 24_000))
    }

    /// Made a few lines at a time, so the opening can be heard while the rest is made.
    package func stream(_ text: String, voice: String, speed: Double, got: @MainActor (Snippet) -> Void) async throws {
        var length = 0.0, words: [Double]? = []
        for part in Self.parts(text) {
            try Task.checkCancellation()
            let r = try await speak(part, voice: voice, speed: speed)
            if let t = r.times, let so = words { words = so + t.map { $0 + length } } else { words = nil }
            length += Double(r.buffer.frameLength) / 24_000
            try Task.checkCancellation()
            await got(Snippet(buffer: r.buffer, words: words))
        }
    }
    /// The opening is whole sentences, and long enough to still be talking when the rest is ready.
    package static func parts(_ text: String, least: Int = 30) -> [String] {
        var out: [String] = []
        for s in Script.sentences(text) {
            if let l = out.last, l.count < least || (out.count > 1 && l.count + s.count < 300) { out[out.count - 1] += " " + s } else { out.append(s) }
        }
        return out
    }
}

// MARK: - Voices over the internet

private func send(_ r: URLRequest, _ name: String) async throws -> (Data, HTTPURLResponse) {
    var (data, resp) = try await URLSession.shared.data(for: r)
    if [429, 500, 503].contains((resp as? HTTPURLResponse)?.statusCode ?? 0) {
        try await Task.sleep(for: .seconds(1))
        (data, resp) = try await URLSession.shared.data(for: r)
    }
    let http = resp as! HTTPURLResponse
    try check(http, name, data)
    return (data, http)
}

/// The same, but handing over the answer while it's still arriving.
private func open(_ r: URLRequest, _ name: String) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
    var (bytes, resp) = try await URLSession.shared.bytes(for: r)
    if [429, 500, 503].contains((resp as? HTTPURLResponse)?.statusCode ?? 0) {
        try await Task.sleep(for: .seconds(1))
        (bytes, resp) = try await URLSession.shared.bytes(for: r)
    }
    let http = resp as! HTTPURLResponse
    if http.statusCode != 200 {
        var said = Data()
        for try await b in bytes.prefix(4000) { said.append(b) }
        try check(http, name, said)
    }
    return (bytes, http)
}

private func check(_ http: HTTPURLResponse, _ name: String, _ data: Data) throws {
    switch http.statusCode {
    case 200: return
    case 400 where name == "Grok": throw VoiceError.rejectedKey(name)   // xAI answers 400 to a malformed key
    case 401 where String(decoding: data, as: UTF8.self).contains("missing_permissions"): throw VoiceError.notAllowed(name)
    case 401: throw String(decoding: data, as: UTF8.self).contains("quota") ? VoiceError.noCredit(name) : VoiceError.rejectedKey(name)
    case 402, 403: throw VoiceError.noCredit(name)
    case let c: throw VoiceError.busy(name, c)
    }
}

private func request(_ url: String, _ headers: [String: String], _ body: [String: Any]? = nil) throws -> URLRequest {
    var r = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
    headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
    if let body {
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    return r
}

package enum Eleven {
    /// Borrowed from Mythic's settings file at launch, never copied anywhere.
    package static let key: String? = {
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/mythic/mythic.env")
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        for line in s.components(separatedBy: .newlines) {
            let l = line.trimmed.replacingOccurrences(of: "export ", with: "")
            if l.hasPrefix("ELEVENLABS_API_KEY=") {
                let v = l.dropFirst(19).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                return v.isEmpty ? nil : v
            }
        }
        return nil
    }()

    /// How much of the plan is used, by everything on the account and not only these apps.
    package struct Plan: Decodable, Equatable {
        let used: Int, limit: Int, resets: Double?, every: String?
        private enum CodingKeys: String, CodingKey { case used = "character_count", limit = "character_limit", resets = "next_character_count_reset_unix", every = "character_refresh_period" }
        package var left: Double { limit > 0 ? min(1, max(0, 1 - Double(used) / Double(limit))) : 0 }
        var percent: String { "\(Int(left * 100))%" }
        var resetDay: String? { resets.map { Date(timeIntervalSince1970: $0).formatted(.dateTime.day().month()) } }
        /// How much of the time until the reset is left. More credits left than time means they'll last.
        package func timeLeft(_ now: Date = Date()) -> Double? {
            guard let resets, let months = ["monthly_period": 1, "3_month_period": 3, "6_month_period": 6, "annual_period": 12][every ?? ""] else { return nil }
            let end = Date(timeIntervalSince1970: resets)
            guard let start = Calendar.current.date(byAdding: .month, value: -months, to: end) else { return nil }
            return min(1, max(0, end.timeIntervalSince(now) / end.timeIntervalSince(start)))
        }
    }
    static func plan() async throws -> Plan? {
        guard let key else { return nil }
        return try JSONDecoder().decode(Plan.self, from: try await send(try request("https://api.elevenlabs.io/v1/user/subscription", ["xi-api-key": key]), "ElevenLabs").0)
    }

    static func voices() async throws -> [Voice] {
        guard let key else { return [] }
        let (d, _) = try await send(try request("https://api.elevenlabs.io/v1/voices", ["xi-api-key": key]), "ElevenLabs")
        let list = (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["voices"] as? [[String: Any]] ?? []
        return list.compactMap { v -> (Bool, Voice)? in
            guard let id = v["voice_id"] as? String, let full = v["name"] as? String else { return nil }
            let parts = full.components(separatedBy: " - "), mine = v["category"] as? String != "premade"
            let note = id == Voice.bill ? "Clearest, crisp and deeper" : id == Voice.river ? "Very clear, light and relaxed" : parts.count > 1 ? parts.dropFirst().joined(separator: " ") : (mine ? "Your own voice" : "")
            return (mine, Voice(engine: .eleven, key: id, name: parts[0], note: note))
        }.sorted { ($0.1.key == Voice.bill ? 0 : $0.1.key == Voice.river ? 1 : $0.0 ? 2 : 3, $0.1.name) < ($1.1.key == Voice.bill ? 0 : $1.1.key == Voice.river ? 1 : $1.0 ? 2 : 3, $1.1.name) }.flatMap(\.1.onEachModel)
    }

    /// Hands over the sound as it's made: the first of it comes in about 0.2 seconds, the whole of it in about 1.5.
    /// `before` and `after` are the neighbouring lines. They aren't spoken or charged for; they tell the voice
    /// that a short heading or bullet belongs to something bigger, so it keeps the right tone.
    package static func stream(_ text: String, voice: String, model: Voice.Model, speed: Double, before: String?, after: String?, got: @MainActor (Snippet) -> Void) async throws {
        guard let key else { throw VoiceError.rejectedKey("ElevenLabs") }
        var body: [String: Any] = ["text": text, "model_id": model.rawValue, "voice_settings": ["speed": speed, "stability": 0.5, "similarity_boost": 0.75]]
        body["previous_text"] = before.map { String($0.suffix(300)) }
        body["next_text"] = after.map { String($0.prefix(300)) }
        let (bytes, _) = try await open(try request("https://api.elevenlabs.io/v1/text-to-speech/\(voice)/stream/with-timestamps?output_format=pcm_24000", ["xi-api-key": key], body), "ElevenLabs")
        var line = Data(), sound = Data(), frames = 0, characters: [String] = [], starts: [Double] = []
        func take() async throws {
            defer { line.removeAll(keepingCapacity: true) }
            guard line.contains(UInt8(ascii: "{")) else { return }
            guard let j = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            if let a = j["alignment"] as? [String: Any], let c = a["characters"] as? [String], let t = a["character_start_times_seconds"] as? [Double] { characters += c; starts += t }
            if let s = j["audio_base64"] as? String, let raw = Data(base64Encoded: s) { sound += raw }
            // A sample is two bytes, and a chunk can end between them.
            let whole = sound.count & ~1
            guard let b = pcm16(Data(sound.prefix(whole)), least: 0) else { return }
            sound = Data(sound.dropFirst(whole)); frames += Int(b.frameLength)
            try Task.checkCancellation()
            await got(Snippet(buffer: b, words: Timing.letters(text, characters, starts, partly: true)))
        }
        for try await b in bytes { if b == UInt8(ascii: "\n") { try await take() } else { line.append(b) } }   // one piece per line
        try await take()
        guard frames > 200 else { throw VoiceError.noAudio("ElevenLabs") }
    }
}

package enum Grok {
    // xAI's docs now show api.grok.com, but it never answers from this Mac's network; api.x.ai does.
    static let host = "https://api.x.ai/v1/tts"
    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: "local.readout.app", kSecAttrAccount as String: "xai-api-key"]
    package private(set) static var key: String? = {
        var q = item, out: AnyObject?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }()
    package static func save(_ k: String?) {
        SecItemDelete(item as CFDictionary)
        if let k { var q = item; q[kSecValueData as String] = Data(k.utf8); SecItemAdd(q as CFDictionary, nil) }
        key = k
    }
    package static func check(_ key: String) async throws { _ = try await send(try request(host + "/voices", ["Authorization": "Bearer \(key)"]), "Grok") }

    static func speak(_ text: String, voice: String, speed: Double) async throws -> AVAudioPCMBuffer {
        guard let key else { throw VoiceError.rejectedKey("Grok") }
        var (d, _) = try await send(try request(host, ["Authorization": "Bearer \(key)"], [
            "text": text, "voice_id": voice, "language": "auto", "speed": speed, "text_normalization": true,
            "output_format": ["codec": "pcm", "sample_rate": 24_000],
        ]), "Grok")
        // One docs page says raw audio comes back, another says JSON, so accept both.
        if d.first == UInt8(ascii: "{"), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let s = j["audio"] as? String, let raw = Data(base64Encoded: s) { d = raw }
        guard let b = pcm16(d) else { throw VoiceError.noAudio("Grok") }
        return b
    }
}

// MARK: - The Mac's own voice

@MainActor package enum MacVoice {
    private static let synth = AVSpeechSynthesizer()   // must outlive the call, or it goes silent halfway
    private static var queue: Task<AVAudioPCMBuffer, Error>?

    static func best(for text: String) -> AVSpeechSynthesisVoice? {
        let lang = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "en"
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            v.quality.rawValue * 10 + (["Daniel", "Samantha", "Milena"].contains(v.name) ? 5 : 0) + (v.language == "en-GB" ? 1 : 0)
        }
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .max { score($0) < score($1) } ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    package static func speak(_ text: String) async throws -> AVAudioPCMBuffer {
        let before = queue
        let t = Task { _ = try? await before?.value; return try await render(text) }
        queue = t
        return try await t.value
    }

    // macOS 27 no longer sends the empty last buffer that used to mark the end, so listen for didFinish instead.
    private final class Parts: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        var got: [AVAudioPCMBuffer] = [], done = false
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { self.done = true } }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { DispatchQueue.main.async { self.done = true } }
    }

    private static func render(_ text: String) async throws -> AVAudioPCMBuffer {
        let u = AVSpeechUtterance(string: text), box = Parts()
        u.voice = best(for: text)
        synth.delegate = box
        synth.write(u) { b in
            DispatchQueue.main.async { if let b = b as? AVAudioPCMBuffer, b.frameLength > 0 { box.got.append(b) } }
        }
        let limit = Date().addingTimeInterval(15)
        while !box.done, Date() < limit { try await Task.sleep(for: .milliseconds(15)) }
        guard let first = box.got.first, let conv = AVAudioConverter(from: first.format, to: audioFormat) else { throw VoiceError.noAudio("The Mac's voice") }
        let frames = box.got.reduce(0) { $0 + Double($1.frameLength) } * audioFormat.sampleRate / first.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(frames) + 4096) else { throw VoiceError.noAudio("The Mac's voice") }
        var i = 0, err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            guard i < box.got.count else { status.pointee = .endOfStream; return nil }
            status.pointee = .haveData; i += 1
            return box.got[i - 1]
        }
        if let err { throw err }
        return out
    }
}
