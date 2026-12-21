import SwiftUI
import AppKit

struct Mode {
    let width: Int
    let height: Int
    let retina: Bool
    let refreshRate: Double
    let index: Int32
    let standard: CGDisplayMode?
    var lowResolution = false
    var size: String { "\(width) × \(height)" }
    var label: String { lowResolution ? "\(size) (low resolution)" : size }
    var title: String { retina ? "\(size) HiDPI" : label }
    var compactTitle: String { lowResolution ? "\(size) LoDPI" : title }

    init(_ mode: CGDisplayMode) {
        width = mode.width
        height = mode.height
        retina = mode.pixelWidth > mode.width
        refreshRate = mode.refreshRate
        index = mode.ioDisplayModeID
        standard = mode
    }

    init?(descriptor: [UInt32], index: Int32) {
        // The WindowServer descriptor stores scale at byte 208 and 16.16 Hz at byte 188.
        let scale = Float(bitPattern: descriptor[52])
        guard descriptor[0] == UInt32(index), descriptor[1] == 1,
              descriptor[2] >= 800, descriptor[3] >= 540,
              scale == 1 || scale == 2 else { return nil }
        width = Int(descriptor[2])
        height = Int(descriptor[3])
        retina = scale == 2
        refreshRate = Double(descriptor[47]) / 65536
        self.index = index
        standard = nil
    }
}

// Some HDMI displays omit native timings from CGDisplayCopyAllDisplayModes.
// Resolve the private WindowServer API optionally so public modes still work without it.
enum ExtendedModes {
    typealias Count = @convention(c) (UInt32, UnsafeMutablePointer<Int32>) -> Int32
    typealias Describe = @convention(c) (UInt32, Int32, UnsafeMutableRawPointer, Int32) -> Int32
    typealias Configure = @convention(c) (CGDisplayConfigRef, UInt32, Int32) -> Int32

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
    static let count = symbol("CGSGetNumberOfDisplayModes", as: Count.self)
    static let describe = symbol("CGSGetDisplayModeDescriptionOfLength", as: Describe.self)
    static let configure = symbol("CGSConfigureDisplayMode", as: Configure.self)

    static func list(_ id: CGDirectDisplayID) -> [Mode] {
        var total: Int32 = 0
        guard let count, let describe, configure != nil, count(id, &total) == 0,
              (1...8192).contains(total) else { return [] }
        return (0..<total).compactMap { index in
            var words = [UInt32](repeating: 0, count: 64)
            let status = words.withUnsafeMutableBytes { buffer in
                describe(id, index, buffer.baseAddress!, Int32(buffer.count))
            }
            guard status == 0 else { return nil }
            return Mode(descriptor: words, index: index)
        }
    }

    static func apply(_ mode: Mode, to id: CGDirectDisplayID) -> CGError {
        guard let configure else { return .notImplemented }
        var config: CGDisplayConfigRef?
        let result = CGBeginDisplayConfiguration(&config)
        guard result == .success, let config else { return result == .success ? .failure : result }
        let code = configure(config, id, mode.index)
        guard code == 0 else {
            CGCancelDisplayConfiguration(config)
            return CGError(rawValue: code) ?? .failure
        }
        return CGCompleteDisplayConfiguration(config, .forSession)
    }
}

struct Display: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let current: Mode
    let modes: [Mode]
    let presetKey: String

    init?(_ screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let active = CGDisplayCopyDisplayMode(number.uint32Value) else { return nil }
        id = number.uint32Value
        let title = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        name = title.isEmpty ? (CGDisplayIsMain(id) != 0 ? "Main Display" : "Display \(id)") : title
        let uuid = CGDisplayCreateUUIDFromDisplayID(id).takeRetainedValue()
        presetKey = "presets." + (CFUUIDCreateString(nil, uuid) as String)

        let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        let available = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []
        let standard = available.filter { $0.isUsableForDesktopGUI() }.map(Mode.init)
        let known = Set(standard.map(\.size))
        let extra = ExtendedModes.list(id).filter { !$0.retina && !known.contains($0.size) }
        let retinaSizes = Set(standard.filter(\.retina).map(\.size))
        var best: [String: Mode] = [:]
        for var mode in standard + extra {
            mode.lowResolution = !mode.retina && retinaSizes.contains(mode.size)
            if let other = best[mode.label],
               abs(other.refreshRate - active.refreshRate) <= abs(mode.refreshRate - active.refreshRate) { continue }
            best[mode.label] = mode
        }
        var selected = Mode(active)
        selected.lowResolution = !selected.retina && retinaSizes.contains(selected.size)
        current = selected
        best[selected.label] = selected
        modes = best.values.sorted { ($0.width, $0.height, $0.label) < ($1.width, $1.height, $1.label) }
    }
}

