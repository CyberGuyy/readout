// Readout: reads the message in front of you out loud, from the menu bar.
import AppKit
import AVFoundation
import Combine
import SwiftUI
import VoiceCore

// Black and white. The marker is a grey that shows on dark pages and light ones.
Look.accent = .white
Look.ink = Color(red: 0.11, green: 0.11, blue: 0.125)
Look.on = Color(white: 0.55)

/// Everything read is kept for a month, on this Mac only, so a strange noise can be found again.
enum Recordings {
    static let folder = URL.applicationSupportDirectory.appending(path: "Readout/Recordings")
    static var on: Bool { UserDefaults.standard.object(forKey: "keepRecordings") as? Bool ?? true }
    static func show() { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); NSWorkspace.shared.open(folder) }
}

@MainActor final class App: NSObject, NSApplicationDelegate {
    let reader = Reader(lingers: true, speed: 1.5), follower = Follower(), aim = Aim(), source = Source()
    private(set) var narration = Narration()
    private(set) var panel: PlayerPanel!
    private var item: NSStatusItem!, floor: Floor!
    private var settings: NSWindow?
    var target: NSRunningApplication?   // the app last used, not Readout itself
    private var watch: Set<AnyCancellable> = []
    private var hide: DispatchWorkItem?
    private var looking: Task<Void, Never>?
    private var hovering = false
    private(set) var cue: (index: Int, word: Int, paused: Bool, cue: Cue?)?

    func applicationDidFinishLaunching(_ n: Notification) {
        target = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app, app != .current, app.bundleIdentifier != "com.apple.loginwindow" { self?.target = app } }
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "Readout"
        item.button?.action = #selector(clicked); item.button?.target = self
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        nameShortcut()

