#if CHECKS
import Foundation

/// Stands in for ElevenLabs: a hum that arrives in ten pieces, cut in awkward places, and can stall, break off or trail into silence.
package final class FakeEleven: URLProtocol, @unchecked Sendable {
    package static let perLetter = 0.06, pace = 0.15
    /// OFFLINE=1 ./build.sh test
    package static func standInIfOffline() { if ProcessInfo.processInfo.environment["OFFLINE"] != nil { URLProtocol.registerClass(FakeEleven.self) } }
    private var stopped = false
    package override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "api.elevenlabs.io" && r.url!.path.contains("/stream/") }
    package override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    package override func stopLoading() { stopped = true }
    package override func startLoading() {
        var body = Data()
        if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 4096); while case let n = s.read(&b, maxLength: 4096), n > 0 { body.append(contentsOf: b[..<n]) } } else { body = request.httpBody ?? Data() }
        let text = Array(((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["text"] as? String ?? "").map(String.init), path = request.url!.path
        let known = !path.contains("no-such-voice")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: known ? 200 : 404, httpVersion: nil, headerFields: ["character-cost": "0"])!, cacheStoragePolicy: .notAllowed)
        guard known else { client?.urlProtocolDidFinishLoading(self); return }
        let tail = path.contains("trails") ? [UInt8](repeating: 0, count: 48_000) : []   // a second of nothing
        let hum = (0..<Int(Double(text.count) * Self.perLetter * 24_000)).flatMap { i -> [UInt8] in let v = UInt16(bitPattern: Int16(sin(Double(i) * 0.06) * 6000)); return [UInt8(v & 255), UInt8(v >> 8)] } + tail
        let on = Thread.current.isMainThread ? RunLoop.main : RunLoop.current
        var at = 0.0
        for k in 0..<10 {
            at += k == 5 && path.contains("stalls") ? 5 : k == 0 ? 0.05 : Self.pace
            let l = text.count * k / 10 ..< text.count * (k + 1) / 10, cut = { (n: Int) in n == 10 ? hum.count : n == 0 ? 0 : min(hum.count, hum.count * n / 10 | 1) }
            let j: [String: Any] = ["audio_base64": Data(hum[cut(k)..<cut(k + 1)]).base64EncodedString(), "alignment": k == 2 ? NSNull() as Any : ["characters": Array(k == 3 ? text[text.count * 2 / 10 ..< l.upperBound] : text[l]), "character_start_times_seconds": (k == 3 ? text.count * 2 / 10 ..< l.upperBound : l).map { Double($0) * Self.perLetter }]]
            let line = try! JSONSerialization.data(withJSONObject: j) + Data("\n\n".utf8)
            on.add(Timer(timeInterval: at, repeats: false) { [self] _ in
                if stopped { return }
                if k == 5, path.contains("breaks") { stopped = true; client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
                client?.urlProtocol(self, didLoad: line)
                if k == 9 { client?.urlProtocolDidFinishLoading(self) }
            }, forMode: .common)
        }
    }
}
#endif