@MainActor
final class Displays: ObservableObject {
    static let timeout = 30
    @Published var screens = NSScreen.screens.compactMap(Display.init)
    @Published var previous: Display?
    @Published var remaining = 0
    @Published var error: String?
    private var countdown: Task<Void, Never>?

    func refresh() {
        screens = NSScreen.screens.compactMap(Display.init)
    }

    func select(_ mode: Mode, on display: Display) {
        guard previous == nil, mode.label != display.current.label else { return }
        error = nil
        guard apply(mode, to: display) else { return }
        previous = display
        remaining = Self.timeout
        countdown = Task {
            while remaining > 0 {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                remaining -= 1
            }
            revert()
        }
    }

    func keep() {
        countdown?.cancel()
        previous = nil
    }

    func revert() {
        guard let display = previous else { return }
        keep()
        _ = apply(display.current, to: display)
    }

    private func apply(_ mode: Mode, to display: Display) -> Bool {
        var result = mode.standard.map { CGDisplaySetDisplayMode(display.id, $0, nil) } ?? .illegalArgument
        if result != .success {
            // Mode IDs can change after switching. Resolve the timing again, including on rollback.
            let candidates = ExtendedModes.list(display.id)
                .filter { $0.size == mode.size && $0.retina == mode.retina }
                .sorted { abs($0.refreshRate - mode.refreshRate) < abs($1.refreshRate - mode.refreshRate) }
            for candidate in candidates {
                result = ExtendedModes.apply(candidate, to: display.id)
                if result == .success { break }
            }
        }
        refresh()
        let actual = screens.first { $0.id == display.id }?.current
        guard result == .success, actual?.size == mode.size, actual?.retina == mode.retina else {
            let reason = result == .success ? "The requested mode wasn’t applied." : "macOS error \(result.rawValue)."
            error = "\(display.name) couldn’t switch to \(mode.size). \(reason)"
            return false
        }
        return true
    }
}

struct DisplayControls: View {
    let display: Display
    @ObservedObject var model: Displays
    @State private var preview: Int?
    @State private var favorites: [String]
    @AppStorage("showAllResolutions") private var showAll = false

    init(display: Display, model: Displays) {
        self.display = display
        self.model = model
        _favorites = State(initialValue: UserDefaults.standard.stringArray(forKey: display.presetKey) ?? [])
    }