        panel = PlayerPanel(reader: reader, source: source, settings: { [weak self] in self?.openSettings() }, hover: { [weak self] in self?.hovering = $0; self?.linger() })
        floor = Floor("Readout", reader)
        // Published values arrive just before they change, so look a moment later.
        reader.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &watch)
        reader.$notice.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.panel.fit() }.store(in: &watch)
        reader.recordTo = { Recordings.on ? Recordings.folder : nil }
        reader.heard = { [weak self] in self?.follow() }
        aim.pick = { [weak self] in self?.read(from: $0, in: $1) }
        Hotkey.shared.action = { [weak self] in self?.trigger() }
        Hotkey.shared.register(Shortcut.current)
        reader.warmUp()
        if !AXIsProcessTrusted() || !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed"); openSettings()
        }
    }

    func applicationWillTerminate(_ n: Notification) { reader.endRecording() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return true }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            let m = NSMenu()
            m.addItem(withTitle: "Read the screen", action: #selector(readNow), keyEquivalent: "").target = self
            if reader.state != .idle { m.addItem(withTitle: "Stop", action: #selector(stop), keyEquivalent: "").target = self }
            m.addItem(withTitle: "Show recordings", action: #selector(showRecordings), keyEquivalent: "").target = self
            m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
            m.addItem(.separator())
            m.addItem(withTitle: "Quit Readout", action: #selector(NSApplication.terminate), keyEquivalent: "")
            item.menu = m; item.button?.performClick(nil); item.menu = nil
        } else { trigger() }
    }
    private func nameShortcut() { item.button?.toolTip = "Read the screen (\(Shortcut.current.label))" }

    @objc private func readNow() { reader.stop(); trigger() }
    @objc private func stop() { reader.stop() }
    @objc private func showRecordings() { Recordings.show() }

    /// Playing: pause. Looking: never mind. Paused on the same message: carry on. Anything else: read what's in front now.
    private func trigger() {
        if reader.state == .looking { reader.stop(); return }
        if reader.state == .playing, reader.trying == nil { reader.pause(); return }
        guard let app = target, !app.isTerminated else { reader.say(ReadError.noWindow.localizedDescription); return }
        let paused = reader.state == .paused
        if !paused { reader.look() }
        reader.warmUp()
        let asked = reader.state
        looking?.cancel()
        looking = Task {
            let seen: Result<Capture, Error>
            do { seen = .success(try await capture(app: app)) } catch { seen = .failure(error) }
            guard !Task.isCancelled, reader.state == asked else { return }   // closed or carried on in the meantime
            switch seen {
            case .success(let c):
                let new = Narration(c.blocks)
                if paused, new.passages.isEmpty || new.passages.first?.text == reader.queue.first?.text { reader.resume(); return }
                if new.passages.isEmpty { reader.say(ReadError.nothingFound.localizedDescription); return }
                narration = new; cue = nil; source.app = app
                follower.begin(app, composer: c.composer)
                reader.start(new.passages)
            case .failure(let error):
                if paused { reader.resume(); return }
                reader.say(error.localizedDescription)
                if case ReadError.needsAccessibility = error { openSettings() }
                if case ReadError.needsScreenRecording = error { openSettings() }
            }
        }
    }

    /// Carries on from a word that was pointed at. In another message, that message becomes what's being read.
    private func read(from spot: Spot, in app: NSRunningApplication) {
        if let w = narration.word(at: spot) { reader.jump(to: w.index, word: w.word); return }
        looking?.cancel()
        looking = Task {
            let new = await Task.detached(priority: .userInitiated) { () -> (Narration, AXUIElement?)? in
                let ax = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(ax, 2)
                guard let w = AX.element(ax, "AXFocusedWindow") ?? AX.element(ax, "AXMainWindow") else { return nil }
                let t = AX.tree(w, deadline: Date().addingTimeInterval(2.5))
                return Pick.around(t, spot.element).map { (Narration($0), Pick.composer(t)) }
            }.value
            guard !Task.isCancelled, reader.state != .idle, let new, let w = new.0.word(at: spot) else { return }
            narration = new.0; cue = nil; source.app = app
            follower.begin(app, composer: new.1)
            reader.start(new.0.passages, at: w.index, word: w.word)
        }
    }

    /// Tells the marker where the word being said is, or that there isn't one.
    private func follow() {
        guard reader.sounding, reader.trying == nil else { follower.show(nil); return }
        let paused = reader.state == .paused
        if cue?.index != reader.index || cue?.word != reader.word || cue?.paused != paused {
            cue = (reader.index, reader.word, paused, narration.cue(reader.index, reader.word, paused: paused))
        }
        follower.show(cue?.cue)
    }

    private func drawIcon() {
        let on = reader.trying == nil && [.playing, .paused, .looking].contains(reader.state)
        item.button?.image = Glyph.menuBar(lit: on, faint: reader.state == .paused)
    }

    private func refresh() {
        drawIcon()
        aim.active = reader.trying == nil && !reader.queue.isEmpty && [.playing, .paused, .finished].contains(reader.state)
        // Trying a voice in Settings has its own stop button.
        if reader.state == .idle || (reader.trying != nil && reader.state == .playing) { hide?.cancel(); panel.go(); return }
        panel.come(); linger()
    }

    /// Finished or a message: leaves by itself after a moment, but not from under the pointer.
    private func linger() {
        hide?.cancel()
        let after: Double? = switch reader.state { case .finished: 4; case .message: 7; default: nil }
        guard let after, !hovering else { return }
        let w = DispatchWorkItem { [weak self] in self?.reader.stop() }
        hide = w; DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }

    @objc func openSettings() {
        if settings == nil { settings = settingsWindow("Readout", SettingsView(reader: reader) { [weak self] in self?.nameShortcut() }) }
        NSApp.activate(); settings?.makeKeyAndOrderFront(nil)
    }
}

// `Readout --dump "T3 Code (Nightly)"` prints what would be read from that app, without speaking.
let args = CommandLine.arguments
if args.count > 2, args[1] == "--dump" {
    guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == args[2] }) else { print("not running"); exit(1) }
    _ = NSApplication.shared   // reading a picture of a window needs a connection to the screen
    Task {
        do {
            let t = Date(), c = try await capture(app: app)
            print("[\(c.source), \(Int(Date().timeIntervalSince(t) * 1000)) ms]")
            Narration(c.blocks).passages.map(\.text).enumerated().forEach { print("\($0.offset + 1). \($0.element)\n   says: \(Pronounce.text($0.element))") }
            exit(0)
        } catch { print("error:", error.localizedDescription); exit(1) }
    }
    dispatchMain()
}
// `Readout --warm` does the slow part of the first run after an update: macOS prepares the voice and the
// text recogniser for each new build, which takes about a minute. build.sh runs it.
if args.contains("--warm") {
    Task {
        _ = try? await Kokoro.shared.speak("Ready.", voice: Voice.standard.key, speed: 1)
        let c = CGContext(data: nil, width: 400, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        _ = try? OCR.recognise(c.makeImage()!)
        exit(0)
    }
    dispatchMain()
}
// `Readout --script <file.md>` prints what the voice would be given for a piece of Markdown.
if args.count > 2, args[1] == "--script" {
    let blocks = Pick.plain((try? String(contentsOfFile: args[2], encoding: .utf8)) ?? "")
    let out = Narration(blocks).passages.map { ["text": Pronounce.text($0.text), "pause": $0.pause] as [String: Any] }
    print(String(decoding: try! JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .withoutEscapingSlashes]), as: UTF8.self))
    exit(0)
}
// `Readout --samples <folder> "Some text" [speed]` saves the free voices as sound files, for comparing.
if args.count > 3, args[1] == "--samples" {
    Task {
        for v in Voice.kokoro {
            do {
                let t = Date(), b = try await Kokoro.shared.speak(Pronounce.text(args[3]), voice: v.key, speed: args.count > 4 ? Double(args[4])! : 1).buffer
                let f = try AVAudioFile(forWriting: URL(fileURLWithPath: args[2]).appending(path: "kokoro-\(v.name.lowercased()).wav"), settings: audioFormat.settings)
                try f.write(from: b)
                print(v.name, Double(b.frameLength) / 24_000, "s of sound in", Int(Date().timeIntervalSince(t) * 1000), "ms")
            } catch { print(v.name, "failed:", error) }
        }
        exit(0)
    }
    dispatchMain()
}
#if !CHECKS
let delegate = MainActor.assumeIsolated { App() }
MainActor.assumeIsolated {
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
#else
MainActor.assumeIsolated { if args.count > 3, args[1] == "--record" { record(args[2], to: args[3]) } else if args.count > 2, args[1] == "--look", let p = pid_t(args[2]) { look(p) } else { runChecks() } }
#endif
