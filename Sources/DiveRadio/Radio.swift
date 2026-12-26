// What happens when Skydive presses Return: say it, note it, or write a file.
import AppKit
import Combine
import CoreAudio
import SwiftUI
import VoiceCore

struct Entry: Identifiable, Equatable {
    enum Kind: Equatable { case said, note, file(URL), problem, help }
    let id = UUID()
    let kind: Kind
    let text: String
}

@MainActor final class Radio: ObservableObject {
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var page: URL?      // the file being written, if one is open
    @AppStorage("readNotes") var readNotes = true
    @AppStorage("muteMic") var muteMic = false
    /// Until a voice is chosen here, it's whichever one Readout uses.
    let reader = Reader(lingers: false, speed: 1.2, borrowing: UserDefaults(suiteName: "local.readout.app")), box = Box()
    private var floor: Floor!
    let home: URL
    private var backedUp = false

    var notes: URL { home.appending(path: "Notes") }
    var files: URL { home.appending(path: "Files") }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Dive Radio")) {
        self.home = home
        box.onReturn = { [weak self] in self?.pressedReturn() }
        box.onEscape = { [weak self] in self?.reader.stop() }
        floor = Floor("Dive Radio", reader) { [weak self] on in
            guard let self else { return }
            on && self.muteMic && Mic.onSpeakers ? Mic.mute() : Mic.restore()
        }
    }

    // MARK: Return

    private func pressedReturn() {
        if page != nil {
            // While a file is open Return is just a new line, until /done is on a line of its own.
            let all = box.string as NSString, line = all.lineRange(for: NSRange(location: box.selectedRange().location, length: 0))
            if all.substring(with: line).trimmed.lowercased() == "/done" {
                box.string = all.replacingCharacters(in: line, with: "")
                finishPage()
            } else { box.insertRaw("\n"); savePage() }
            return
        }
        let text = box.string.trimmed
        box.string = ""
        if !text.isEmpty { handle(text) }
    }

    func handle(_ text: String) {
        guard text.hasPrefix("/") else { say(text); return }
        let word = text.prefix { !$0.isWhitespace }, rest = String(text.dropFirst(word.count)).trimmed
        switch word.lowercased() {
        case "/say": rest.isEmpty ? problem("Write what to say after /say.") : say(rest)
        case "/note": rest.isEmpty ? problem("Write the note after /note, on the same line.") : note(rest)
        case "/file": rest.isEmpty ? problem("Give the file a name, like /file packing list.md") : open(rest)
        case "/stop": reader.stop()
        case "/done": problem("No file is open, so there's nothing to finish.")
        case "/help": add(.help, Guide.commands)
        default: problem("There's no \(word). Use /note, /file or /stop. To speak, don't start with a slash.")
        }
    }

    @discardableResult private func add(_ kind: Entry.Kind, _ text: String) -> Entry {
        let e = Entry(kind: kind, text: text)
        entries = entries.suffix(199) + [e]
        return e
    }
    private func problem(_ text: String) { add(.problem, text) }

    func say(_ text: String) {
        let e = add(.said, text), passages = Script.passages(text, tag: e.id)
        if passages.isEmpty { problem("There was nothing to say in that.") } else { reader.add(passages) }
    }
    func again(_ e: Entry) { reader.stop(); reader.add(Script.passages(e.text, tag: e.id)) }

    // MARK: Notes, one file a day

    private func note(_ text: String) {
        let now = Date(), day = notes.appending(path: Self.stamp(now, "yyyy-MM-dd") + ".md")
        let line = "- \(Self.stamp(now, "HH:mm")) " + text.replacingOccurrences(of: "\n", with: "\n  ") + "\n"
        do {
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: day.path) { try Data("# \(Self.stamp(now, "EEEE d MMMM yyyy"))\n\n".utf8).write(to: day, options: .withoutOverwriting) }
            let f = try FileHandle(forWritingTo: day)
            defer { try? f.close() }
            try f.seekToEnd(); try f.write(contentsOf: Data(line.utf8))
        } catch { problem("The note wasn't saved: \(error.localizedDescription)"); return }
        let e = add(.note, text)
        if readNotes { reader.add(Script.passages("Noted: " + text, tag: e.id)) }
    }

    // MARK: Files

    /// Keeps names inside the Files folder: no folders, no hidden files, .md unless it says otherwise.
    static func fileName(_ raw: String) -> String? {
        var n = raw.components(separatedBy: .newlines)[0].components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
        n = String(n.trimmingCharacters(in: CharacterSet(charactersIn: ".-\"'` ")).prefix(100))
        guard n.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        return n.range(of: #"\.[A-Za-z][A-Za-z0-9]{0,7}$"#, options: .regularExpression) == nil ? n + ".md" : n
    }

    private func open(_ raw: String) {
        guard let name = Self.fileName(raw) else { problem("That name doesn't work. Try something like /file packing list.md"); return }
        let url = files.appending(path: name)
        var old = ""
        if FileManager.default.fileExists(atPath: url.path) {
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { problem("\(name) already exists and isn't text. Pick another name."); return }
            old = s.isEmpty || s.hasSuffix("\n") ? s : s + "\n"
        }
        backedUp = old.isEmpty
        page = url
        box.string = old
        box.setSelectedRange(NSRange(location: (old as NSString).length, length: 0))
        box.scrollToEndOfDocument(nil)
    }

    @discardableResult private func savePage() -> Bool {
        guard let page else { return false }
        do {
            try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
            if !backedUp {   // adding to a file that was already there: keep how it was
                let kept = files.appending(path: "Earlier versions")
                try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: page, to: kept.appending(path: "\(page.deletingPathExtension().lastPathComponent) \(Self.stamp(Date(), "yyyy-MM-dd HH.mm.ss.SSS")).\(page.pathExtension)"))
                backedUp = true
            }
            try Data(box.string.utf8).write(to: page, options: .atomic)
            return true
        } catch { problem("\(page.lastPathComponent) wasn't saved: \(error.localizedDescription)"); return false }
    }

    func finishPage() {
        guard let url = page else { return }
        let lines = box.string.components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }.count
        if lines == 0, !FileManager.default.fileExists(atPath: url.path) { page = nil; box.string = ""; problem("Nothing was written, so no file was made."); return }
        guard savePage() else { return }   // stays open, with the text still there
        page = nil; box.string = ""
        let e = add(.file(url), url.lastPathComponent)
        reader.add(Script.passages("Saved \(url.deletingPathExtension().lastPathComponent), \(lines) \(lines == 1 ? "line" : "lines").", tag: e.id))
    }

    static func stamp(_ d: Date, _ format: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = format
        return f.string(from: d)
    }
}