    var body: some View {
        let modes = display.modes.filter {
            $0.size == display.current.size ? $0.label == display.current.label : !$0.lowResolution
        }
        let choices = display.modes.filter {
            showAll || !$0.lowResolution || $0.label == display.current.label
        }
        let current = modes.firstIndex { $0.label == display.current.label } ?? 0
        let index = min(preview ?? current, modes.count - 1)
        let saved = favorites.contains(display.current.label)
        let presets = display.modes.filter { favorites.contains($0.label) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(display.name, systemImage: "display").font(.headline)
                Spacer()
                Button { model.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh displays")
                .help("Refresh displays")
            }
            Divider()
            HStack {
                Text("Resolution").foregroundStyle(.secondary)
                Spacer()
                Text(modes[index].compactTitle).monospacedDigit().bold()
                Button {
                    if saved { favorites.removeAll { $0 == display.current.label } }
                    else { favorites.append(display.current.label) }
                    UserDefaults.standard.set(favorites, forKey: display.presetKey)
                } label: {
                    Image(systemName: saved ? "star.fill" : "star")
                        .foregroundStyle(saved ? Color.yellow : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(saved ? "Remove preset" : "Save current resolution as a preset")
            }
            if modes.count > 1 {
                Slider(value: Binding(get: { Double(index) }, set: { preview = Int($0.rounded()) }),
                       in: 0...Double(modes.count - 1), step: 1) { editing in
                    if !editing, let choice = preview {
                        preview = nil
                        if modes.indices.contains(choice) { model.select(modes[choice], on: display) }
                    }
                }
                .accessibilityLabel("Resolution")
                .accessibilityValue(modes[index].title)
                HStack {
                    Text("Larger Text")
                    Spacer()
                    Text("More Space")
                }.font(.caption).foregroundStyle(.secondary)
            }
            if display.modes.count > 1 {
                Menu(showAll ? "All Resolutions" : "Resolutions") {
                    ForEach(choices.reversed(), id: \.label) { mode in
                        Button {
                            model.select(mode, on: display)
                        } label: {
                            if mode.label == display.current.label {
                                Label(mode.title, systemImage: "checkmark")
                            } else { Text(mode.title) }
                        }
                    }
                }
            } else {
                Text("macOS offers only this resolution right now. Refresh after reconnecting the display.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text("Presets").font(.subheadline.bold())
            if presets.isEmpty {
                Text("Star the current resolution to save it here.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                    ForEach(presets, id: \.label) { mode in
                        Button { model.select(mode, on: display) } label: {
                            Text(mode.compactTitle).font(.caption).monospacedDigit()
                                .frame(maxWidth: .infinity)
                        }.disabled(mode.label == display.current.label)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }
}

@main
struct ResolutionBar: App {
    @StateObject private var model = Displays()
    @AppStorage("showAllResolutions") private var showAll = false
    private var showingMessage: Bool { model.previous != nil || model.error != nil }

    var body: some Scene {
        MenuBarExtra {
            VStack(spacing: 12) {
                if model.screens.isEmpty {
                    Text("No displays available.")
                } else if model.screens.count == 1 {
                    controls.fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView { controls }
                        .frame(height: 460)
                }
                Divider()
                Toggle("Show all resolutions", isOn: $showAll)
                    .toggleStyle(.switch).controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("Include low-resolution variants in the resolution menu")
                HStack {
                    Button("Display Settings…") {
                        let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!
                        if !NSWorkspace.shared.open(url) {
                            model.error = "Could not open Display Settings."
                        }
                    }
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                }.buttonStyle(.borderless)
            }
            .padding(12).frame(width: 320)
            .frame(height: model.screens.count > 1 ? 540 : nil)
            .fixedSize(horizontal: false, vertical: true)
            .disabled(showingMessage)
            .accessibilityHidden(showingMessage)
            .opacity(showingMessage ? 0 : 1)
            // Keep the menu's measured size while macOS repositions it after a mode change.
            .overlay {
                if let display = model.previous {
                    VStack(spacing: 12) {
                        Label(display.name, systemImage: "display").lineLimit(1)
                        if let active = model.screens.first(where: { $0.id == display.id }) {
                            Text(active.current.compactTitle).font(.title2.bold()).monospacedDigit()
                        }
                        Text("Keep this resolution?").font(.headline)
                        ProgressView(value: Double(model.remaining), total: Double(Displays.timeout))
                        HStack {
                            Button("Revert (\(model.remaining)s)") { model.revert() }
                                .monospacedDigit()
                            Button("Keep") { model.keep() }.buttonStyle(.borderedProminent)
                        }
                    }.padding(20)
                } else if let error = model.error {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title).foregroundStyle(.orange)
                        Text("Resolution unavailable").font(.headline)
                        Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Dismiss") { model.error = nil }.buttonStyle(.borderedProminent)
                    }.padding(20)
                }
            }
            .foregroundStyle(Color(nsColor: .labelColor))
            .background(Color(nsColor: .windowBackgroundColor))
            .onAppear { model.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                model.refresh()
            }
        } label: {
            Image(systemName: "display")
        }.menuBarExtraStyle(.window)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            ForEach(model.screens) { display in
                DisplayControls(display: display, model: model).id(display.presetKey)
            }
        }
    }
}
