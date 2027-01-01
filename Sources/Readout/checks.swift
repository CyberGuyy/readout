// Run with ./build.sh test readout. In parts that don't depend on each other: words, sound, early, voices, controls and app.
// OFFLINE=1 stands in for ElevenLabs, so nothing is spent.
import AppKit
import AVFoundation
import Foundation
import SwiftUI
import VoiceCore

private func t(_ s: String) -> Node { Node(role: "AXStaticText", value: s) }
private func g(_ c: [Node], _ sub: String = "", _ desc: String = "") -> Node { Node(role: "AXGroup", subrole: sub, desc: desc, children: c) }
private func speaker(_ s: String) -> Node { Node(role: "AXHeading", title: s, frame: CGRect(x: 0, y: 0, width: 2, height: 1), children: [t(s)]) }
private func off(_ n: Node) -> Node { n.frame.size.height = 0; n.children.forEach { _ = off($0) }; return n }

@MainActor func runChecks() {
    setvbuf(stdout, nil, _IONBF, 0)
    var bad = 0
    Floor.channel = "checks.\(getpid())"
    let part = CommandLine.arguments.dropFirst().first
    func done() -> Never { print(bad == 0 ? "all passed" : "\(bad) failed"); exit(bad == 0 ? 0 : 1) }
    func same<T: Equatable>(_ name: String, _ got: T, _ want: T) {
        if got == want { print("ok   \(name)") } else { bad += 1; print("FAIL \(name)\n  got  \(got)\n  want \(want)") }
    }
    func has(_ name: String, _ ok: Bool) { same(name, ok, true) }

    func clips(_ b: [Block]) -> [String] { Narration(b).passages.map(\.text) }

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
    same("russian", Script.spoken("Готово, всё работает"), "Готово, всё работает.")
    same("code", Script.spoken("a\nb\nc\nd", .code), "There's a 4-line code block here.")
    let long = Array(repeating: "This is a sentence of a sensible length.", count: 40).joined(separator: " ")
    let parts = clips([Block(kind: .text, text: long)])
    has("first clip is short", parts[0].count <= 160); has("clips stay short", parts.allSatisfy { $0.count <= 400 })
    same("nothing lost", parts.joined(separator: " "), long)

    same("timestamps skipped", clips([Block(kind: .text, text: "Done."), Block(kind: .text, text: "21:32"), Block(kind: .text, text: "22/12 21:48")]), ["Done."])

    let endless = Array(repeating: "words with no full stop at all, only commas", count: 40).joined(separator: " ")
    let bits = clips([Block(kind: .text, text: endless)])
    has("text with no full stops is still cut up (\(bits.map(\.count)))", bits.allSatisfy { $0.count <= 361 })
    same("and nothing is lost", bits.joined(separator: " "), endless + ".")

    // What the player shows
    let said = "A short one. " + Array(repeating: "Here is a sentence that goes on for much longer than two lines can hold", count: 3).joined(separator: ", ") + "."
    let all = Match.words(said).map { String($0.text) }, shown = all.indices.map { Prompt(said, word: $0) }
    has("the word being said is always the one marked", zip(all, shown).allSatisfy { $0 == $1.words[$1.at] })
    has("and always fits (\(Set(shown.map { $0.words.joined(separator: " ").count }).sorted()))", shown.allSatisfy { $0.words.joined(separator: " ").count <= Prompt.room })
    same("a short sentence stands alone", shown[0].words, ["A", "short", "one."])
    has("no stray last word", shown.allSatisfy { $0.words.count > 2 })

    // What gets picked
    let sidebar = g([t("A very long sidebar entry that nobody wants to hear out loud at all")], "AXLandmarkNavigation")
    let activity = g([Node(role: "AXButton", children: [t("Ran 3 commands")])], "AXLandmarkRegion", "Activity")
    let actions = Node(role: "AXButton", desc: "Reply to this response")
    let reply = g([speaker("T3 Code"), g([
        Node(role: "AXHeading", children: [t("Result")]),
        g([t("It "), g([t("works")], "AXStrongStyleGroup"), t(" in "), g([t("main.swift")], "AXCodeStyleGroup"), t(" now.")]),
        Node(role: "AXList", children: [g([Node(role: "AXListMarker", value: "• "), t("First thing")]), g([Node(role: "AXListMarker", value: "• "), t("Second thing")])]),
        Node(role: "AXTable", children: [Node(role: "AXRow", children: [g([t("Item")]), g([t("Size")])]), Node(role: "AXRow", children: [g([t("Cache")]), g([t("9 GB")])])]),
    ]), actions])
    func note(_ s: String, tall: CGFloat = 20) -> Node { let n = t(s); n.frame.size.height = tall; return g([speaker("T3 Code"), g([n])]) }   // written while working
    func answer(_ s: String, tall: CGFloat = 20) -> Node { let n = note(s, tall: tall); n.children.append(actions); return n }
    let old = answer("An older reply.")
    let you = g([speaker("You"), g([t("My own question, not to be read back.")])])
    let composer = g([Node(role: "AXTextArea", value: "draft")])
    func window(_ rows: [Node]) -> Node { Node(role: "AXWindow", frame: CGRect(x: 0, y: 0, width: 1400, height: 900), children: [sidebar, g(rows, "AXLandmarkRegion", "Conversation"), composer]) }

    let got = Pick.conversation(window([old, you, activity, reply, activity]))?.map { Script.clean($0.text) } ?? []
    same("latest reply only", got, ["Result", "It works in main.swift now.", "First thing", "Second thing", "Cache: 9 GB"])
    same("scrolled up: newest visible", Pick.conversation(window([old, off(answer("Below the fold."))]))?.map(\.text), ["An older reply."])
    func picked(_ rows: [Node]) -> [String]? { Pick.conversation(window(rows))?.map(\.text) }
    let ran = g([Node(role: "AXButton", desc: "Ran 4 commands", children: [t("Ran 4 commands")])]), working = g([t("Working for "), t("2m 18s")])
    same("notes and tool calls after a reply are skipped", picked([old, you, working, ran, note("Next I'll check the tests."), activity]), ["An older reply."])
    same("first turn still running: nothing yet", picked([you, working, ran, note("Next I'll check the tests."), ran]), [])
    same("asked something new, last reply scrolled away", picked([off(old), you, ran, note("On it.")]), [])
    same("only tool calls in view: the reply below them", picked([you, ran, activity, off(answer("All done."))]), ["All done."])
    same("a reply with its buttons further down", picked([you, note("All done."), ran, g([actions])]), ["All done."])
    same("a short new reply beats a tall old one", picked([answer("Tall.", tall: 600), you, answer("New.")]), ["New."])
    same("scrolled back: the one filling the window", picked([answer("Tall.", tall: 600), you, answer("Next."), you, off(answer("New."))]), ["Tall."])
    same("an empty reply doesn't pull in tool calls", picked([ran, t("Run interrupted"), g([speaker("T3 Code"), actions])]), [])
    same("an empty chat isn't read as a page", picked([t("What should we build today, and where should it go?")]), [])
    same("other apps' labels", Pick.conversation(g([g([speaker("You said: Fix it"), t("Fix it")]), g([speaker("Claude responded: Fixed."), t("Fixed.")])]))?.map(\.text), ["Fixed."])
    same("and not your own message there", Pick.conversation(g([g([speaker("You said: Fix it"), t("Fix it")])]))?.map(\.text), [])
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
    let layout = Narration([Block(kind: .heading, text: "To start"), Block(kind: .item, text: "1. Open it"), Block(kind: .item, text: "2. Press play"), Block(kind: .text, text: "Done.")]).passages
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
    let ps = Narration([Block(kind: .heading, text: "Title", pieces: [Piece(element: el(1), text: "Title")]), Block(kind: .text, text: para, pieces: [Piece(element: el(2), text: para)]), Block(kind: .item, text: "Tiny", pieces: [Piece(element: el(3), text: "Tiny")])])
    has("every word has a place", ps.passages.count == ps.spots.count && zip(ps.passages, ps.spots).allSatisfy { p, spots in spots.count == Match.words(p.text).count && !spots.contains { $0 == nil } })
    has("places only move forward", ps.spots.flatMap { $0 }.compactMap { $0 }.filter { CFEqual($0.element, el(2)) }.map(\.range.location).reduce((-1, true)) { ($1, $0.1 && $1 > $0.0) }.1)
    same("letter timings", Timing.letters("Hi you", ["H", "i", " ", "y", "o", "u"], [0, 0.1, 0.2, 0.3, 0.4, 0.5]), [0, 0.3])
    same("letter timings so far", Timing.letters("Hi you", ["H", "i", " ", "y"], [0, 0.1, 0.2, 0.3], partly: true), [0, 0.3])
    same("but not of some other text", Timing.letters("Hi you", ["H", "o"], [0, 0.1], partly: true), nil)
    same("opening sentence first", Kokoro.parts("The build is done and it passes. One. Two."), ["The build is done and it passes.", "One. Two."])
    same("a tiny opening isn't left alone", Kokoro.parts("Done. The build passes and is ready. Next."), ["Done. The build passes and is ready.", "Next."])
    same("one sentence stays whole", Kokoro.parts("Just the one sentence here."), ["Just the one sentence here."])
    same("sound timings", Timing.sounds("$5 now", normalized: "five dollars now", ids: [0, 50, 51, 16, 52, 16, 53, 4, 0], durations: [2, 2, 2, 1, 1, 1, 1, 0, 0], seconds: 10), [2, 9])

    let row = [CGRect(x: 0, y: 0, width: 30, height: 16), CGRect(x: 34, y: 1, width: 20, height: 14), CGRect(x: 0, y: 24, width: 50, height: 16)]
    same("words join into lines", MarkerLayer.lines(row), [CGRect(x: 0, y: 0, width: 54, height: 16), row[2]])
    if let folder = ProcessInfo.processInfo.environment["READOUT_SHOTS"] { MainActor.assumeIsolated {
        let r = Reader(lingers: true, speed: 1.2); r.choose(.mac)
        for (i, n) in ["voice", "follow", "general"].enumerated() { shoot(SettingsView(reader: r, tab: i), "settings-\(n)", folder) }
        let shown = Source(); shown.app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first; r.muted = true; r.choose(.mac)
        r.start(["The build is done and every check passes, so it's ready to use.", "One thing needs you.", "Should I delete the old backups, or keep them until Friday?", "They take up nine gigabytes."].map { Passage($0) })
        shoot(PlayerView(reader: r, source: shown) {}, "player-reading", folder, wait: 2.2)
        shown.over = true; shoot(PlayerView(reader: r, source: shown) {}, "player-open", folder, wait: 0.8); shown.over = false
        r.pause(); shoot(PlayerView(reader: r, source: shown) {}, "player-paused", folder, wait: 0.8)
        shoot(PlayerView(reader: r, source: shown) {}, "player-on-white", folder, wait: 0.8, behind: .white)
        r.look(); shoot(PlayerView(reader: r, source: Source()) {}, "player-looking", folder)
        r.say(ReadError.nothingFound.localizedDescription); shoot(PlayerView(reader: r, source: Source()) {}, "player-message", folder)
        for (i, lit) in [false, true].enumerated() {
            let g = Glyph.menuBar(lit: lit), big = NSImage(size: NSSize(width: 144, height: 144), flipped: false) { g.draw(in: $0); return true }
            try? NSBitmapImageRep(data: big.tiffRepresentation!)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/glyph-\(i).png"))
        }
    } }

    var samples = [Int16](repeating: 16384, count: 500)
    let pcm = pcm16(Data(bytes: &samples, count: 1000))!
    same("pcm", withExtendedLifetime(pcm) { pcm.floatChannelData![0][3] }, 0.5)

    if part == "words" { done() }

    // Real playback through the Mac voice, at zero volume
    Task { @MainActor in
        let was = UserDefaults.standard.object(forKey: "speed")
        defer { UserDefaults.standard.set(was, forKey: "speed") }
        let r = Reader(lingers: true, speed: 1.5); r.muted = true; r.speed = 1.5
        @MainActor func start(_ lines: [String], _ v: Voice? = nil) { if let v { r.choose(v) }; r.start(lines.map { Passage($0) }) }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ limit: Double, _ ok: () -> Bool) async -> Double? {
            let t = Date(); while Date().timeIntervalSince(t) < limit { if ok() { return Date().timeIntervalSince(t) }; await wait(0.02) }; return nil
        }
        if part == nil || part == "all" || part == "sound" {
        do {
            let t = Date(), b = try await MacVoice.speak("This sentence is spoken by the Mac."), n = Int(b.frameLength)
            has("mac voice is quick (\(Date().timeIntervalSince(t))s)", Date().timeIntervalSince(t) < 10)
            let peak = (0..<n).map { abs(b.floatChannelData![0][$0]) }.max() ?? 0
            has("mac voice makes sound (\(Double(n) / 24000)s)", n > 24000 && peak > 0.05)
        } catch { has("mac voice: \(error)", false) }
        start(["One short sentence to begin with. And then a second one.", "The middle clip.", "The last clip."], .mac)
        await wait(1); r.pause(); same("pauses", r.state, .paused)
        let word = r.word; await wait(1.5); same("holds its place", [r.index, r.word], [0, word])
        r.resume(); same("resumes", r.state, .playing)
        has("moves on by itself", await until(8) { r.index == 1 } != nil)
        r.skip(-1); same("goes back", r.index, 0)
        r.skip(1); r.skip(1); same("skips", r.index, 2)
        has("finishes", await until(8) { r.state == .finished } != nil)
        r.speed = 1; start(["The quick brown fox jumps over the lazy dog, and then it does so again."], .mac)
        let slow = await until(15) { r.state == .finished } ?? 0
        r.speed = 2; r.toggle()
        let fast = await until(15) { r.state == .finished } ?? 99
        has("2x is about twice as fast (\(slow) then \(fast))", fast < slow * 0.65)
        }
        if part == "sound" { done() }
        FakeEleven.standInIfOffline()
        if part == nil || part == "all" || part == "early" {
        // Speaking before the whole clip has arrived
        URLProtocol.registerClass(FakeEleven.self)
        r.speed = 1
        let long = "The build is done and all the checks pass, so both of the apps now share one copy.", count = Match.words(long).count
        let sound = Double(long.count) * FakeEleven.perLetter + 0.01
        func fake(_ how: String) -> Voice { Voice(engine: .eleven, key: "fake-" + how, name: how, note: "") }
        @MainActor func read(_ how: String) async -> (start: Double, last: Double, end: Double) {   // seconds from asking
            let t = Date(); start([long], fake(how))
            _ = await until(20) { r.started > t }; let first = r.started.timeIntervalSince(t)
            _ = await until(20) { r.word == count - 1 || r.state == .finished }; let last = Date().timeIntervalSince(t)
            _ = await until(20) { r.state == .finished }
            return (first, last, Date().timeIntervalSince(t))
        }
        let a1 = await read("steady")
        has("speaks before it has all arrived (\(a1.start)s of \(FakeEleven.pace * 9)s)", a1.start < FakeEleven.pace * 5 && r.notice == nil)
        has("and plays all of it without a gap (\(a1.end - a1.start)s of \(sound)s)", a1.end - a1.start > sound - 0.1 && r.waited == 0)
        let replay = Date(); r.toggle(); _ = await until(20) { r.state == .finished }
        has("replays whole", Date().timeIntervalSince(replay) > sound - 0.1 && r.waited == 0)
        let a2 = await read("stalls")
        has("a stall is waited out (\(r.waited)s)", r.waited > 1 && a2.end - a2.start > sound + 1 && r.notice == nil)
        has("and the marker waits too (\(a2.end - a2.last)s before the end, \(a1.end - a1.last)s without one)", abs((a2.end - a2.last) - (a1.end - a1.last)) < 0.35)
        let a3 = await read("breaks")
        has("breaking off halfway is finished by another voice (\(a3.end - a3.start)s)", r.notice?.contains("instead") == true && a3.last < a3.end && a3.end - a3.start > sound * 0.7); print("     \(r.notice ?? "")")
        start([long, "The end."], fake("stalls")); _ = await until(10) { r.word > 1 }
        r.pause(); let held = r.word; await wait(1.5); same("pauses while it arrives", [r.state == .paused, r.word == held], [true, true])
        r.resume(); r.skip(1); has("skips while it arrives", await until(10) { r.index == 1 && r.word > 0 } != nil); r.stop(); same("stops", r.state, .idle)
        // The free voice, sentence by sentence
        let two = "The build is done and all the checks pass. I moved the shared voice code into its own module so both apps use one copy, and nothing else changed for you today."
        _ = try? await Kokoro.shared.speak("Ready.", voice: Voice.standard.key, speed: 1)
        let t1 = Date(); _ = try? await Kokoro.shared.speak(two, voice: Voice.standard.key, speed: 1); let whole = Date().timeIntervalSince(t1)
        let t2 = Date(); start([two, "And a clip after it.", "And one more after that."], .standard); _ = await until(20) { r.started > t2 }
        let begun = r.started.timeIntervalSince(t2); has("free voice starts early (\(begun)s, whole clip \(whole)s)", begun < whole * 0.7)
        var seen: [Int] = [0]; _ = await until(30) { if r.index == 0, r.word != seen.last! { seen.append(r.word) }; return r.index == 1 }
        has("its marker reaches every word (\(seen.count) of \(Match.words(two).count))", seen == seen.sorted() && seen.count >= Match.words(two).count - 3 && r.notice == nil); r.stop()
        if ProcessInfo.processInfo.environment["OFFLINE"] == nil { URLProtocol.unregisterClass(FakeEleven.self) }
        r.speed = 1.5
        }
        if part == "early" { done() }
        if part == nil || part == "all" || part == "voices" {
        r.speed = 1.5; start(["The free voice, first clip.", "The free voice, second clip."], .standard)
        has("kokoro plays through", await until(60) { r.state == .finished } != nil && r.notice == nil)
        let river = Voice(engine: .eleven, key: Voice.river, name: "River", note: "")
        for line in ["To finish.", "First: restart the server, then open main dot swift."] {
            var pieces: [Snippet] = []
            try? await Eleven.stream(line, voice: river.key, turbo: river.turbo, speed: 1, before: "Everything passes.", after: "Then you're done.") { pieces.append($0) }
            has("river: \(pieces.reduce(0) { $0 + Double($1.buffer.frameLength) } / 24_000)s in \(pieces.count) pieces, a time for each word", pieces.last?.words?.count == Match.words(line).count)
        }
        r.speed = 1.5; let asked = Date(); start(["River reads this first line.", "And then this one."], river)
        has("river plays through", await until(30) { r.state == .finished } != nil && r.notice == nil); print("     took \(Date().timeIntervalSince(asked))s")
        start(["Stop me."]); r.stop(); same("closes", r.state, .idle)
        start(["A voice that breaks should never leave silence."], Voice(engine: .eleven, key: "no-such-voice", name: "x", note: ""))
        has("broken voice falls back", await until(60) { r.notice != nil } != nil); print("     \(r.notice ?? "")")
        start(["Готово, всё работает."], .standard)
        has("russian falls back", await until(60) { r.notice?.contains("English") == true } != nil)
        r.stop()

        }
        if part == "voices" { done() }
        if part == nil || part == "all" || part == "controls" {
        // Letting go of the speakers, and carrying on afterwards
        r.quiet = 0.6; start(["One short sentence."], .mac); _ = await until(15) { r.state == .finished }
        has("awake right after", r.awake); await wait(1); has("asleep once it's quiet", !r.awake)
        start(["This one is paused for longer than a while, and then it carries on.", "The end."], .mac)
        _ = await until(10) { r.word > 1 }; r.pause(); await wait(1.2)
        same("asleep when left paused, still paused", [!r.awake, r.state == .paused, r.index == 0], [true, true, true])
        r.resume(); has("and carries on", await until(8) { r.word > 1 && r.awake } != nil); r.stop()
        r.quiet = 60

        // Trying a voice, and changing it halfway
        r.sample(.mac); same("sample plays without being chosen", r.trying, .mac); r.sample(.mac); same("and stops on a second press", [r.state == .idle, r.trying == nil], [true, true])
        start(["The first clip is being read in one voice.", "The second in another.", "And the third."], .mac); _ = await until(10) { r.word > 1 }
        r.choose(Voice(engine: .mac, key: "another", name: "Another", note: "")); same("changing voice doesn't stop it", r.state, .playing); has("it reads to the end", await until(20) { r.state == .finished } != nil && r.notice == nil)

        // Going back: first to the start of this clip, then to the one before
        start(["One.", "This second clip is long enough to get some way into before going back."], .mac); r.skip(1)
        _ = await until(15) { r.word > 6 }; r.skip(-1); same("back restarts the clip", r.index, 1); r.skip(-1); same("back again goes to the one before", r.index, 0); r.stop()

        // The strip keeps its size while reading and when paused. Only the pointer opens it.
        let at = Source(), strip = PlayerPanel(reader: r, source: at, settings: {}, hover: { _ in })
        start(["The strip stays small while this is being read, and opens up under the pointer."], .mac); strip.setFrameOrigin(NSPoint(x: -5000, y: -5000)); strip.orderFrontRegardless(); strip.fit(); _ = await until(10) { r.word > 1 }; await wait(0.6)
        let small = strip.frame; r.pause(); await wait(0.6); same("the strip keeps its size when paused", strip.frame, small)
        at.over = true; await wait(0.6); let big = strip.frame; at.over = false; await wait(0.8)
        has("opens under the pointer (\(small.height) to \(big.height))", big.height > small.height + 30 && big.maxY == small.maxY)
        same("and closes again", strip.frame, small); r.stop(); strip.orderOut(nil)

        // The other app talking
        let floor = Floor("Readout", r), other = DistributedNotificationCenter.default()
        @MainActor func radio(_ on: Bool) { other.postNotificationName(on ? Floor.taken : Floor.free, object: "Dive Radio", userInfo: nil, deliverImmediately: true) }
        start(["This is being read when the other app has something to say to you.", "The end."], .mac); _ = await until(10) { r.word > 1 }
        radio(true); has("pauses while Dive Radio talks", await until(3) { r.state == .paused } != nil)
        radio(false); has("then carries on", await until(3) { r.state == .playing } != nil)
        r.pause(); radio(true); await wait(0.2); radio(false); await wait(0.4); same("but not if it was paused by hand", r.state, .paused); r.stop(); _ = floor
        }
        if part == "controls" { done() }

        // The whole app: shortcut, screen, voice, player. Needs T3 Code open.
        if let t3 = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.hasPrefix("T3 Code") == true }), AXIsProcessTrusted(),
           (try? await capture(app: t3))?.source == "message" {
            UserDefaults.standard.set(true, forKey: "welcomed")
            let a = App(); a.applicationDidFinishLaunching(Notification(name: .init("test"))); a.reader.muted = true; a.target = t3
            has("shortcut is free", Hotkey.shared.register(Shortcut.current))
            let press = Hotkey.shared.action
            a.follower.anywhere = true
            var heard: [(Spot, CGRect?)] = [], astray = 0, drawn = 0
            let pass = a.reader.heard
            a.reader.heard = {
                pass()
                guard a.reader.sounding, let now = a.cue?.cue?.spot else { return }
                if heard.last?.0 != now { heard.append((now, nil)) }
                guard let r = a.follower.rect, let i = heard.lastIndex(where: { $0.0 == a.follower.spot }) else { return }
                heard[i].1 = r
                if let d = a.follower.drawnAt { drawn += 1; if abs(d.midY - r.midY) > 4 || abs(d.midX - r.midX) > 4 { astray += 1 } }
            }
            press(); same("shortcut starts looking", a.reader.state, .looking); a.reader.stop(); await wait(1); same("closing while it looks means it stays closed", a.reader.state, .idle)
            press()
            let wait1 = await until(20) { a.reader.state == .playing }
            has("one press reads T3 Code (\(wait1 ?? -1)s, \(a.reader.queue.count) clips)", wait1 != nil && !a.reader.queue.isEmpty)
            // Kokoro's own timings against the length of the sound
            if let k = try? await Kokoro.shared.speak("The build is done, and 99% of the checks pass at $15 a month.", voice: "bm_george", speed: 1.2), let times = k.times {
                has("kokoro times every word in order \(times.map { ($0 * 100).rounded() / 100 })", times.count == 14 && times == times.sorted() && times[0] > 0 && times[13] < Double(k.buffer.frameLength) / 24_000)
            } else { has("kokoro gives timings", false) }
            await wait(2.5)
            if let folder = ProcessInfo.processInfo.environment["READOUT_SHOTS"] {
                shoot(PlayerView(reader: a.reader, source: a.source) {}, "player", folder)
            }
            _ = await until(20) { heard.filter { $0.1 != nil }.count > 12 || a.reader.state == .finished }
            let marked = heard.filter { $0.1 != nil }
            let place = (try? await capture(app: t3)).map { Narration($0.blocks).passages.first == a.reader.queue.first } ?? false
            if !place { print("skipped: the marker. T3 Code moved to another conversation while this ran. Run it again."); done() }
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
            a.reader.stop(); await wait(0.3); has("marker goes when closed", a.follower.rect == nil)
            press(); _ = await until(20) { a.reader.state == .playing }
            let spot = a.reader.index
            press(); same("second press pauses", a.reader.state, .paused)
            press(); has("third press carries on", await until(8) { a.reader.state == .playing } != nil && a.reader.index == spot)
            a.reader.stop()
        } else { let t3 = NSWorkspace.shared.runningApplications.filter { $0.localizedName?.hasPrefix("T3 Code") == true }; print("skipped: the whole app. T3 Code has to be open on a conversation with nothing selected. Found \(t3.count) running, permission \(AXIsProcessTrusted()), read as \(t3.isEmpty ? "nothing" : (try? await capture(app: t3[0]))?.source ?? "nothing").") }
        done()
    }
    RunLoop.main.run()
}

/// Pictures of the player and the settings, drawn by the app's own code: READOUT_SHOTS=folder ./build.sh test readout
/// Only the window server can draw glass, so they're taken with `screencapture`, over something for the glass to bend.
@MainActor func shoot(_ view: some View, _ name: String, _ folder: String, wait: Double = 1.2, behind: Color? = nil) {
    let sky = LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.42), Color(red: 0.55, green: 0.42, blue: 0.5), Color(red: 0.86, green: 0.55, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
    let framed = view.fixedSize().padding(36).background { if let behind { behind } else { sky } }
    let w = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 540, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    let v = NSHostingView(rootView: framed); w.contentView = v; w.isReleasedWhenClosed = false
    w.setContentSize(v.fittingSize); w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(wait))
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", "\(folder)/\(name).png"]
    try? p.run(); p.waitUntilExit(); w.close()
}