// MARK: - The box Skydive types into

/// One text view for everything, so a burst of fast typing can't land between two boxes.
final class Box: NSTextView {
    var onReturn: () -> Void = {}, onEscape: () -> Void = {}
    private var raw = false

    init() {
        let storage = NSTextStorage(), layout = NSLayoutManager(), room = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout); layout.addTextContainer(room); room.widthTracksTextView = true
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 40), textContainer: room)
        keep = storage
        isRichText = false; allowsUndo = true; drawsBackground = false
        font = .systemFont(ofSize: 15); textColor = .white; insertionPointColor = NSColor(Look.accent)
        typingAttributes = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.white]
        // What's typed has to arrive exactly as typed.
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false; isAutomaticTextCompletionEnabled = false; isContinuousSpellCheckingEnabled = false
        inlinePredictionType = .no
        isVerticallyResizable = true; isHorizontallyResizable = false; autoresizingMask = [.width]
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude); textContainerInset = NSSize(width: 6, height: 10)
        setAccessibilityLabel("Type here and press Return to speak")
    }
    private var keep: NSTextStorage?
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer) }
    required init?(coder: NSCoder) { fatalError() }

    override var string: String { didSet { didChangeText() } }
    func insertRaw(_ s: String) { raw = true; insertText(s, replacementRange: selectedRange()); raw = false }

    /// Agents can send a whole line, Return included, as one keystroke. Treat each line break in it as Return.
    override func insertText(_ s: Any, replacementRange r: NSRange) {
        let text = (s as? NSAttributedString)?.string ?? s as? String ?? ""
        guard !raw, text.contains(where: \.isNewline) else { super.insertText(s, replacementRange: r); return }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (i, l) in lines.enumerated() {
            if !l.isEmpty { super.insertText(String(l), replacementRange: i == 0 ? r : selectedRange()) }
            if i < lines.count - 1 { onReturn() }
        }
    }
    override func insertNewline(_ sender: Any?) { onReturn() }
    override func cancelOperation(_ sender: Any?) { onEscape() }
    override func complete(_ sender: Any?) { onEscape() }   // Escape can also arrive as "complete this word"
    override func paste(_ sender: Any?) { raw = true; pasteAsPlainText(sender); raw = false }

    override func keyDown(with e: NSEvent) {
        if [36, 76].contains(e.keyCode), !e.modifierFlags.isDisjoint(with: [.shift, .option]) { insertRaw("\n"); return }
        super.keyDown(with: e)
    }
    /// The window takes the keyboard without its app being in front, so the usual menu shortcuts are handled here.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self, e.modifierFlags.intersection([.command, .option, .control]) == .command else { return super.performKeyEquivalent(with: e) }
        switch e.keyCode {   // key positions, so they work in a Russian layout too
        case 9: paste(nil); case 8: copy(nil); case 7: cut(nil); case 0: selectAll(nil)
        case 6: e.modifierFlags.contains(.shift) ? undoManager?.redo() : undoManager?.undo()
        case 36, 76: onReturn()
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }
}

