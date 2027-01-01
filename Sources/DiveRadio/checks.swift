// Run with ./build.sh test radio. Types into the real window with real key events, silently, in a temporary folder.
import AppKit
import SwiftUI
import VoiceCore

@MainActor func runChecks() {
    setvbuf(stdout, nil, _IONBF, 0)
    var bad = 0
    Floor.channel = "checks.\(getpid())"
    FakeEleven.standInIfOffline()
    func same<T: Equatable>(_ name: String, _ got: T, _ want: T) {
        if got == want { print("ok   \(name)") } else { bad += 1; print("FAIL \(name)\n  got  \(got)\n  want \(want)") }
    }
    func has(_ name: String, _ ok: Bool) { same(name, ok, true) }

    for (raw, want) in [("packing list", "packing list.md"), ("a.csv", "a.csv"), ("../../.zshrc", "zshrc.md"), ("/etc/hosts", "etc-hosts.md"), ("Budget v1.2", "Budget v1.2.md"), ("\"trip.md\"", "trip.md"), ("...", nil)] as [(String, String?)] {
        same("name \(raw)", Radio.fileName(raw), want)
    }

    NSApplication.shared.setActivationPolicy(.accessory)
    let home = FileManager.default.temporaryDirectory.appending(path: "radio-\(UUID().uuidString)")
    let radio = Radio(home: home), panel = RadioPanel(radio: radio) {}
    radio.reader.muted = true; radio.readNotes = true
    panel.setFrameAutosaveName("")
    panel.setFrameOrigin(NSPoint(x: -3000, y: -3000)); panel.orderFrontRegardless()   // shown, as at launch, but out of the way
    let shots = ProcessInfo.processInfo.environment["RADIO_SHOTS"]
    func shoot(_ name: String) {
        guard let shots, let v = panel.contentView else { return }
        v.layoutSubtreeIfNeeded()
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(shots)/\(name).png"))
    }
    func key(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        if mods.contains(.command) { _ = radio.box.performKeyEquivalent(with: e) } else { radio.box.keyDown(with: e) }
    }
    func type(_ s: String) { for c in s { c == "\n" ? key("\r", 36) : key(String(c), 0) } }
    func read(_ path: String) -> String? { try? String(contentsOf: home.appending(path: path), encoding: .utf8) }
    let today = "Notes/\(Radio.stamp(Date(), "yyyy-MM-dd")).md"

    Task { @MainActor in
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func until(_ limit: Double, _ ok: () -> Bool) async -> Double? {
            let t = Date(); while Date().timeIntervalSince(t) < limit { if ok() { return Date().timeIntervalSince(t) }; await wait(0.02) }; return nil
        }
        print("     voice: \(radio.reader.voice.name) at \(radio.reader.speed)×, on speakers: \(Mic.onSpeakers), mic can be muted: \(Mic.canMute)")
        radio.reader.warmUp(); await wait(2); has("box takes the cursor", panel.makeFirstResponder(radio.box)); shoot("1-ready")

        // Speaking on Return
        let asked = Date()
        type("The tickets are open. Do you want \"morning\" -- or lunch?\n")
        same("typed exactly as sent", radio.entries.last?.text, "The tickets are open. Do you want \"morning\" -- or lunch?")
        same("box is empty again", radio.box.string, "")
        same("speaks straight away", radio.reader.state, .playing)
        type("And this one waits its turn.\n")
        same("second message queues", Set(radio.reader.queue.compactMap(\.tag)).count, 2)
        has("a word gets marked", await until(20) { radio.reader.word > 2 } != nil); let first = radio.reader.started.timeIntervalSince(asked); has("voice starts within 2 seconds (\(first))", first < 2)
        shoot("2-speaking")
        has("moves to the second", await until(20) { radio.reader.index < radio.reader.queue.count && radio.reader.queue[radio.reader.index].tag == radio.entries.last?.id } != nil)
        has("then goes quiet", await until(20) { radio.reader.state == .idle } != nil)
        same("with the chosen voice", radio.reader.notice, nil)

        let next = Date(); type("Third time, now it's warm.\n"); _ = await until(10) { radio.reader.started > next }
        print("     warm start \(radio.reader.started.timeIntervalSince(next))s"); _ = await until(20) { radio.reader.state == .idle }

        // Notes
        type("/note buy oat milk\n")
        has("note is saved", read(today)?.hasSuffix(" buy oat milk\n") == true)
        same("and read out", radio.reader.queue.first?.text, "Noted: buy oat milk.")
        type("/NOTE second one\n")
        same("both notes in the day's file", read(today)?.components(separatedBy: "\n- ").count, 3)
        type("Note: the flight is at five.\n")
        same("a sentence starting with Note is speech", radio.entries.last?.kind, .said)
        key("\u{1B}", 53); same("Escape stops the voice", radio.reader.state, .idle)
        type("Say something.\n/stop\n"); same("so does /stop", radio.reader.state, .idle)

        // A whole file, sent as one burst with no gaps
        type("/file packing list\n# Niseko\n\n- gloves\n")
        same("Return is a new line in a file", radio.box.string, "# Niseko\n\n- gloves\n")
        same("saved as it goes", read("Files/packing list.md"), "# Niseko\n\n- gloves\n")
        await wait(0.3); shoot("3-file")
        type("- /done is only a command alone\n/done\n")
        same("file is right", read("Files/packing list.md"), "# Niseko\n\n- gloves\n- /done is only a command alone\n")
        same("back to speaking", [radio.page == nil, radio.box.string.isEmpty], [true, true])
        same("says it's saved", radio.reader.queue.last?.text, "Saved packing list, 3 lines.")
        type("/file packing list.md\n- hat\n/done\n")
        same("adds to an existing file", read("Files/packing list.md")?.hasSuffix("alone\n- hat\n"), true)
        same("and keeps the earlier one", (try? FileManager.default.contentsOfDirectory(atPath: home.path + "/Files/Earlier versions"))?.count, 1)
        type("/file empty\n/done\n"); same("no empty files", read("Files/empty.md"), nil)

        // One keystroke carrying several lines, as some agents send
        radio.reader.stop(); let before = radio.entries.count
        key("First line.\nSecond line.\n", 0)
        same("a burst is two messages", radio.entries.suffix(from: before).map(\.text), ["First line.", "Second line."])
        key("/file burst.txt\none\ntwo\n/done\n", 0)
        same("a burst can write a file", read("Files/burst.txt"), "one\ntwo\n")

        // Pasting, shortcuts, mistakes
        let board = NSPasteboard.general, old = board.pasteboardItems?.map { i in i.types.map { ($0, i.data(forType: $0)) } } ?? []
        board.clearContents(); board.setString("Pasted one.\nPasted two.", forType: .string)
        key("v", 9, .command)
        board.clearContents()
        board.writeObjects(old.map { types in let i = NSPasteboardItem(); types.forEach { t, d in if let d { i.setData(d, forType: t) } }; return i })
        same("paste waits for Return", radio.box.string, "Pasted one.\nPasted two.")
        type("\n"); same("then goes as one message", radio.entries.last?.text, "Pasted one.\nPasted two.")
        key("a", 0); key("\r", 36, .shift); key("b", 0); same("Shift Return is a new line", radio.box.string, "a\nb"); radio.box.string = ""
        radio.reader.stop()
        type("/Users/x is full\n"); same("unknown command isn't spoken", [radio.entries.last?.kind == .problem, radio.reader.state == .idle], [true, true])
        type("/note\n"); same("empty note is refused", radio.entries.last?.kind, .problem)
        type("/done\n"); same("done with no file", radio.entries.last?.kind, .problem)
        type("\n\n"); same("empty Return does nothing", radio.entries.last?.text, "No file is open, so there's nothing to finish.")
        type("Привет, всё готово.\n"); same("Russian", radio.entries.last?.text, "Привет, всё готово.")
        has("Russian is spoken", await until(20) { radio.reader.word > 0 } != nil); radio.reader.stop()
        radio.handle("/note buy oat milk"); radio.reader.stop(); await wait(0.4); shoot("4-feed")

        // One voice for both apps. In settings of its own, so the real choice isn't touched.
        let kept = "DiveRadio-voice-\(getpid())", shared = UserDefaults(suiteName: kept)!
        let readout = Reader(lingers: true, speed: 1.2, sharing: shared), dive = Reader(lingers: false, speed: 1.2, sharing: shared), pace = dive.speed
        readout.choose(.mac); has("a voice chosen in Readout reaches Dive Radio", await until(3) { dive.voice == .mac } != nil)
        dive.choose(Voice.kokoro[1]); has("and the other way round", await until(3) { readout.voice == Voice.kokoro[1] } != nil)
        same("it's still there next time", Reader(lingers: false, speed: 1.2, sharing: shared).voice, Voice.kokoro[1])
        same("the speed is left alone", dive.speed, pace)
        shared.removePersistentDomain(forName: kept)

        // The microphone: off and back on within a moment
        if Mic.canMute, !Mic.isMuted {
            Mic.mute(); let off = Mic.isMuted; Mic.restore()
            same("mic mutes and comes back", [off, Mic.isMuted], [true, false])
        } else { print("skip mic check") }
        has("instructions fit Skydive's 32 KB", Guide.instructions.utf8.count < 32_768); has("and name the shortcut", Guide.instructions.contains("Option + S"))
        has("shortcut is free", Hotkey.shared.register(Shortcut.current)); Hotkey.shared.unregister()

        try? FileManager.default.removeItem(at: home)
        print(bad == 0 ? "all passed" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
    NSApplication.shared.run()
}
