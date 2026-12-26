// Readout: reads the message in front of you out loud, from the menu bar.
import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let reader = Reader(), follower = Follower()
    private var item: NSStatusItem!
    private var panel: PlayerPanel!
    private var settings: NSWindow?
    var target: NSRunningApplication?   // the app David was last using, not Readout itself
    private var watch: AnyCancellable?
    private var hide: DispatchWorkItem?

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
        item.button?.toolTip = "Read the screen (\(Shortcut.current.label))"

        panel = PlayerPanel(reader: reader) { [weak self] in self?.openSettings() }
        watch = reader.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }
        reader.follow = { [weak self] in self?.follower.show($0) }
        Hotkey.shared.action = { [weak self] in self?.trigger() }
        Hotkey.shared.register(Shortcut.current)
        if ProcessInfo.processInfo.environment["READOUT_TRY"] != nil {   // for testing: read what's in front, silently
            reader.muted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.trigger() }
            for (i, s) in MarkerStyle.allCases.enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(i) * 2) { self.follower.style = s } }
        }
        reader.warmUp()
        refresh()
        if !AXIsProcessTrusted() || !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed"); openSettings()
        }
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return true }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            let m = NSMenu()
            m.addItem(withTitle: "Read the screen", action: #selector(readNow), keyEquivalent: "").target = self
            m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
            m.addItem(.separator())
            m.addItem(withTitle: "Quit Readout", action: #selector(NSApplication.terminate), keyEquivalent: "")
            item.menu = m; item.button?.performClick(nil); item.menu = nil
        } else { trigger() }
    }

    @objc private func readNow() { reader.pause(); trigger() }

    /// Playing: pause. Paused on the same message: carry on. Anything else: read what's in front now.
    private func trigger() {
        if reader.state == .looking { return }
        if reader.state == .playing { reader.pause(); return }
        guard let app = target, !app.isTerminated else { reader.say(ReadError.noWindow.localizedDescription); return }
        let paused = reader.state == .paused
        if !paused { reader.close(); reader.state = .looking; reader.warmUp() }
        Task {
            do {
                let seen = try await capture(app: app), clips = Script.passages(seen.blocks)
                if paused, clips.isEmpty || clips.first?.text == reader.clips.first { reader.resume(); return }
                if clips.isEmpty { reader.say(ReadError.nothingFound.localizedDescription) } else {
                    follower.begin(app, composer: seen.composer)
                    reader.start(clips)
                }
            } catch {
                if paused { reader.resume(); return }
                reader.say(error.localizedDescription)
                if case ReadError.needsAccessibility = error { openSettings() }
                if case ReadError.needsScreenRecording = error { openSettings() }
            }
        }
    }

    private func refresh() {
        let name = switch reader.state { case .playing: "pause.fill"; case .looking: "ellipsis"; default: "waveform" }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Readout")
        image?.isTemplate = true; item.button?.image = image
        hide?.cancel()
        if reader.state == .idle { panel.orderOut(nil); return }
        panel.fit(); panel.orderFrontRegardless()
        let linger: Double? = switch reader.state { case .finished: 4; case .message: 6; default: nil }
        if let linger {
            let w = DispatchWorkItem { [weak self] in self?.reader.close() }
            hide = w; DispatchQueue.main.asyncAfter(deadline: .now() + linger, execute: w)
        }
    }

    @objc func openSettings() {
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(reader: reader)))
            w.title = "Readout"; w.styleMask = [.titled, .closable, .fullSizeContentView]; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua); w.center(); settings = w
        }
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
            Script.clips(c.blocks).enumerated().forEach { print("\($0.offset + 1). \($0.element)\n   says: \(Pronounce.text($0.element))") }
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
    let out = Script.passages(blocks).map { ["text": Pronounce.text($0.text), "pause": $0.pause] as [String: Any] }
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
#if !TESTS
let delegate = MainActor.assumeIsolated { App() }
MainActor.assumeIsolated {
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
#else
runTests()
#endif
