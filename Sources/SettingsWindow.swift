// The Settings window (PLAN.md §5.6, job J11): one small SwiftUI window in a normal
// titled, closable NSWindow, about 460 pt wide, reused while LitDoc runs (close hides it;
// opening it again — Settings… ⌘, — brings the SAME window back, and activates LitDoc;
// still no Dock icon). Opening normally activates the app; --debug-no-activate (tests)
// orders the window front WITHOUT activating LitDoc or touching the user's front app.
//
// Content: the monitored-folders list (folder icon + path abbreviated with ~; a missing
// folder shows a small orange "missing" note, one conflicting with an output folder a
// warning) with + (an NSOpenPanel, folders only, can create, prompt "Add") and − (remove
// the selected row); the PNG output and PDF output rows with "Choose…"; a one-line inline
// message area for refusals. Every change is saved at once — no OK/Apply buttons — and
// logged by the store (settings: … / settings refused: …). In command-line mode
// (--watch/--optimized-dir, tests and old LaunchAgents) everything is read-only with a
// "Set by the command line" note.
//
// SettingsUI is also the debug channel's adapter (tests/J11.sh): `settings add-folder
// <path>` etc. call EXACTLY what the window's buttons call after their open panel returns
// a URL, `settings dump` prints one line, `settings open`/`settings close` drive the
// window, `settings pause on|off` (J16) is exactly what the Pause switch calls, and
// `snapshot <folder>` renders it to <folder>/settings.png when it is open.
// J16 (§5.6): the window opens on its own when the running LitDoc is "opened again" —
// applicationShouldHandleReopen (Spotlight/Finder/Dock) or a by-hand second launch — and
// carries a "Pause automatic optimisation" switch at its top, bound to the same
// PauseState as the menu item (AppDelegate wires menuBar ↔ SettingsUI).

import AppKit
import SwiftUI

// MARK: - the model the SwiftUI content reads

final class SettingsModel: ObservableObject {
    struct Row: Identifiable {
        let id = UUID()
        let path: String        // the STORE spelling
        let display: String     // abbreviated with ~
        let state: String       // watching | missing | conflict
    }

    @Published var rows: [Row] = []
    @Published var pngOutput = ""
    @Published var pdfOutput = ""
    @Published var copyToClipboard = true   // J06 r2 (§5.6): the checkbox's state
    @Published var paused = false           // J16 (§5.6): the Pause switch's state (the
                                             // menu item's PauseState — one source of truth)
    @Published var message: String?
    @Published var readOnly = false
    @Published var selection: UUID?
}

// MARK: - the window + the adapters

final class SettingsUI {
    static let windowWidth: CGFloat = 460

    private let config: Config
    private let settings: Settings
    private let manager: WatchManager
    private let menuBar: MenuBar              // J16: the Pause switch drives the very same
                                               // PauseState as the menu item (and its icon)
    private let model = SettingsModel()
    private var window: NSWindow?

    init(config: Config, settings: Settings, manager: WatchManager, menuBar: MenuBar) {
        self.config = config
        self.settings = settings
        self.manager = manager
        self.menuBar = menuBar
        manager.onStatesChanged = { [weak self] in self?.refreshModel() }
        refreshModel()
    }

    var windowVisible: Bool { window?.isVisible ?? false }

    // MARK: opening / closing

