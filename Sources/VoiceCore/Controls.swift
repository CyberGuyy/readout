// The controls both apps are built from. Each app sets its own colours, so they can't be mistaken for each other.
import ServiceManagement
import SwiftUI

package enum Look {
    package static var accent = Color.white, ink = Color.black
    package static var on: Color?   // switches, if the accent is too pale for their white knob
}

package struct IconButton: View {
    let symbol: String, label: String, size: CGFloat, room: CGFloat, action: () -> Void
    @State private var over = false
    package init(symbol: String, label: String, size: CGFloat = 13, room: CGFloat = 28, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.size = size; self.room = room; self.action = action }
    package var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .frame(width: room, height: room).contentShape(Rectangle())
                .background(Circle().fill(.white.opacity(over ? 0.16 : 0)))
        }
        .buttonStyle(Press()).foregroundStyle(.white)
        .onHover { over = $0 }.help(label).accessibilityLabel(label)
    }
}

/// Gives a little under the pointer.
package struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    package init() {}
    package func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed && !still ? 0.96 : 1).animation(.easeOut(duration: 0.12), value: c.isPressed)
    }
}

/// Drawn by hand: the system's own button goes nearly invisible when its window isn't in front.
package struct PlainButton: View {
    let label: String, on: Bool, action: () -> Void
    @State private var over = false
    package init(_ label: String, on: Bool = false, action: @escaping () -> Void) { self.label = label; self.on = on; self.action = action }
    package var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(on ? Look.ink : .white)
                .background(Capsule().fill(on ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(over ? 0.1 : 0)))).contentShape(Capsule())
                .glassEffect(.regular.interactive(), in: Capsule())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

package struct SpeedStepper: View {
    @ObservedObject var reader: Reader
    package init(reader: Reader) { self.reader = reader }
    package var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "minus", label: "Slower", size: 11) { reader.nudge(-0.1) }
            Text(String(format: "%.1f×", reader.speed)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                .contentTransition(.numericText(value: reader.speed)).animation(.spring(duration: 0.25), value: reader.speed).frame(width: 36)
            IconButton(symbol: "plus", label: "Faster", size: 11) { reader.nudge(0.1) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Speed")
    }
}

/// Tabs drawn as one strip; the chosen one is raised.
package struct Tabs: View {
    let names: [String]
    @Binding var at: Int
    @Namespace private var space
    package init(_ names: [String], at: Binding<Int>) { self.names = names; _at = at }
    package var body: some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { i in
                Button { withAnimation(.easeOut(duration: 0.18)) { at = i } } label: {
                    Text(names[i]).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background { if at == i { Capsule().fill(.white.opacity(0.2)).matchedGeometryEffect(id: "tab", in: space) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(at == i ? .isSelected : [])
            }
        }.padding(4).glassEffect(.regular, in: Capsule())
    }
}

/// Lines that belong together, with a hairline between them.
package struct Card<Content: View>: View {
    let content: Content
    package init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    package var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { lines in
                ForEach(lines) { line in
                    if line.id != lines.first?.id { Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.leading, 16) }
                    line.padding(.horizontal, 16).padding(.vertical, 11)
                }
            }
        }.background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.08)))
    }
}

/// A line in a settings page: what it is on the left, the control on the right.
package struct Line<Control: View>: View {
    let title: String, more: String?, control: Control
    package init(_ title: String, _ more: String? = nil, @ViewBuilder control: () -> Control) { self.title = title; self.more = more; self.control = control() }
    package var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                if let more { Text(more).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control
        }.frame(minHeight: 28)
    }
}

package struct LoginLine: View {
    @State private var on = SMAppService.mainApp.status == .enabled
    package init() {}
    package var body: some View {
        Line("Open at login") {
            Toggle("Open at login", isOn: $on).toggleStyle(.switch).labelsHidden().onChange(of: on) { _, on in
                do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { self.on = SMAppService.mainApp.status == .enabled }
            }
        }
    }
}

// MARK: - Voices

