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
    package let engine: Engine, key: String, name: String, note: String
    package init(engine: Engine, key: String, name: String, note: String) { self.engine = engine; self.key = key; self.name = name; self.note = note }
    package var id: String { "\(engine.rawValue):\(key)" }
    /// The voices that stayed easy to understand on Eleven v4 Turbo, fast and in noise. It costs the same as Flash.
    /// The rest came out worse or weren't compared on both, so they stay on Flash.
    package static let river = "SAz9YHcvj6GT2YYXdXww", sarah = "EXAVITQu4vr4xnSDxMaL", bill = "pqHfZKP75CvOlQylNhV4", adam = "pNInz6obpgDQGcFmaJgB", george = "JBFqnCBsd6RMkjVDRZzb"
    package var turbo: Bool { engine == .eleven && [Self.river, Self.sarah, Self.bill, Self.adam, Self.george].contains(key) }
    /// v4 Turbo accepts a speed but ignores it, so the player does all of the speeding up.
    var speeds: ClosedRange<Double> { turbo ? 1...1 : engine.speeds }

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
    case rejectedKey(String), noCredit(String), busy(String, Int), noAudio(String), onlyEnglish
    package var errorDescription: String? {
        switch self {
        case .rejectedKey(let n): "\(n) didn't accept the key"
        case .noCredit(let n): "\(n) is out of credit"
        case .busy(let n, let c): "\(n) isn't answering (\(c))"
        case .noAudio(let n): "\(n) sent back no sound"
        case .onlyEnglish: "This voice only speaks English"
        }
    }
}

package let audioFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!

package func pcm16(_ data: Data) -> AVAudioPCMBuffer? {
    let n = data.count / 2
    guard n > 200, let b = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(n)) else { return nil }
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
        let r = try await ready().synthesizeDetailed(text: text, voice: voice, speed: Float(speed)), n = r.samples.count
        guard n > 200, let b = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(n)) else { throw VoiceError.noAudio("Kokoro") }
        b.frameLength = AVAudioFrameCount(n)
        r.samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: n) }
        return (b, Timing.sounds(text, normalized: r.normalizedText, ids: r.inputIds, durations: r.predictedDurations, seconds: Double(n) / 24_000))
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
    switch http.statusCode {
    case 200: return (data, http)
    case 400 where name == "Grok": throw VoiceError.rejectedKey(name)   // xAI answers 400 to a malformed key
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

    static func voices() async throws -> [Voice] {
        guard let key else { return [] }
        let (d, _) = try await send(try request("https://api.elevenlabs.io/v1/voices", ["xi-api-key": key]), "ElevenLabs")
        let list = (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["voices"] as? [[String: Any]] ?? []
        return list.compactMap { v -> (Bool, Voice)? in
            guard let id = v["voice_id"] as? String, let full = v["name"] as? String else { return nil }
            let parts = full.components(separatedBy: " - "), mine = v["category"] as? String != "premade"
            let note = id == Voice.bill ? "Clearest, crisp and deeper" : id == Voice.river ? "Very clear, light and relaxed" : parts.count > 1 ? parts.dropFirst().joined(separator: " ") : (mine ? "Your own voice" : "")
            return (mine, Voice(engine: .eleven, key: id, name: parts[0], note: note))
        }.sorted { ($0.1.key == Voice.bill ? 0 : $0.1.key == Voice.river ? 1 : $0.0 ? 2 : 3, $0.1.name) < ($1.1.key == Voice.bill ? 0 : $1.1.key == Voice.river ? 1 : $1.0 ? 2 : 3, $1.1.name) }.map(\.1)
    }

    /// `before` and `after` are the neighbouring lines. They aren't spoken or charged for; they tell the voice
    /// that a short heading or bullet belongs to something bigger, so it keeps the right tone.
    package static func speak(_ text: String, voice: String, turbo: Bool, speed: Double, before: String?, after: String?) async throws -> (AVAudioPCMBuffer, times: [Double]?, credits: Int) {
        guard let key else { throw VoiceError.rejectedKey("ElevenLabs") }
        var body: [String: Any] = ["text": text, "model_id": turbo ? "eleven_v4_turbo" : "eleven_flash_v2_5", "voice_settings": ["speed": speed, "stability": 0.5, "similarity_boost": 0.75]]
        body["previous_text"] = before.map { String($0.suffix(300)) }
        body["next_text"] = after.map { String($0.prefix(300)) }
        let (d, r) = try await send(try request("https://api.elevenlabs.io/v1/text-to-speech/\(voice)/with-timestamps?output_format=pcm_24000", ["xi-api-key": key], body), "ElevenLabs")
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let s = j["audio_base64"] as? String,
              let raw = Data(base64Encoded: s), let b = pcm16(raw) else { throw VoiceError.noAudio("ElevenLabs") }
        let a = j["alignment"] as? [String: Any]
        let times = Timing.letters(text, a?["characters"] as? [String] ?? [], a?["character_start_times_seconds"] as? [Double] ?? [])
        return (b, times, Int(r.value(forHTTPHeaderField: "character-cost") ?? "") ?? 0)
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