    func open() {
        if window == nil { buildWindow() }
        guard let window else { return }
        if config.debugNoActivate {
            // Tests: the window is ordered front WITHOUT activating LitDoc — the user's
            // front app and focus must not change while the suite runs (J11 S10). It also
            // opens at the bottom-LEFT corner instead of centre screen: the user works on
            // this Mac while the tests run, and a window popping up mid-display is an
            // invitation to click it (which WOULD activate LitDoc, by the user).
            if let visible = NSScreen.main?.visibleFrame {
                window.setFrame(
                    NSRect(x: visible.minX + 24,
                           y: visible.minY + 24,
                           width: window.frame.width,
                           height: window.frame.height),
                    display: false
                )
            }
            window.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)   // §5.6: LitDoc comes to the front
            window.makeKeyAndOrderFront(nil)
        }
        Log.write("settings window opened")
    }

    func close() {
        guard let window else { return }
        window.orderOut(nil)
        Log.write("settings window closed")
    }

    private func buildWindow() {
        let hosting = NSHostingView(rootView: SettingsContent(model: model, actions: self))
        let height = max(hosting.fittingSize.height.rounded(), 240)
        hosting.frame = NSRect(x: 0, y: 0, width: SettingsUI.windowWidth, height: height)
        let window = NSWindow(
            contentRect: hosting.bounds,
            styleMask: [.titled, .closable],   // a normal titled, closable window (§5.6)
            backing: .buffered, defer: false
        )
        window.title = "LitDoc Settings"
        window.contentView = hosting
        window.isReleasedWhenClosed = false    // reused: close hides, never destroys
        window.center()
        self.window = window
    }

    // MARK: the adapters — the window's buttons (after their open panel returns a URL)
    // and the `settings …` debug commands call exactly these.

    func addFolder(path: String) {
        apply(settings.addMonitoredFolder(path))
    }

    func removeFolder(path: String) {
        apply(settings.removeMonitoredFolder(path))
    }

    func setPngOutput(path: String) {
        apply(settings.setPngOutput(path))
    }

    func setPdfOutput(path: String) {
        apply(settings.setPdfOutput(path))
    }

    // J06 r2 (§5.6): the checkbox and `settings clipboard on|off` both land here.
    func setCopyToClipboard(_ on: Bool) {
        apply(settings.setCopyToClipboard(on))
    }

    // J16 (§5.6): the "Pause automatic optimisation" switch at the top of the window —
    // exactly what the menu item calls (icon, pause.json and the watcher gating all
    // follow; MenuBar fires onPauseChanged back so the toggle re-renders). Works in
    // command-line mode too: pausing is not a folders setting.
    func setPaused(_ on: Bool) {
        menuBar.setPaused(on)
    }

    private func apply(_ result: Settings.ChangeResult) {
        switch result {
        case .applied:
            model.message = nil
        case .refused(let reason):
            model.message = SettingsUI.messageLine(for: reason)
        }
        refreshModel()
    }

    // The inline message (§5.6): one short line, e.g. "That folder is monitored — pick
    // another output folder."
    private static func messageLine(for reason: String) -> String {
        reason.prefix(1).uppercased() + reason.dropFirst() + "."
    }

    private func refreshModel() {
        let rows = settings.monitored.map { path in
            SettingsModel.Row(path: path, display: SettingsUI.abbreviate(path),
                              state: manager.state(of: path))
        }
        model.rows = rows
        if model.selection.map({ id in rows.contains(where: { $0.id == id }) }) != true {
            model.selection = nil   // the selected folder went away
        }
        model.pngOutput = SettingsUI.abbreviate(settings.pngOutput)
        model.pdfOutput = SettingsUI.abbreviate(settings.pdfOutput)
        model.copyToClipboard = settings.copyToClipboard
        model.paused = menuBar.pause.isPaused
        model.readOnly = settings.mode == .commandLine
    }

    // J16: MenuBar.onPauseChanged lands here — the switch follows every real transition,
    // whichever side caused it (the toggle itself re-renders through this too).
    func pauseStateDidChange() {
        model.paused = menuBar.pause.isPaused
    }

    static func abbreviate(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: the open panels (the real user path; tests use the debug commands)

    func chooseFolder() {
        guard let url = SettingsUI.folderPanel(prompt: "Add") else { return }
        addFolder(path: url.path)
    }

    func choosePngOutput() {
        guard let url = SettingsUI.folderPanel(prompt: "Choose") else { return }
        setPngOutput(path: url.path)
    }

    func choosePdfOutput() {
        guard let url = SettingsUI.folderPanel(prompt: "Choose") else { return }
        setPdfOutput(path: url.path)
    }

    func removeSelectedFolder() {
        guard let id = model.selection, let row = model.rows.first(where: { $0.id == id }) else {
            return
        }
        removeFolder(path: row.path)
    }

    private static func folderPanel(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true      // folders only
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = "Pick a folder"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    // MARK: debug channel (tests/J11.sh)

    func handle(_ command: String) {
        let rest = command.dropFirst("settings".count).drop(while: { $0 == " " })
        let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        let verb = parts.first.map(String.init) ?? ""
        let argument = parts.count > 1 ? String(parts[1]) : ""   // may contain spaces
        switch verb {
        case "", "dump":
            dump()
        case "open":
            open()
        case "close":
            close()
        case "add-folder":
            guard !argument.isEmpty else { Log.write("debug: settings add-folder needs a path"); return }
            addFolder(path: argument)
        case "remove-folder":
            guard !argument.isEmpty else { Log.write("debug: settings remove-folder needs a path"); return }
            removeFolder(path: argument)
        case "png-out":
            guard !argument.isEmpty else { Log.write("debug: settings png-out needs a path"); return }
            setPngOutput(path: argument)
        case "pdf-out":
            guard !argument.isEmpty else { Log.write("debug: settings pdf-out needs a path"); return }
            setPdfOutput(path: argument)
        case "clipboard":   // J06 r2: exactly what the checkbox calls (K2/K6)
            guard argument == "on" || argument == "off" else {
                Log.write("debug: settings clipboard needs on or off, got: \(argument)")
                return
            }
            setCopyToClipboard(argument == "on")
        case "pause":        // J16: exactly what the window's switch calls (R5)
            guard argument == "on" || argument == "off" else {
                Log.write("debug: settings pause needs on or off, got: \(argument)")
                return
            }
            setPaused(argument == "on")
        default:
            Log.write("debug: unknown command: \(command)")
        }
    }

    // One line (tests/J11.sh parses this): mode, the store's file, the monitored folders
    // with their state, the two outputs, the last refusal, the pause state, whether the
    // window is up — and (J12, audit A12) the per-watcher failure counts.
    private func dump() {
        let folders = settings.monitored.map { path in
            "\(path):\(manager.state(of: path).isEmpty ? "?" : manager.state(of: path))"
        }
        Log.write("settings mode=\(settings.mode.rawValue)"
                  + " file=\(settings.file ?? "none")"
                  + " watch=[\(folders.joined(separator: " "))]"
                  + " png=\(settings.pngOutput)"
                  + " pdf=\(settings.pdfOutput)"
                  + " clipboard=\(settings.copyToClipboard ? "on" : "off")"
                  + " paused=\(menuBar.pause.isPaused ? 1 : 0)"
                  + " lastError=\(settings.lastError ?? "none")"
                  + " window=\(windowVisible ? 1 : 0)"
                  // J17: the window's title — a visible-string check ("LitDoc Settings")
                  + " title=\(window.map { "\"\($0.title)\"" } ?? "none")"
                  + " \(manager.failuresLine())")
    }

    // `snapshot <folder>`: render the window (if open) to <folder>/settings.png with
    // cacheDisplay — like the cards and the drop zone, no screen recording permission.
    func debugSnapshot(to folder: String) {
        guard let window, window.isVisible, let content = window.contentView,
              !content.bounds.isEmpty else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = "\(folder)/settings.png"
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            Log.write("snapshot \(path) failed: cannot render")
            return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            Log.write("snapshot \(path) failed: cannot render")
            return
        }
        do { try data.write(to: URL(fileURLWithPath: path)) }
        catch { Log.write("snapshot \(path) failed: cannot write: \(error)"); return }
        Log.write("snapshot \(path)")
    }
}