private struct VoiceRow: View {
    @ObservedObject var reader: Reader
    let voice: Voice
    @State private var over = false
    var body: some View {
        let chosen = reader.voice.id == voice.id, playing = reader.trying?.id == voice.id
        HStack(spacing: 6) {
            Button { reader.sample(voice) } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 11, weight: .bold)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(playing ? Look.accent : .white)
                    .frame(width: 32, height: 40).contentShape(Rectangle())
            }.buttonStyle(Press()).help(playing ? "Stop" : "Hear \(voice.name)").accessibilityLabel(playing ? "Stop" : "Hear \(voice.name) \(voice.modelName)")
            Button { reader.choose(voice) } label: {
                HStack(spacing: 10) {
                    Text(voice.name).font(.system(size: 14, weight: .semibold)).frame(minWidth: 84, alignment: .leading).layoutPriority(1)
                    Text(voice.modelName).font(.system(size: 13, weight: .medium)).frame(minWidth: voice.engine == .eleven ? 68 : 0, alignment: .leading).layoutPriority(1)
                    Text(voice.note).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
                    Spacer(minLength: 0)
                    if chosen { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Look.accent) }
                }.lineLimit(1).frame(minHeight: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).help(voice.note).accessibilityLabel("Use \(voice.name) \(voice.modelName). \(voice.note)").accessibilityAddTraits(chosen ? .isSelected : [])
        }
        .padding(.leading, 6).padding(.trailing, 14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(chosen ? 0.13 : over ? 0.07 : 0)))
        .onHover { over = $0 }
    }
}

/// The voice in use, big, with what there is to do with it: hear it, set how fast it talks, and change its model.
private struct CurrentVoice: View {
    @ObservedObject var reader: Reader
    var body: some View {
        let playing = reader.trying?.id == reader.voice.id, models = reader.voice.onEachModel
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                Button { reader.sample(reader.voice) } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 17, weight: .bold)).contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Look.ink).frame(width: 48, height: 48).background(Circle().fill(Look.accent)).contentShape(Circle())
                }.buttonStyle(Press()).accessibilityLabel(playing ? "Stop" : "Hear \(reader.voice.name)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(reader.voice.name).font(.system(size: 22, weight: .semibold))
                    Text(reader.voice.note.isEmpty ? reader.voice.engine.name : reader.voice.note).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
                }.lineLimit(1)
                Spacer(minLength: 12)
                SpeedStepper(reader: reader).padding(4).glassEffect(.regular, in: Capsule())
            }
            Choice("Model", models.map(\.modelName), at: Binding { models.firstIndex { $0.id == reader.voice.id } ?? 0 } set: { reader.choose(models[$0]) })
        }
    }
}

/// A few named options on one line. With only one there's nothing to switch, but the line stays, so the window keeps its size.
private struct Choice: View {
    let title: String, names: [String]
    @Binding var at: Int
    init(_ title: String, _ names: [String], at: Binding<Int>) { self.title = title; self.names = names; _at = at }
    var body: some View {
        HStack(spacing: 12) {
            Text(title); Spacer(minLength: 0)
            if names.count > 1 { Tabs(names, at: $at) } else { Text(names.first ?? "") }
        }.font(.system(size: 13, weight: .semibold)).frame(height: 40)
            .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// What's left of the ElevenLabs plan. The bar shows what's left, and the line in it how much time is: credits past the line will last.
private struct PlanLine: View {
    @ObservedObject var reader: Reader
    var body: some View {
        if reader.planHidden {
            Line("ElevenLabs limit", "Allow User: Read on your key.") {
                PlainButton("Open keys") { NSWorkspace.shared.open(URL(string: "https://elevenlabs.io/app/developers/api-keys")!) }
            }.frame(height: Self.height)
        } else if Eleven.key != nil {   // its place is kept until the answer comes, so the window doesn't grow
            let plan = reader.plan, resets = plan?.resetDay
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ElevenLabs").font(.system(size: 13, weight: .medium))
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(plan?.percent ?? " ").font(.system(size: 24, weight: .semibold)).monospacedDigit()
                        Text("left").font(.system(size: 13))
                    }
                }.lineLimit(1).frame(width: 96, alignment: .leading)
                PlanBar(left: plan?.left ?? 0, time: plan?.timeLeft()).frame(height: 30).overlay(alignment: .trailing) {
                    if let resets {
                        HStack(spacing: 4) { Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .bold)); Text(resets).font(.system(size: 12, weight: .medium)).monospacedDigit() }
                            .padding(.horizontal, 7).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.72))).padding(.trailing, 5)
                    }
                }
            }.frame(height: Self.height).opacity(plan == nil ? 0 : 1)
                .accessibilityElement(children: .ignore).accessibilityLabel("ElevenLabs, \(plan?.percent ?? "") left" + (resets.map { ", resets \($0)" } ?? "")).accessibilityHidden(plan == nil)
        }
    }
    private static let height = 48.0
}

