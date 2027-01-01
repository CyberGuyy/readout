#if CHECKS
import AVFoundation
import CryptoKit
import Foundation

/// Remembers what ElevenLabs sent back, and when, so the same request made again costs nothing and sounds the same.
/// On with TAPE=<folder>.
package final class TapeEleven: URLProtocol, @unchecked Sendable, URLSessionDataDelegate {
    private static let folder = ProcessInfo.processInfo.environment["TAPE"].map { URL(fileURLWithPath: $0) }
    package static func on() { if let folder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); URLProtocol.registerClass(TapeEleven.self) } }
    private struct Piece: Codable { let at: Double; let data: Data }
    private struct Tape: Codable { var headers: [String: String] = [:], pieces: [Piece] = [] }
    private var tape = Tape(), file: URL!, begun = Date(), stopped = false, live: URLSession?
    package override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "api.elevenlabs.io" && r.url!.path.contains("/stream/") && URLProtocol.property(forKey: "live", in: r) == nil }
    package override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    package override func stopLoading() { stopped = true; live?.invalidateAndCancel() }
    package override func startLoading() {
        var body = request.httpBody ?? Data()
        if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 4096); while case let n = s.read(&b, maxLength: 4096), n > 0 { body.append(contentsOf: b[..<n]) } }
        let sorted = (try? JSONSerialization.jsonObject(with: body)).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) } ?? body
        file = Self.folder!.appending(path: SHA256.hash(data: Data(request.url!.path.utf8) + sorted).prefix(8).map { String(format: "%02x", $0) }.joined() + ".tape")
        begun = Date()
        if let d = try? Data(contentsOf: file), let t = try? PropertyListDecoder().decode(Tape.self, from: d) {
            var h = t.headers; h["character-cost"] = "0"
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: h)!, cacheStoragePolicy: .notAllowed)
            let on = Thread.current.isMainThread ? RunLoop.main : RunLoop.current
            for (i, p) in t.pieces.enumerated() {
                on.add(Timer(timeInterval: p.at, repeats: false) { [self] _ in
                    if stopped { return }
                    client?.urlProtocol(self, didLoad: p.data)
                    if i == t.pieces.count - 1 { client?.urlProtocolDidFinishLoading(self) }
                }, forMode: .common)
            }
            return
        }
        let r = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        URLProtocol.setProperty(true, forKey: "live", in: r); r.httpBodyStream = nil; r.httpBody = body
        live = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        live!.dataTask(with: r as URLRequest).resume()
        print("     paid request, \((try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["text"].map { "\($0)".count } ?? 0) characters")
    }
    package func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let h = r as! HTTPURLResponse
        for (k, v) in h.allHeaderFields { tape.headers["\(k)".lowercased()] = "\(v)" }
        tape.headers["content-encoding"] = nil
        if h.statusCode != 200 { file = nil }
        client?.urlProtocol(self, didReceive: h, cacheStoragePolicy: .notAllowed); completionHandler(.allow)
    }
    package func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) { tape.pieces.append(Piece(at: Date().timeIntervalSince(begun), data: d)); client?.urlProtocol(self, didLoad: d) }
    package func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e { client?.urlProtocol(self, didFailWithError: e); return }
        if let file, let d = try? PropertyListEncoder().encode(tape) { try? d.write(to: file) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension Reader {
    /// Writes down exactly what would be heard, after speeding up, even with the sound muted.
    package func record(to file: URL) throws {
        let f = try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
        ears.installTap(onBus: 0, bufferSize: 2400, format: nil) { b, _ in try? f.write(from: b) }
    }
}
#endif