// MARK: - the SwiftUI content

private struct SettingsContent: View {
    @ObservedObject var model: SettingsModel
    let actions: SettingsUI

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // J16 (§5.6): Pause at the top — the same pause as the menu item (the icon
            // follows both ways; §5.6 "Reaching LitDoc without the menu-bar icon"). NOT
            // disabled in command-line mode: pausing works everywhere.
            Toggle("Pause automatic optimisation", isOn: pauseBinding)

            if model.readOnly {
                label("Folders are set by the command line.", prominent: false)
            }

            Text("Monitored folders").font(.headline)
            VStack(alignment: .leading, spacing: 3) {
                if model.rows.isEmpty {
                    label("None — only the drop zone works.", prominent: false)
                }
                ForEach(model.rows) { row in
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                            .symbolRenderingMode(.hierarchical)
                        Text(row.display)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if row.state == "missing" {
                            Text("missing")          // a missing folder: orange, small
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if row.state == "conflict" {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                            Text("conflicts with an output folder")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(model.selection == row.id ? Color.accentColor.opacity(0.18)
                                                            : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { model.selection = row.id }
                }
            }
            .padding(.horizontal, -5)
            HStack(spacing: 6) {
                Button { actions.chooseFolder() } label: {
                    Image(systemName: "plus")
                }
                .disabled(model.readOnly)
                Button { actions.removeSelectedFolder() } label: {
                    Image(systemName: "minus")
                }
                .disabled(model.readOnly || model.selection == nil)
                Spacer()
            }

            Text("PNG output").font(.headline)
            outputRow(model.pngOutput) { actions.choosePngOutput() }

            Text("PDF output").font(.headline)
            outputRow(model.pdfOutput) { actions.choosePdfOutput() }

            // J06 r2 (§5.6): off → results (PNG and PDF alike) never touch the clipboard;
            // "Restore original" is an explicit action and still writes.
            Toggle("Copy results to the clipboard", isOn: clipboardBinding)
                .disabled(model.readOnly)

            if let message = model.message {
                Text(message)                       // the one-line refusal message
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: SettingsUI.windowWidth, alignment: .leading)
    }

    private var clipboardBinding: Binding<Bool> {
        Binding(get: { model.copyToClipboard }, set: { actions.setCopyToClipboard($0) })
    }

    private var pauseBinding: Binding<Bool> {
        Binding(get: { model.paused }, set: { actions.setPaused($0) })
    }

    private func outputRow(_ path: String, choose: @escaping () -> Void) -> some View {
        HStack {
            Text(path)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Choose…", action: choose)
                .disabled(model.readOnly)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func label(_ text: String, prominent: Bool) -> some View {
        Text(text)
            .font(prominent ? .body : .caption)
            .foregroundStyle(prominent ? Color.primary : Color.secondary)
    }
}