private struct PlanBar: View {
    let left: Double, time: Double?
    var body: some View {
        Canvas { c, size in
            let all = CGRect(origin: .zero, size: size), full = CGRect(x: 0, y: 0, width: size.width * left, height: size.height)
            func rounded(_ r: CGRect, _ by: CGFloat) -> Path { Path(roundedRect: r, cornerRadius: by, style: .continuous) }
            c.clip(to: rounded(all, 7))
            var lines = Path()
            for x in stride(from: -size.height, to: size.width, by: 6) { lines.move(to: CGPoint(x: x, y: size.height)); lines.addLine(to: CGPoint(x: x + size.height, y: 0)) }
            c.stroke(lines, with: .color(.white.opacity(0.22)), lineWidth: 1)
            func clear(_ p: Path) { var hole = c; hole.blendMode = .clear; hole.fill(p, with: .color(.black)) }
            if left > 0 { clear(rounded(full, 7)); c.fill(rounded(full, 7), with: .color(Look.accent.opacity(0.3))) }
            if let time {
                let x = min(max(5, size.width * time), size.width - 5)
                clear(Path(CGRect(x: x - 4, y: 0, width: 8, height: size.height)))
                c.fill(rounded(CGRect(x: x - 1, y: 2, width: 2, height: size.height - 4), 1), with: .color(.white))
            }
        }
    }
}

package struct VoicePage: View {
    @ObservedObject var reader: Reader
    @State private var place = ScrollPosition(idType: Voice.ID.self)
    @AppStorage("voiceOrder") private var order = 0
    package init(reader: Reader) { self.reader = reader }
    private static let groups: [(String, Voice.Engine)] = [("Free, on this Mac", .kokoro), ("ElevenLabs", .eleven), ("Grok", .grok), ("Backup", .mac)]
    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CurrentVoice(reader: reader).padding(.horizontal, 24)
            Choice("Sort by", Voice.orders, at: $order).padding(.horizontal, 24)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Self.groups, id: \.0) { title, engine in
                        let group = Voice.sorted(reader.voices.filter { $0.engine == engine }, by: order)
                        if !group.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 14).padding(.bottom, 4)
                                ForEach(group) { VoiceRow(reader: reader, voice: $0).id($0.id) }
                            }
                        }
                    }
                }.scrollTargetLayout().padding(.horizontal, 14).padding(.vertical, 14)
            }
            .scrollPosition($place).transaction(value: order) { $0.animation = nil }.frame(height: 312).background(.black.opacity(0.18))
            // Shows the voice in use, once its row is there to go to.
            .task(id: [reader.voices.count, order]) { try? await Task.sleep(for: .milliseconds(80)); place.scrollTo(id: reader.voice.id, anchor: .center) }
            PlanLine(reader: reader).padding(.horizontal, 24)
            if let n = reader.notice { Label(n, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24) }
        }.padding(.bottom, 22).task { await reader.loadVoices() }.task { await reader.loadPlan() }
    }
}

/// The settings window both apps use: tabs along the top, one page under them.
package struct SettingsFrame<Page: View>: View {
    let tabs: [String], page: Page
    @Binding var at: Int
    package init(_ tabs: [String], at: Binding<Int>, @ViewBuilder page: () -> Page) { self.tabs = tabs; _at = at; self.page = page() }
    package var body: some View {
        VStack(spacing: 22) { Tabs(tabs, at: $at).padding(.top, 12); page }
            .foregroundStyle(.white).frame(width: 520).fixedSize(horizontal: false, vertical: true)
            .background { ZStack { Frost(); Look.ink.opacity(0.62) }.ignoresSafeArea() }.tint(Look.on ?? Look.accent).environment(\.colorScheme, .dark)
    }
}

/// What's behind the window, blurred. Solid when the Mac is set to reduce transparency.
private struct Frost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

@MainActor package func settingsWindow(_ title: String, _ view: some View) -> NSWindow {
    let w = NSWindow(contentViewController: NSHostingController(rootView: view))
    w.title = title; w.styleMask = [.titled, .closable, .fullSizeContentView]; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
    w.isReleasedWhenClosed = false; w.isMovableByWindowBackground = true; w.appearance = NSAppearance(named: .darkAqua); w.center()
    return w
}
