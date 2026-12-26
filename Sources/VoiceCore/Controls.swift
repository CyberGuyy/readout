// The controls both apps are built from. Each app sets its own colours, so they can't be mistaken for each other.
import ServiceManagement
import SwiftUI

package enum Look {
    package static var accent = Color.white, ink = Color.black
}

package struct IconButton: View {
    let symbol: String, label: String, size: CGFloat, action: () -> Void
    @State private var over = false
    package init(symbol: String, label: String, size: CGFloat = 13, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.size = size; self.action = action }
    package var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
                .background(Circle().fill(.white.opacity(over ? 0.12 : 0)))
        }
        .buttonStyle(Press()).foregroundStyle(.white.opacity(over ? 1 : 0.8))
        .onHover { over = $0 }.help(label).accessibilityLabel(label)
    }
}

/// Gives a little under the pointer.
package struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    package init() {}
    package func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed && !still ? 0.92 : 1).animation(.spring(duration: 0.22, bounce: 0.4), value: c.isPressed)
    }
}

/// Drawn by hand: the system's own button goes nearly invisible when its window isn't in front.
package struct PlainButton: View {
    let label: String, on: Bool, action: () -> Void
    @State private var over = false
    package init(_ label: String, on: Bool = false, action: @escaping () -> Void) { self.label = label; self.on = on; self.action = action }
    package var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(on ? Look.ink : .white)
                .background(Capsule().fill(on ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(over ? 0.18 : 0.11)))).contentShape(Capsule())
        }.buttonStyle(Press()).onHover { over = $0 }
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

/// Tabs drawn as one strip; the chosen one is filled in.
package struct Tabs: View {
    let names: [String]
    @Binding var at: Int
    @Namespace private var space
    package init(_ names: [String], at: Binding<Int>) { self.names = names; _at = at }
    package var body: some View {
        HStack(spacing: 2) {
            ForEach(names.indices, id: \.self) { i in
                Button { withAnimation(.spring(duration: 0.3, bounce: 0.25)) { at = i } } label: {
                    Text(names[i]).font(.system(size: 13, weight: .semibold)).foregroundStyle(at == i ? Look.ink : .white)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background { if at == i { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Look.accent).matchedGeometryEffect(id: "tab", in: space) } }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(at == i ? .isSelected : [])
            }
        }.padding(3).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08)))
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
                if let more { Text(more).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control
        }.frame(minHeight: 30)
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

private struct VoiceCell: View {
    @ObservedObject var reader: Reader
    let voice: Voice
    @State private var over = false
    var body: some View {
        let chosen = reader.voice.id == voice.id, playing = reader.trying?.id == voice.id
        HStack(spacing: 4) {
            Button { reader.sample(voice) } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 11, weight: .bold)).contentTransition(.symbolEffect(.replace))
                    .frame(width: 30, height: 38).contentShape(Rectangle())
            }.buttonStyle(Press()).help(playing ? "Stop" : "Hear \(voice.name)").accessibilityLabel(playing ? "Stop" : "Hear \(voice.name)")
            Button { reader.choose(voice) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(voice.name).font(.system(size: 14, weight: .semibold))
                    if !voice.note.isEmpty { Text(voice.note).font(.system(size: 12)).opacity(0.8) }
                }.lineLimit(1).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(voice.note).accessibilityLabel("Use \(voice.name). \(voice.note)").accessibilityAddTraits(chosen ? .isSelected : [])
        }
        .padding(.vertical, 3).padding(.leading, 4).padding(.trailing, 8)
        .foregroundStyle(chosen ? Look.ink : .white)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(chosen ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.white.opacity(over ? 0.12 : 0.06))))
        .animation(.spring(duration: 0.25, bounce: 0.2), value: chosen)
        .onHover { over = $0 }
    }
}

package struct VoicePage: View {
    @ObservedObject var reader: Reader
    package init(reader: Reader) { self.reader = reader }
    private static let groups: [(String, Voice.Engine)] = [("Free, on this Mac", .kokoro), ("ElevenLabs", .eleven), ("Grok", .grok), ("Backup", .mac)]
    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Self.groups, id: \.0) { title, engine in
                            let group = reader.voices.filter { $0.engine == engine }
                            if !group.isEmpty {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 2)
                                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                                        ForEach(group) { VoiceCell(reader: reader, voice: $0).id($0.id) }
                                    }
                                }
                            }
                        }
                    }.padding(.horizontal, 20)
                }
                .frame(height: 372)
                .onChange(of: reader.voices.count, initial: true) { DispatchQueue.main.async { scroll.scrollTo(reader.voice.id, anchor: .center) } }
            }
            if let n = reader.notice { Label(n, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).padding(.horizontal, 20) }
            VStack(alignment: .leading, spacing: 10) {
                Line("Speed") { SpeedStepper(reader: reader) }
                Text("Free voices never leave this Mac. ElevenLabs and Grok are sent the words being spoken. " + (reader.usage ?? ""))
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 20)
        }.padding(.bottom, 20).task { await reader.loadVoices() }
    }
}

/// The settings window both apps use: tabs along the top, one page under them.
package struct SettingsFrame<Page: View>: View {
    let tabs: [String], page: Page
    @Binding var at: Int
    package init(_ tabs: [String], at: Binding<Int>, @ViewBuilder page: () -> Page) { self.tabs = tabs; _at = at; self.page = page() }
    package var body: some View {
        VStack(spacing: 18) { Tabs(tabs, at: $at).padding(.top, 14); page }
            .foregroundStyle(.white).frame(width: 540).fixedSize(horizontal: false, vertical: true)
            .background(Look.ink.ignoresSafeArea()).tint(Look.accent).environment(\.colorScheme, .dark)
    }
}

@MainActor package func settingsWindow(_ title: String, _ view: some View) -> NSWindow {
    let w = NSWindow(contentViewController: NSHostingController(rootView: view))
    w.title = title; w.styleMask = [.titled, .closable, .fullSizeContentView]; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
    w.isReleasedWhenClosed = false; w.isMovableByWindowBackground = true; w.appearance = NSAppearance(named: .darkAqua); w.center()
    return w
}
