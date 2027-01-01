// Run with ./build.sh test readout. In parts that don't depend on each other: words, sound, early, voices, controls, aim and app.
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
    // The app part shows the player and the marker on whatever is open, so nothing gets there by accident.
    guard let part = CommandLine.arguments.dropFirst().first, ["all", "words", "sound", "early", "voices", "controls", "aim", "app"].contains(part) else {
        print("Name a part: words, sound, early, voices, controls or aim. The app part shows on screen, and so does all."); exit(2)
    }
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
    same("a question in quotes has ended already", [Script.spoken("Ask: \"Which one?\""), Script.spoken("It said \"done\""), Script.spoken("(Nothing else.)")], ["Ask: \"Which one?\"", "It said \"done\".", "(Nothing else.)"])
    same("a foreign word in English letters", Pronounce.latin("the AI (Ишка) builds a café, объявление too"), "the AI (Ishka) builds a café, obyavleniye too")
    same("code", Script.spoken("a\nb\nc\nd", .code), "There's a 4-line code block here.")
    let long = Array(repeating: "This is a sentence of a sensible length.", count: 40).joined(separator: " ")
    let parts = clips([Block(kind: .text, text: long)])
    has("clips stay a sensible length (\(parts.map(\.count)))", parts.allSatisfy { $0.count <= 600 })
    same("nothing lost", parts.joined(separator: " "), long)

    same("timestamps skipped", clips([Block(kind: .text, text: "Done."), Block(kind: .text, text: "21:32"), Block(kind: .text, text: "22/12 21:48")]), ["Done."])
    same("however the chat writes them", ["yesterday at 0:48", "Yesterday at 2:02\u{202F}PM", "1/3 14:02", "12/22/2026 2:02 PM", "22.12. 14:02", "2026-12-22 14:02"].filter { !Narration.isTimestamp($0) }, [])
    same("but not words with a time in them", ["Yesterday at 0:48 it broke", "Lunch at 12:30", "1/3", "3.14", "2026-12-22"].filter(Narration.isTimestamp), [])

    // Said the way a person would read the page out
    func said(_ b: (Kind, String)...) -> [String] { clips(b.map { Block(kind: $0.0, text: $0.1) }).flatMap { $0.components(separatedBy: "\n") } }
    same("a numbered heading", said((.heading, "2. Margin"), (.text, "No player at all.")), ["Number 2: Margin.", "No player at all."])
    same("with the number as a word", Pronounce.text("Number 2: Margin.\n1. Open it."), "Number two: Margin.\nFirst: Open it.")
    same("a heading leads into its list", said((.heading, "The dot"), (.item, "Click it to pause, or drag it.")), ["The dot:", "Click it to pause, or drag it."])
    same("but a question stays one", said((.heading, "What changed?"), (.item, "Nothing you can see, apart from this.")), ["What changed?", "Nothing you can see, apart from this."])
    same("short items become one sentence", said((.text, "You need:"), (.item, "a passport"), (.item, "two photos"), (.item, "the form")), ["You need:", "a passport, two photos and the form."])
    same("a choice isn't turned into all of them", said((.text, "Pick one:"), (.item, "red"), (.item, "green"), (.item, "blue")), ["Pick one:", "red, green, blue."])
    same("longer items stay apart", said((.item, "The build is done and it passes."), (.item, "The app is installed.")).count, 2)
    same("steps keep their numbers", said((.item, "1. Open it"), (.item, "2. Close it")), ["1. Open it.", "2. Close it."])
    same("pictures are counted in each section", said((.heading, "1. Dot"), (.picture, "While it reads"), (.picture, "When you point at it"), (.heading, "2. Margin"), (.picture, "While it reads"), (.picture, "")),
         ["Number 1: Dot.", "Image 1: While it reads.", "Image 2: When you point at it.", "Number 2: Margin.", "Image 1: While it reads.", "Image 2."])
    same("one on its own isn't", said((.text, "Here it is."), (.picture, "The dot with its controls out")), ["Here it is.", "Image: The dot with its controls out."])
    let sections = (1...6).flatMap { [Block(kind: .heading, text: "Part \($0)"), Block(kind: .text, text: String(repeating: "This is what the part says. ", count: 9))] }
    has("lines are joined, and no heading is left at the end of a clip", clips(sections).count < 6 && clips(sections).allSatisfy { $0.hasPrefix("Part") && !$0.components(separatedBy: "\n").last!.hasPrefix("Part") })
    same("each line is a place to skip to", Passage("One two.\nThree four five.\nSix.").stops, [0, 2, 5])

    func box(_ role: String, _ c: [Node] = [], kind: String = "", sub: String = "", desc: String = "", width: Double = 600) -> Node { Node(role: role, subrole: sub, desc: desc, kind: kind, frame: CGRect(x: 0, y: 0, width: width, height: 20), children: c) }
    func seen(_ n: Node) -> [String] { Pick.blocks(n).map { "\($0.block.kind): \($0.block.text)" } }
    let sketch = g([t("T3 Code"), t("17:42")])
    same("a drawing with a caption is a picture, and what's drawn in it isn't read", seen(g([box("AXGroup", [sketch, g([t("While it reads")])], kind: "figure")])), ["picture: While it reads"])
    same("a table with a caption is still read", seen(g([box("AXGroup", [box("AXTable", [box("AXRow", [box("AXCell", [t("Cost")]), box("AXCell", [t("$5")])])]), g([t("Prices")])], kind: "figure")])), ["item: Cost, $5", "text: Prices"])
    same("pictures, but not icons or file names", seen(g([box("AXImage", desc: "The dot"), box("AXImage", desc: "Settings", width: 16), box("AXImage", desc: "IMG_2034.png"), box("AXImage", desc: "image", width: 120), box("AXButton", [box("AXImage", desc: "Opens larger")])])), ["picture: The dot", "picture: ", "picture: Opens larger"])
    same("a line that's all bold is a heading", seen(g([g([box("AXGroup", [t("The look")], sub: "AXStrongStyleGroup")]), g([box("AXGroup", [t("Player:")], sub: "AXStrongStyleGroup"), t(" dark glass")]), g([box("AXGroup", [t("Which do you want?")], sub: "AXStrongStyleGroup")])])), ["heading: The look", "text: Player: dark glass", "text: Which do you want?"])
    func sheet(_ rows: [[String]]) -> Node { box("AXTable", rows.map { box("AXRow", $0.map { box("AXCell", $0.isEmpty ? [] : [t($0)]) }) }) }
    same("a table row is one sentence", seen(sheet([["", "Before", "Now"], ["Start", "1.5 s", "0.3 s"]])), ["item: Start: Before, 1.5 s; Now, 0.3 s"])
    same("unless the cells say more", seen(sheet([["", "Before", "Now"], ["Notes", "Saved nothing, correctly", "Same"]])), ["item: Notes. Before: Saved nothing, correctly. Now: Same"])
    same("or have sentences in them", seen(sheet([["", "Before", "Now"], ["Start", "Slow. Very.", "Quick"]])), ["item: Start. Before: Slow. Very. Now: Quick"])
    same("the top row is read when it names the table", seen(sheet([["Voice", "Where it goes"], ["Kokoro", "Your Mac"]])), ["heading: Voice, Where it goes", "item: Kokoro: Your Mac"])
    let drawn = Node(role: "AXWebArea", children: [Node(role: "AXHeading", title: "1. Dot", children: [t("1. Dot")]), box("AXImage", desc: "The dot")])
    func message(_ who: String, _ s: String) -> Node { g([speaker(who), t(s)] + (who == "You" ? [] : [Node(role: "AXButton", desc: "Copy message")])) }
    let sent = Node(role: "AXWindow", children: [Node(role: "AXGroup", desc: "Conversation", children: [message("T3 Code", "An old reply."), message("You", "Show me."), g([drawn]), message("T3 Code", "Above is the dot.")])])
    same("a page made for the reply is read with it", Pick.conversation(sent)?.map(\.text), ["1. Dot", "The dot", "Above is the dot."])

    let endless = Array(repeating: "words with no full stop at all, only commas", count: 40).joined(separator: " ")
    let bits = clips([Block(kind: .text, text: endless)])
    has("text with no full stops is still cut up (\(bits.map(\.count)))", bits.allSatisfy { $0.count <= 601 })
    same("and nothing is lost", bits.joined(separator: " "), endless + ".")

    // Pointing at a word
    let el = (1...4).map { AXUIElementCreateApplication(pid_t(90_000 + $0)) }, para = "Open /Users/me/app/main.swift and run it."
    let told = Narration([Block(kind: .text, text: "First one.", pieces: [Piece(element: el[0], text: "First one.")]), Block(kind: .text, text: para, pieces: [Piece(element: el[1], text: para)])])
    func at(_ e: Int, _ word: String, _ whole: String) -> [Int]? { told.word(at: Spot(element: el[e], range: (whole as NSString).range(of: word))).map { [$0.index, $0.word] } }
    same("a word pointed at is the word read", [at(0, "one.", "First one."), at(1, "run", para), at(1, "/Users/me/app/main.swift", para)], [[0, 1], [0, 5], [0, 3]])
    let figure = Narration([Block(kind: .text, text: "Look.", pieces: [Piece(element: el[0], text: "Look.")]), Block(kind: .picture, text: "The dot", pieces: [Piece(element: el[1], text: "")])])
    same("the whole picture is marked while its name is said", figure.spots[0].dropFirst().map { $0 == Spot(element: el[1], range: nil) }, [true, true, true])
    same("and pointing at it reads from there", figure.word(at: Spot(element: el[1], range: nil)).map { [$0.index, $0.word] }, [0, 1])
    has("and somewhere else is somewhere else", told.word(at: Spot(element: el[2], range: NSRange(location: 0, length: 3))) == nil)
    let grid = (0..<12).map { CGRect(x: 10 + Double($0 % 4) * 50, y: 100 + Double($0 / 4) * 24, width: 44, height: 18) }
    has("finds the word at a point", grid.indices.allSatisfy { i in Aim.nearest(CGPoint(x: grid[i].midX, y: grid[i].midY), 12) { grid[$0] } == i })
    has("and the one beside a gap", [4, 5].contains(Aim.nearest(CGPoint(x: 57, y: 130), 12) { grid[$0] }))
    func line(_ s: String, _ e: Int) -> Node { let n = Node(role: "AXStaticText", value: s, frame: CGRect(x: 0, y: 0, width: 300, height: 16)); n.element = el[e]; return n }
    let chatty = Node(role: "AXWindow", children: [Node(role: "AXGroup", desc: "Conversation", children: [g([speaker("T3 Code"), line("The older reply.", 0)]), g([speaker("T3 Code"), line("The newer reply.", 1)])])])
    same("an older message can be picked", Pick.around(chatty, el[0])?.map(\.text), ["The older reply."])
    same("outside a chat it's from there on", Pick.around(Node(role: "AXWindow", children: [g([line("One.", 0)]), g([line("Two.", 1)]), g([line("Three.", 2)])]), el[1])?.map(\.text), ["Two.", "Three."])

    // A page flicked up and down like T3 Code's: it says where a word is every half a second, exactly, and stops at its end.
    func flicked(end: Double, in view: Bool = true) -> [Double] {   // how far out the marker is, 120 times a second
        var d = Drift(400), y = 400.0, said = 400.0, next = 0.0, out: [Double] = []
        d.report(400, at: 9)
        for i in 0..<720 {
            let t = Double(i) / 120, k = t.truncatingRemainder(dividingBy: 2), by = k < 0.9 ? ((Int(t / 2) % 2 == 0 ? -12 : 12) * exp(-k * 3)).rounded() : 0
            if by != 0 { d.scroll(by, at: 10 + t); if view { y = max(y + by, end) } }
            if t >= next, y != said { said = y; next = t + 0.515 }
            if i % 2 == 0 { d.report(said, at: 10 + t + 0.004) }
            out.append(abs(d.y - y))
        }
        return out
    }
    let free = flicked(end: -9999), ended = flicked(end: 200), elsewhere = flicked(end: 0, in: false)
    has("the marker stays on the word while the page scrolls (\(free.max()!) at most)", free.max()! <= 1)
    has("stops with the page at its end, and knows where that is from then on (\(ended.suffix(480).max()!) at most)", ended.suffix(480).max()! <= 1 && ended[200] == 0)
    has("and lets go of a page that isn't moving, each way (\(elsewhere.filter { $0 > 8 }.count) frames)", elsewhere.filter { $0 > 8 }.count < 160 && elsewhere.last! == 0)
    var carried = Drift(100); carried.scroll(-30, at: 1); carried.carry(50); carried.report(150, at: 1.01); same("the next word is found where the page has got to", carried.y, 120)
    carried.report(120, at: 1.02); same("and it stays there once the app says so", carried.y, 120)

    let row = [CGRect(x: 0, y: 0, width: 30, height: 16), CGRect(x: 34, y: 1, width: 20, height: 14), CGRect(x: 0, y: 24, width: 50, height: 16)]
    same("words join into lines", MarkerLayer.lines(row), [CGRect(x: 0, y: 0, width: 54, height: 16), row[2]])
    func saved(_ key: String) -> Voice? { try? JSONDecoder().decode(Voice.self, from: Data(#"{"name":"x","key":"\#(key)","engine":"eleven","note":""}"#.utf8)) }
    same("a voice saved before it had a model keeps the one it had", [saved("other")?.model, saved(Voice.river)?.model], [.flash, .turbo])
    let pair: [Voice] = ["Chris", "Adam"].flatMap { n in [Voice.Model.turbo, .flash].map { Voice(engine: .eleven, key: n, name: n, note: "", model: $0) } }
    same("and one saved with it gets it back", try? JSONDecoder().decode([Voice].self, from: JSONEncoder().encode(pair)), pair)
    same("voices sort by name, or by model", [1, 2].map { Voice.sorted(pair, by: $0).map { $0.name + " " + $0.modelName } },
         [["Adam v4 Turbo", "Adam Flash v2.5", "Chris v4 Turbo", "Chris Flash v2.5"], ["Adam v4 Turbo", "Chris v4 Turbo", "Adam Flash v2.5", "Chris Flash v2.5"]])
    same("any ElevenLabs voice can change model, and no other", [Voice(engine: .eleven, key: Voice.bill, name: "Bill", note: ""), .standard, .mac].map { $0.onEachModel.map(\.modelName) }, [["v4 Turbo", "Flash v2.5"], ["Kokoro"], ["macOS"]])
    let plan = try? JSONDecoder().decode(Eleven.Plan.self, from: Data(#"{"tier":"creator","character_count":42310,"character_limit":100000,"next_character_count_reset_unix":1800000000,"character_refresh_period":"monthly_period"}"#.utf8))
    same("the ElevenLabs plan says how much is left, and how much time", [plan?.left, plan?.timeLeft(Date(timeIntervalSince1970: 1_800_000_000 - 31 * 43_200))], [0.5769, 0.5])

    if let folder = ProcessInfo.processInfo.environment["READOUT_SHOTS"] { MainActor.assumeIsolated {
        let r = Reader(lingers: true, speed: 1.2); r.choose(.mac)
        for (i, n) in ["voice", "follow", "general"].enumerated() { shoot(SettingsView(reader: r, tab: i), "settings-\(n)", folder) }
        let shown = Source(); shown.app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first; r.muted = true; r.choose(.mac)
        r.start(["The build is done and every check passes, so it's ready to use.", "One thing needs you.", "Should I delete the old backups, or keep them until Friday?", "They take up nine gigabytes."].map { Passage($0) })
        shoot(PlayerView(reader: r, source: shown) {}, "player-reading", folder, wait: 2.2)
        shown.over = true; shoot(PlayerView(reader: r, source: shown) {}, "player-open", folder, wait: 0.8); shown.over = false
        shown.over = true
        shoot(PlayerView(reader: r, source: shown) {}, "player-on-black", folder, wait: 0.5, behind: .black)
        shown.over = false
        r.pause(); shoot(PlayerView(reader: r, source: shown) {}, "player-paused", folder, wait: 0.8)
        shown.over = true; shoot(PlayerView(reader: r, source: shown) {}, "player-on-white", folder, wait: 0.8, behind: .white); shown.over = false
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
        @MainActor func start(_ lines: [String], _ v: Voice? = nil, at i: Int = 0, word: Int = 0) { if let v { r.choose(v) }; r.start(lines.map { Passage($0) }, at: i, word: word) }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ limit: Double, _ ok: () -> Bool) async -> Double? {
            let t = Date(); while Date().timeIntervalSince(t) < limit { if ok() { return Date().timeIntervalSince(t) }; await wait(0.02) }; return nil
        }
        if part == "all" || part == "sound" {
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

        // Recordings: what was heard, and what the voice was given
        let kept = FileManager.default.temporaryDirectory.appending(path: "readout-checks-\(getpid())"), files = FileManager.default
        try? files.createDirectory(at: kept, withIntermediateDirectories: true)
        for n in ["2020-01-01 10.00.00.m4a", "2020-01-01 10.00.00.txt", "mine.txt"] { files.createFile(atPath: kept.appending(path: n).path, contents: Data("x".utf8)) }
        @MainActor func saved(_ kind: String) -> [URL] { ((try? files.contentsOfDirectory(at: kept, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == kind }.sorted { $0.path < $1.path } }
        r.recordTo = { kept }; r.speed = 1.5
        let t0 = Date(); start(["This is v2, and it is being recorded.", "And so is this second part."], .mac)
        _ = await until(10) { r.word > 2 }; r.pause(); await wait(2); r.resume()
        _ = await until(15) { r.state == .finished }; let took = Date().timeIntervalSince(t0); await wait(0.6)
        let sound = saved("m4a").first.flatMap { try? AVAudioFile(forReading: $0) }, length = sound.map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0
        has("a reading is recorded, without its pause (\(length)s of \(took)s)", saved("m4a").count == 1 && length > 2 && length < took - 1.5)
        var loudest: Float = 0
        if let sound, let b = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: AVAudioFrameCount(sound.length)) { try? sound.read(into: b); loudest = (0..<Int(b.frameLength)).map { abs(b.floatChannelData![0][$0]) }.max() ?? 0 }
        has("with the sound in it, though the speakers are off (\(loudest))", loudest > 0.05)
        let told = saved("txt").first.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        has("and what the voice was given", told.contains("Mac voice") && told.contains("version two") && told.contains("passage 2")); print(told)
        has("old recordings go, other files stay", !files.fileExists(atPath: kept.appending(path: "2020-01-01 10.00.00.m4a").path) && files.fileExists(atPath: kept.appending(path: "mine.txt").path))
        start(["Stopped."], .mac); r.stop(); start(["This one follows straight after."], .mac); _ = await until(10) { r.state == .finished }; await wait(0.6)
        has("one stopped before it spoke leaves nothing", saved("m4a").count == 2 && saved("txt").count == 3)
        r.sample(.mac); _ = await until(5) { r.sounding }; r.stop(); await wait(0.5); has("trying a voice isn't recorded", saved("m4a").count == 2)
        r.recordTo = { nil }; start(["Not this one."], .mac); _ = await until(10) { r.state == .finished }; await wait(0.5); has("nor anything once it's off", saved("m4a").count == 2)
        try? files.removeItem(at: kept)
        }
        if part == "sound" { done() }
        FakeEleven.standInIfOffline()
        if part == "all" || part == "early" {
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
        let a4 = await read("trails")
        has("silence at the end of a clip isn't waited through (\(a4.end - a4.start)s of \(sound + 1)s)", a4.end - a4.start < sound + 0.5 && a4.end - a4.start > sound - 0.1)
        // Six sentences, and the word pointed at is in the last of them
        let six = Array(repeating: long, count: 6).joined(separator: " "), far = count * 5 + 4, t0 = Date()
        start([six], fake("steady"), word: far); _ = await until(20) { r.started > t0 }
        has("a word late in a long clip doesn't wait for what's before it (\(r.started.timeIntervalSince(t0))s)", r.started.timeIntervalSince(t0) < FakeEleven.pace * 5 && r.word == far)
        _ = await until(20) { r.state == .finished }; has("and it carries on from there", r.word == count * 6 - 1 && Date().timeIntervalSince(r.started) < sound + 0.5)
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
        if part == "all" || part == "voices" {
        r.speed = 1.5; start(["The free voice, first clip.", "The free voice, second clip."], .standard)
        has("kokoro plays through", await until(60) { r.state == .finished } != nil && r.notice == nil)
        let river = Voice(engine: .eleven, key: Voice.river, name: "River", note: "")
        for line in ["To finish.", "First: restart the server, then open main dot swift."] {
            var pieces: [Snippet] = []
            try? await Eleven.stream(line, voice: river.key, model: river.model!, speed: 1, before: "Everything passes.", after: "Then you're done.") { pieces.append($0) }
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
        if part == "all" || part == "controls" {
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

        // The same, line by line within a clip
        start(["One two three.\nFour five six.\nSeven eight nine."], .mac); _ = await until(10) { r.word > 0 }
        r.skip(1); same("skips to the next line", [r.index, r.word], [0, 3]); r.skip(1); r.skip(-1); same("and back to the one before", [r.index, r.word], [0, 3]); r.stop()

        // Starting at a word
        let long = "This sentence has quite a few words in it, and the voice should be able to begin at any one of them. It then goes on to the end."
        start(["Before it.", long, "After it."], .mac); _ = await until(10) { r.word > 0 }
        r.jump(to: 1, word: 14); same("goes straight to the word", [r.index, r.word], [1, 14])
        var lowest = 99; let t0 = Date(); _ = await until(20) { if r.index == 1 { lowest = min(lowest, r.word) }; return r.index == 2 }
        let took = Date().timeIntervalSince(t0); has("never says what's before it (\(lowest), \(took)s)", lowest == 14)
        has("and carries on to the end", await until(20) { r.state == .finished } != nil && r.notice == nil)
        start(["One two three four.", long], .standard, at: 1, word: 14)
        lowest = 99; has("the free voice does too", await until(40) { if r.index == 1 { lowest = min(lowest, r.word) }; return r.word > 18 } != nil && lowest == 14); r.stop()

        // The dot keeps still and keeps its size. Only the pointer opens it, and only dragging moves it. All out of sight.
        let at = Source(), dot = PlayerPanel(reader: r, source: at, settings: {}, hover: { _ in })
        start(["The dot stays small while this is being read, and opens up under the pointer."], .mac); dot.show(at: NSPoint(x: -5000, y: -5000)); _ = await until(10) { r.word > 1 }; await wait(0.5)
        // A window that changed size would throw the dot sideways for a third of a second each time it opened.
        let small = dot.frame; @MainActor func steady(_ what: String) { same(what, dot.frame, small) }
        r.pause(); await wait(0.5); steady("pausing leaves the window alone")
        at.over = true; await wait(0.5); steady("so does opening it"); at.right = true; await wait(0.3); steady("on either side"); at.over = false; await wait(0.5); steady("and closing it"); at.right = false
        var hand = NSPoint(x: -5000, y: -5000); dot.pointer = { hand }
        func mouse(_ t: NSEvent.EventType) { if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: small.width / 2, y: small.height - PlayerView.edge - PlayerView.size / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: dot.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { dot.sendEvent(e) } }
        mouse(.leftMouseDown); await wait(0.1); mouse(.leftMouseUp); await wait(0.2); same("a click carries on", r.state, .playing)
        let was = UserDefaults.standard.array(forKey: "dot")
        mouse(.leftMouseDown); hand.x += 60; mouse(.leftMouseDragged); hand.x += 40; mouse(.leftMouseDragged); mouse(.leftMouseUp); await wait(0.5)
        same("a drag moves it", dot.frame.minX, small.minX + 100); same("and doesn't press it", r.state, .playing)
        UserDefaults.standard.set(was, forKey: "dot"); r.stop(); dot.orderOut(nil)

        // The other app talking
        let floor = Floor("Readout", r), other = DistributedNotificationCenter.default()
        @MainActor func radio(_ on: Bool) { other.postNotificationName(on ? Floor.taken : Floor.free, object: "Dive Radio", userInfo: nil, deliverImmediately: true) }
        start(["This is being read when the other app has something to say to you.", "The end."], .mac); _ = await until(10) { r.word > 1 }
        radio(true); has("pauses while Dive Radio talks", await until(3) { r.state == .paused } != nil)
        radio(false); has("then carries on", await until(3) { r.state == .playing } != nil)
        r.pause(); radio(true); await wait(0.2); radio(false); await wait(0.4); same("but not if it was paused by hand", r.state, .paused); r.stop(); _ = floor
        }
        if part == "controls" { done() }

        // Finding words in the real T3 Code by where they are. Only looks; nothing is shown or clicked.
        if part == "all" || part == "aim" {
            if let t3 = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.hasPrefix("T3 Code") == true }), AXIsProcessTrusted(),
               let w = AX.element(AXUIElementCreateApplication(t3.processIdentifier), "AXFocusedWindow"), let top = AX.frame(w) {
                let tree = AX.tree(w, deadline: Date().addingTimeInterval(2.5)), n = Narration(Pick.blocks(tree).map(\.block)), floor = Pick.composer(tree).flatMap(AX.frame)?.minY ?? top.maxY
                var tried = 0, right = 0, slow = 0.0
                for s in n.spots.joined().compactMap({ $0 }) where tried < 60 {
                    guard let r = Follower.bounds(s), r.height < 40, r.minY > top.minY + 110, r.maxY < floor - 30 else { continue }
                    tried += 1; let t = Date(), h = Aim.find(CGPoint(x: r.midX, y: r.midY), t3.processIdentifier); slow = max(slow, Date().timeIntervalSince(t))
                    if let h, CFEqual(h.spot.element, s.element), NSIntersectionRange(h.spot.range ?? NSRange(), s.range ?? NSRange()).length > 0 { right += 1 }
                }
                if tried == 0 { print("skipped: pointing at words. No text is in view.") } else { has("finds the word under the pointer in T3 Code (\(right) of \(tried), at most \(Int(slow * 1000)) ms)", right >= tried * 9 / 10) }
            } else { print("skipped: pointing at words. T3 Code has to be open.") }
        }
        if part == "aim" { done() }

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
                var at = CFRange(location: s.range?.location ?? 0, length: s.range?.length ?? 0), out: AnyObject?, b = CGRect.zero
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
@MainActor func shoot(_ view: some View, _ name: String, _ folder: String, wait: Double = 1.2, behind: Color? = nil) {
    let sky = LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.42), Color(red: 0.55, green: 0.42, blue: 0.5), Color(red: 0.86, green: 0.55, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
    // Lines of text behind it, so the glass has something to bend.
    let page = VStack(alignment: .leading, spacing: 9) { ForEach(0..<40, id: \.self) { i in Text("The build is done and every check passes, so it's ready to use whenever you are.").font(.system(size: 14)).lineLimit(1).fixedSize().offset(x: -Double(i * 37 % 90)) } }
    let framed = view.fixedSize().padding(36).background { ZStack { if let behind { behind } else { sky }; page.foregroundStyle(behind == .white ? .black : .white) }.clipped() }
    let w = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 540, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    let v = NSHostingView(rootView: framed); w.contentView = v; w.isReleasedWhenClosed = false
    // One pixel of it is on the screen, in the bottom left corner. Right off the screen, macOS doesn't draw it at all.
    w.collectionBehavior = [.stationary, .ignoresCycle]; w.ignoresMouseEvents = true; w.setContentSize(v.fittingSize)
    w.setFrameOrigin(NSPoint(x: 1 - w.frame.width, y: 1 - w.frame.height)); w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(wait))
    // Only the window server draws glass, so the picture has to come from it.
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", "\(folder)/\(name).png"]
    try? p.run(); p.waitUntilExit(); w.close()
}