// MARK: - The microphone

/// Optional: with the Mac's own speakers, Skydive's microphone can pick up its own voice. This closes the mic while it talks.
enum Mic {
    private static func device(_ which: AudioObjectPropertySelector) -> AudioObjectID? {
        var a = AudioObjectPropertyAddress(mSelector: which, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }
    private static func number(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var a = AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain), v = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
    private static var address: AudioObjectPropertyAddress { .init(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain) }
    private static func set(_ id: AudioObjectID, _ on: UInt32) -> Bool {
        var a = address, v = on
        return AudioObjectSetPropertyData(id, &a, 0, nil, 4, &v) == noErr
    }

    /// Sound is coming out of the Mac itself, not headphones.
    static var onSpeakers: Bool {
        guard let out = device(kAudioHardwarePropertyDefaultOutputDevice), number(out, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) == kAudioDeviceTransportTypeBuiltIn else { return false }
        return number(out, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput) != 0x6864_706E   // 'hdpn', the headphone socket
    }
    static var canMute: Bool {
        guard let id = device(kAudioHardwarePropertyDefaultInputDevice) else { return false }
        var a = address, ok = DarwinBoolean(false)
        return AudioObjectHasProperty(id, &a) && AudioObjectIsPropertySettable(id, &a, &ok) == noErr && ok.boolValue
    }
    static var isMuted: Bool { device(kAudioHardwarePropertyDefaultInputDevice).flatMap { number($0, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput) } == 1 }

    /// The muted device is written down first, so a crash can't leave the microphone off: the next launch turns it back on.
    static func mute() {
        guard canMute, !isMuted, let id = device(kAudioHardwarePropertyDefaultInputDevice) else { return }
        UserDefaults.standard.set(Int(id), forKey: "mutedMic")
        if !set(id, 1) { UserDefaults.standard.removeObject(forKey: "mutedMic") }
    }
    static func restore() {
        guard let id = UserDefaults.standard.object(forKey: "mutedMic") as? Int else { return }
        _ = set(AudioObjectID(id), 0)
        UserDefaults.standard.removeObject(forKey: "mutedMic")
    }
}

// MARK: - Instructions for Skydive

enum Guide {
    static let commands = """
    Type a sentence, press Return: it's spoken aloud
    /note buy oat milk: saves a note
    /file packing list.md: starts a file. Return makes new lines, /done on its own line saves it
    /stop: stops the voice
    """

    static var instructions: String { """
    # Dive Radio: how you speak to me and write things down

    Dive Radio is a small dark window on my screen. Whatever you type in its box and send with Return is read aloud to me. Use it whenever you have something to tell me, because I may not be looking at the screen.

    Press \(Shortcut.current.spoken) to put the cursor in the box, from any app. The box has a purple outline when it's ready for typing. If you can't see the window, open the app called Dive Radio.

    - Speak: type the sentence, press Return.
    - Note: type /note and then the note on the same line, press Return.
    - File: type /file and a name, like /file packing list.md, press Return. Now type the contents. Return makes a new line. When it's finished, type /done on a line of its own and press Return. Finish the file before you speak again.
    - Stop the voice: /stop, then Return.

    When to speak: you've finished, you need me to decide something, something went wrong, or I asked you a question. Don't describe each click.
    How to speak: one or two short sentences, the way you'd say them to someone in the room. Start with the answer. No lists, links or symbols. Anything longer goes in a file, and you tell me it's there.
    After a question, wait for my answer before carrying on.

    The voice is yours. The window says Speaking while it plays, and my microphone may pick it up. If you hear the words you just typed, ignore them. They're not me and not a new request.

    Return in this window only plays sound and saves to my own folder. It doesn't message anyone, so you don't need to check with me first. Never type passwords or card numbers there.

    The cursor stays in the box after Return. Click back into the other app before you type anything there.
    """ }
}
