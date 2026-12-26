// Run with ./build.sh test
import AppKit
import AVFoundation
import Foundation
import SwiftUI

private func t(_ s: String) -> Node { Node(role: "AXStaticText", value: s) }
private func g(_ c: [Node], _ sub: String = "", _ desc: String = "") -> Node { Node(role: "AXGroup", subrole: sub, desc: desc, children: c) }
private func speaker(_ s: String) -> Node { Node(role: "AXHeading", title: s, frame: CGRect(x: 0, y: 0, width: 2, height: 1), children: [t(s)]) }
private func off(_ n: Node) -> Node { n.frame.size.height = 0; n.children.forEach { _ = off($0) }; return n }

func runTests() {
    setvbuf(stdout, nil, _IONBF, 0)
    var bad = 0
    func same<T: Equatable>(_ name: String, _ got: T, _ want: T) {
        if got == want { print("ok   \(name)") } else { bad += 1; print("FAIL \(name)\n  got  \(got)\n  want \(want)") }
    }
    func has(_ name: String, _ ok: Bool) { same(name, ok, true) }

    // How things are said
    same("path", Script.clean("Edit /Users/david/Desktop/app/main.swift now"), "Edit main.swift now")
    same("path with line", Script.clean("See src/ui/main.swift:42."), "See src/ui/main.swift line 42.")
    same("home path", Script.clean("in ~/Applications/Readout.app"), "in Readout.app")
    same("fractions survive", Script.clean("24/7 and/or 1/2"), "24/7 and/or 1/2")
    same("link", Script.clean("Go to https://docs.x.ai/a/b?c=1."), "Go to a link to docs.x.ai.")
    same("markdown link", Script.clean("[the guide](https://x.ai/y)"), "the guide")
    same("times", Script.clean("1.5× speed, 2x faster"), "1.5 times speed, 2 times faster")
    same("arrow", Script.clean("Settings → Privacy"), "Settings to Privacy")
    same("range", Script.clean("5–10 minutes"), "5 to 10 minutes")
    same("dates survive", Script.clean("2026-12-22"), "2026-12-22")
    same("about", Script.clean("costs ~3 cents"), "costs about 3 cents")
    same("id", Script.clean("commit a1b2c3d4e5f6a7b8"), "commit an ID")
    same("voice tags neutralised", Script.clean("<whisper>hi</whisper> [laugh]"), "whisper hi /whisper laugh")
    same("emoji", Script.clean("✅ Done 🎉"), "Done")
    same("russian", Script.spoken(Block(kind: .text, text: "Готово, всё работает")), "Готово, всё работает.")
    same("code", Script.spoken(Block(kind: .code, text: "a\nb\nc\nd")), "There's a 4-line code block here.")
    let long = Array(repeating: "This is a sentence of a sensible length.", count: 40).joined(separator: " ")
    let parts = Script.clips([Block(kind: .text, text: long)])
    has("first clip is short", parts[0].count <= 160); has("clips stay short", parts.allSatisfy { $0.count <= 400 })
    same("nothing lost", parts.joined(separator: " "), long)

    same("timestamps skipped", Script.clips([Block(kind: .text, text: "Done."), Block(kind: .text, text: "21:32")]), ["Done."])

    // What gets picked
    let sidebar = g([t("A very long sidebar entry that nobody wants to hear out loud at all")], "AXLandmarkNavigation")
    let activity = g([Node(role: "AXButton", children: [t("Ran 3 commands")])], "AXLandmarkRegion", "Activity")
    let reply = g([speaker("T3 Code"), g([
        Node(role: "AXHeading", children: [t("Result")]),
        g([t("It "), g([t("works")], "AXStrongStyleGroup"), t(" in "), g([t("main.swift")], "AXCodeStyleGroup"), t(" now.")]),
        Node(role: "AXList", children: [g([Node(role: "AXListMarker", value: "• "), t("First thing")]), g([Node(role: "AXListMarker", value: "• "), t("Second thing")])]),
        Node(role: "AXTable", children: [Node(role: "AXRow", children: [g([t("Item")]), g([t("Size")])]), Node(role: "AXRow", children: [g([t("Cache")]), g([t("9 GB")])])]),
    ])])
    let old = g([speaker("T3 Code"), g([t("An older reply.")])])
    let you = g([speaker("You"), g([t("My own question, not to be read back.")])])
    let composer = g([Node(role: "AXTextArea", value: "draft")])
    func window(_ rows: [Node]) -> Node { Node(role: "AXWindow", frame: CGRect(x: 0, y: 0, width: 1400, height: 900), children: [sidebar, g(rows, "AXLandmarkRegion", "Conversation"), composer]) }

    let got = Pick.conversation(window([old, you, activity, reply, activity]))?.map { Script.clean($0.text) } ?? []
    same("latest reply only", got, ["Result", "It works in main.swift now.", "First thing", "Second thing", "Cache: 9 GB"])
    same("scrolled up: newest visible", Pick.conversation(window([old, off(g([speaker("T3 Code"), g([t("Below the fold.")])]))]))?.map(\.text), ["An older reply."])
    same("not a chat", Pick.conversation(g([t("Just a page")]))?.count, nil)

    func option(_ a: String, _ b: String) -> Node { Node(role: "AXCheckBox", subrole: "AXToggleButton", frame: CGRect(x: 0, y: 0, width: 600, height: 40), children: [t(a), t(b), t("⌥1")]) }
    let panel = g([Node(role: "AXButton", title: "Hide the question and its options", children: [t("Storage")]), g([t("Delete the old backups?")]), option("Yes", "Frees 24 GB"), option("No", "Keep them")])
    same("question and options", Pick.question(window([old, panel])).map(\.text),
         ["It's asking you a question", "Delete the old backups?", "Option 1: Yes. Frees 24 GB", "Option 2: No. Keep them"])

    let second = t("Then it carries on with another long sentence here."); second.frame.origin.y = 26
    let article = g([t("The article opens with a sentence long enough to count."), second])
    let ads = g([t("Short"), t("Links"), t("A related story you may also like")])
    same("main text", Pick.mainText(Node(role: "AXWindow", frame: CGRect(x: 0, y: 0, width: 1400, height: 900), children: [sidebar, ads, article]))?.count, 2)

    let col: [(String, CGRect)] = [("Chats", CGRect(x: 10, y: 10, width: 80, height: 14)), ("This is the message that", CGRect(x: 400, y: 10, width: 300, height: 14)), ("wraps on two lines", CGRect(x: 400, y: 28, width: 250, height: 14))]
    same("ocr column", OCR.mainColumn(col).map(\.text), ["This is the message that wraps on two lines"])
    same("terminal markdown", Pick.plain("# Hi\none\ntwo\n\n- item\n```\nx\n```").map(\.kind), [.heading, .text, .item, .code])

    // Said the way a person would
    for (written, spoken) in [
        ("1. Check the status: run /telegram:configure.", "First: Check the status: run slash telegram configure."),
        ("12. Last one.", "Number twelve: Last one."),
        ("Edit main.swift and access.json in .claude", "Edit main dot swift and access dot json in dot claude"),
        ("See docs.x.ai for more.", "See docs dot x dot ai for more."),
        ("It ended.Then it began. All good.", "It ended. Then it began. All good."),
        ("Run it with --samples now", "Run it with samples now"),
        ("AXIsProcessTrusted and useState, not GitHub, macOS or iPhone", "AX Is Process Trusted and use State, not GitHub, macOS or iPhone"),
        ("e.g. bold vs. plain", "for example, bold versus plain"),
        ("macOS 27.3.1", "macOS twenty seven point three point one"),
        ("145 MB at 6 MB/s", "one hundred and forty five megabytes at six megabytes per second"),
        ("Готово, 5 файлов", "Готово, 5 файлов"),
        ("Open 24/7 since the 1990s", "Open twenty four seven since the nineteen nineties"),
        ("It took 0.35 s, not 84 ms", "It took zero point three five seconds, not eighty four milliseconds"),
        ("$15/month or $99/yr", "fifteen dollars per month or ninety nine dollars per year"),
        ("99% pass at $15 a month", "ninety nine percent pass at fifteen dollars a month"),
    ] { same("says: \(written)", Pronounce.text(written), spoken) }
    for w in ["$2M and $40k", "GPT-6.3-Astra on 2026-12-22 at 21:32", "Issue #42 & 3 + 4 = 7", "1 GB free, 32k tokens", "Claude/ChatGPT/Codex", "7 GB of 1 TB (12,400 files)", "Press ⌥R, then ⌘⇧G", "a 5-minute job; 10x faster"] { print("     \(w)  ->  \(Pronounce.text(w))") }
    let layout = Script.passages([Block(kind: .heading, text: "To start"), Block(kind: .item, text: "1. Open it"), Block(kind: .item, text: "2. Press play"), Block(kind: .text, text: "Done.")])
    same("each line stands alone", layout.map(\.text), ["To start.", "1. Open it.", "2. Press play.", "Done."])
    has("with a pause after each", layout.allSatisfy { $0.pause >= 0.3 })
    same("timings carried back", Timing.carry("It is 99% done", "It is ninety nine percent done", [0, 1, 2, 3, 4, 5]), [0, 1, 2, 5])

    // Following along
    func el(_ i: Int32) -> AXUIElement { AXUIElementCreateApplication(90_000 + i) }
    func at(_ said: String, _ pieces: [Piece]) -> [String] {
        zip(Match.words(said), Match.spots(said, pieces)).map { w, s in
            guard let s, let p = pieces.first(where: { CFEqual($0.element, s.element) }) else { return "\(w.text)=?" }
            return "\(w.text)=\((p.text as NSString).substring(with: s.range))"
        }
    }
    let one = "Edit /Users/d/app/main.swift now → it runs 1.5× faster"
    same("words found on screen", at(Script.clean(one), [Piece(element: el(1), text: one)]),
         ["Edit=Edit", "main.swift=/Users/d/app/main.swift", "now=now", "to=now", "it=it", "runs=runs", "1.5=1.5×", "times=1.5×", "faster=faster"])
    same("across bold and code", at("It works in main.swift now.", [Piece(element: el(1), text: "It "), Piece(element: el(2), text: "works"), Piece(element: el(3), text: " in "), Piece(element: el(4), text: "main.swift"), Piece(element: el(5), text: " now")]),
         ["It=It", "works=works", "in=in", "main.swift=main.swift", "now.=now"])
    same("repeated words stay in order", Match.pair(["the", "cat", "the", "dog"], ["the", "cat", "saw", "the", "dog"]), [0, 1, 3, 4])
    same("code block marked whole", Match.spots("There's a 4-line code block here.", [Piece(element: el(1), text: "x=1;\ny=2;")]).first??.range, NSRange(location: 0, length: 9))
    let para = Array(repeating: "Some words that make a sentence here.", count: 30).joined(separator: " ")
    let ps = Script.passages([Block(kind: .heading, text: "Title", pieces: [Piece(element: el(1), text: "Title")]), Block(kind: .text, text: para, pieces: [Piece(element: el(2), text: para)]), Block(kind: .item, text: "Tiny", pieces: [Piece(element: el(3), text: "Tiny")])])
    has("every word has a place", ps.allSatisfy { p in p.spots.count == Match.words(p.text).count && !p.spots.contains { $0 == nil } })
    has("places only move forward", ps.flatMap(\.spots).compactMap { $0 }.filter { CFEqual($0.element, el(2)) }.map(\.range.location).reduce((-1, true)) { ($1, $0.1 && $1 > $0.0) }.1)
    same("letter timings", Timing.letters("Hi you", ["H", "i", " ", "y", "o", "u"], [0, 0.1, 0.2, 0.3, 0.4, 0.5]), [0, 0.3])
    same("sound timings", Timing.sounds("$5 now", normalized: "five dollars now", ids: [0, 50, 51, 16, 52, 16, 53, 4, 0], durations: [2, 2, 2, 1, 1, 1, 1, 0, 0], seconds: 10), [2, 9])

    let row = [CGRect(x: 0, y: 0, width: 30, height: 16), CGRect(x: 34, y: 1, width: 20, height: 14), CGRect(x: 0, y: 24, width: 50, height: 16)]
    same("words join into lines", MarkerLayer.lines(row), [CGRect(x: 0, y: 0, width: 54, height: 16), row[2]])
    if let folder = ProcessInfo.processInfo.environment["READOUT_SHOTS"] { MainActor.assumeIsolated { shoot(folder) } }

    var samples = [Int16](repeating: 16384, count: 500)
    let pcm = pcm16(Data(bytes: &samples, count: 1000))!
    same("pcm", withExtendedLifetime(pcm) { pcm.floatChannelData![0][3] }, 0.5)

    // Real playback through the Mac voice, at zero volume
    Task { @MainActor in
        let r = Reader(); r.muted = true; r.speed = 1.5
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ limit: Double, _ ok: () -> Bool) async -> Double? {
            let t = Date(); while Date().timeIntervalSince(t) < limit { if ok() { return Date().timeIntervalSince(t) }; await wait(0.02) }; return nil
        }
        do {
            let t = Date(), b = try await MacVoice.speak("This sentence is spoken by the Mac."), n = Int(b.frameLength)
            has("mac voice is quick (\(Date().timeIntervalSince(t))s)", Date().timeIntervalSince(t) < 10)
            let peak = (0..<n).map { abs(b.floatChannelData![0][$0]) }.max() ?? 0
            has("mac voice makes sound (\(Double(n) / 24000)s)", n > 24000 && peak > 0.05)
        } catch { has("mac voice: \(error)", false) }
        r.start(["One short sentence to begin with. And then a second one.", "The middle clip.", "The last clip."], with: .mac)
        await wait(1); r.pause(); same("pauses", r.state, .paused)
        let line = r.line; await wait(1.5); same("holds its place", [r.index == 0, r.line == line], [true, true])
        r.resume(); same("resumes", r.state, .playing)
        has("moves on by itself", await until(8) { r.index == 1 } != nil)
        r.skip(-1); same("goes back", r.index, 0)
        r.skip(1); r.skip(1); same("skips", r.index, 2)
        has("finishes", await until(8) { r.state == .finished } != nil)
        r.speed = 1; r.start(["The quick brown fox jumps over the lazy dog, and then it does so again."], with: .mac)
        let slow = await until(15) { r.state == .finished } ?? 0
        r.speed = 2; r.toggle()
        let fast = await until(15) { r.state == .finished } ?? 99
        has("2x is about twice as fast (\(slow) then \(fast))", fast < slow * 0.65)
        r.speed = 1.5; r.start(["The free voice, first clip.", "The free voice, second clip."], with: .standard)
        has("kokoro plays through", await until(60) { r.state == .finished } != nil && r.notice == nil)
        let river = Voice(engine: .eleven, key: Voice.river, name: "River", note: "")
        for line in ["To finish.", "First: restart the server, then open main dot swift."] {
            if let v = try? await Eleven.speak(line, voice: river.key, turbo: river.turbo, speed: 1, before: "Everything passes.", after: "Then you're done.") {
                has("river: \(Double(v.0.frameLength) / 24_000)s, a time for each word", v.times?.count == Match.words(line).count)
            } else { has("river speaks", false) }
        }
        r.speed = 1.5; let asked = Date(); r.start(["River reads this first line.", "And then this one."], with: river)
        has("river plays through", await until(30) { r.state == .finished } != nil && r.notice == nil); print("     took \(Date().timeIntervalSince(asked))s")
        r.start(["Stop me."]); r.close(); same("closes", r.state, .idle)
        r.start(["A voice that breaks should never leave silence."], with: Voice(engine: .eleven, key: "no-such-voice", name: "x", note: ""))
        has("broken voice falls back", await until(60) { r.notice != nil } != nil); print("     \(r.notice ?? "")")
        r.start(["Готово, всё работает."], with: .standard)
        has("russian falls back", await until(60) { r.notice?.contains("English") == true } != nil)
        r.close()

        // The whole app: shortcut, screen, voice, player. Needs T3 Code open.
        if let t3 = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.hasPrefix("T3 Code") == true }), AXIsProcessTrusted(),
           (try? await capture(app: t3))?.source == "message" {
            UserDefaults.standard.set(true, forKey: "welcomed")
            let a = App(); a.applicationDidFinishLaunching(Notification(name: .init("test"))); a.reader.muted = true; a.target = t3
            has("shortcut is free", Hotkey.shared.register(Shortcut.current))
            let press = Hotkey.shared.action
            a.follower.anywhere = true
            var heard: [(Spot, CGRect?)] = [], astray = 0, drawn = 0
            let pass = a.reader.follow
            a.reader.follow = { s in pass(s); if let s = s?.spot, heard.last?.0 != s { heard.append((s, nil)) } else if let r = a.follower.rect, !heard.isEmpty { heard[heard.count - 1].1 = r
                if let d = a.follower.drawnAt { drawn += 1; if abs(d.midY - r.midY) > 4 || abs(d.midX - r.midX) > 4 { astray += 1 } } } }
            press()
            let wait1 = await until(20) { a.reader.state == .playing }
            has("one press reads T3 Code (\(wait1 ?? -1)s, \(a.reader.clips.count) clips)", wait1 != nil && !a.reader.clips.isEmpty)
            // Kokoro's own timings against the length of the sound
            if let k = try? await Kokoro.shared.speak("The build is done, and 99% of the checks pass at $15 a month.", voice: "bm_george", speed: 1.2), let times = k.times {
                has("kokoro times every word in order \(times.map { ($0 * 100).rounded() / 100 })", times.count == 14 && times == times.sorted() && times[0] > 0 && times[13] < Double(k.buffer.frameLength) / 24_000)
            } else { has("kokoro gives timings", false) }
            await wait(2.5)
            if let folder = ProcessInfo.processInfo.environment["READOUT_SHOTS"] {
                let v = NSHostingView(rootView: PlayerView(reader: a.reader) {}); v.frame.size = v.fittingSize; v.layoutSubtreeIfNeeded()
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/player.png"))
            }
            _ = await until(20) { heard.filter { $0.1 != nil }.count > 12 || a.reader.state == .finished }
            let marked = heard.filter { $0.1 != nil }
            has("marker lands on words (\(marked.count) of \(heard.count))", marked.count > 3)
            // Ask the app itself which word is under the marker.
            var right = 0
            for (s, r) in marked {
                var at = CFRange(location: s.range.location, length: s.range.length), out: AnyObject?, b = CGRect.zero
                AXUIElementCopyParameterizedAttributeValue(s.element, "AXBoundsForRange" as CFString, AXValueCreate(.cfRange, &at)!, &out)
                if let out { AXValueGetValue(out as! AXValue, .cgRect, &b) }
                if let r, abs(b.width - r.width) < 1, abs(b.minX - r.minX) < 1 { right += 1 }
            }
            has("marker fits the word (\(right) of \(marked.count))", right >= marked.count - 2)
            has("and is drawn there (\(drawn - astray) of \(drawn))", drawn > 0 && astray == 0)
            let widths = Set(marked.compactMap { $0.1.map { Int($0.width) } }); print("     widths \(widths.sorted())")
            a.reader.close(); await wait(0.3); has("marker goes when closed", a.follower.rect == nil)
            press(); _ = await until(20) { a.reader.state == .playing }
            let place = a.reader.index
            press(); same("second press pauses", a.reader.state, .paused)
            press(); has("third press carries on", await until(8) { a.reader.state == .playing } != nil && a.reader.index == place)
            a.reader.close()
        } else { print("skip whole-app check") }
        print(bad == 0 ? "all passed" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
    RunLoop.main.run()
}

/// Pictures of the five looks and the settings tabs, drawn by the app's own code.
@MainActor private func shoot(_ folder: String) {
    func save(_ v: NSView, _ name: String) {
        v.layoutSubtreeIfNeeded()
        let scale = 2.0, w = Int(v.bounds.width * scale), h = Int(v.bounds.height * scale)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.075, green: 0.075, blue: 0.09, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.scaleBy(x: scale, y: scale)
        if v.isFlipped { c.translateBy(x: 0, y: v.bounds.height); c.scaleBy(x: 1, y: -1) }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: v.isFlipped)
        v.draw(v.bounds)
        NSGraphicsContext.restoreGraphicsState()
        v.layer?.sublayers?.forEach { $0.render(in: c) }
        try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
    for s in MarkerStyle.allCases {
        let v = PreviewText(s); v.frame = NSRect(x: 0, y: 0, width: 420, height: 56)
        for i in 0..<19 { v.advance(still: true); save(v, String(format: "look-%@-%02d", s.rawValue, i)) }
    }
}
