import AppKit
import Carbon.HIToolbox

@MainActor final class Extras: NSObject {
    var onNote: (() -> Void)?
    private weak var editor: NSTextView?
    private weak var toggleItem: NSMenuItem?
    private let preference = "globalQuickNoteEnabled"
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var checking = false
    private let repository = URL(string: "https://github.com/BillsWorkbench/MyTextEditor")!
    private let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleGetInfoString") as? String)
        ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        ?? "Unknown"

    override init() {
        super.init()
        if UserDefaults.standard.bool(forKey: preference), !registerShortcut() {
            UserDefaults.standard.set(false, forKey: preference)
            Task { @MainActor [weak self] in self?.shortcutError() }
        }
    }

    isolated deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }

    func addMenu(_ app: NSMenu, edit: NSMenu, editor: NSTextView) {
        self.editor = editor
        @discardableResult
        func item(_ menu: NSMenu, _ title: String, _ action: Selector, at index: Int) -> NSMenuItem {
            if let existing = menu.items.first(where: { $0.target === self && $0.action == action }) {
                return existing
            }
            let entry = menu.insertItem(withTitle: title, action: action, keyEquivalent: "", at: index)
            entry.target = self
            return entry
        }
        item(app, "About MyTextEditor", #selector(about), at: 0)
        item(app, "Check for Updates…", #selector(checkUpdates), at: 1)
        toggleItem = item(app, "Global Quick Note Shortcut (⌃⌥N)", #selector(toggleShortcut), at: 2)
        toggleItem?.state = hotKey == nil ? .off : .on
        item(edit, "Insert Date and Time", #selector(insertDate), at: edit.numberOfItems)
    }

    @objc private func insertDate() {
        guard let editor, editor.isEditable else { return }
        editor.insertText(Date().formatted(date: .abbreviated, time: .shortened),
                          replacementRange: editor.selectedRange())
    }

    private func registerShortcut() -> Bool {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let result = InstallEventHandler(target, { _, event, context in
            var key = EventHotKeyID()
            guard let context,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x4D54454E, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Extras>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.onNote?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        let id = EventHotKeyID(signature: 0x4D54454E, id: 1) // MTEN
        guard RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey),
                                  id, target, 0, &hotKey) == noErr else {
            RemoveEventHandler(handler)
            handler = nil
            return false
        }
        return true
    }

    @objc private func toggleShortcut() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            RemoveEventHandler(handler)
            self.hotKey = nil
            handler = nil
        } else if !registerShortcut() {
            shortcutError()
            return
        }
        UserDefaults.standard.set(hotKey != nil, forKey: preference)
        toggleItem?.state = hotKey == nil ? .off : .on
    }

    private func shortcutError() {
        show("Control-Option-N is unavailable", "Another app may be using this shortcut. Quick Note’s global shortcut is off.")
    }

    private func show(_ title: String, _ detail: String, link: URL? = nil, button: String = "View Release") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        if link != nil { alert.addButton(withTitle: button) }
        if alert.runModal() == .alertSecondButtonReturn, let link { NSWorkspace.shared.open(link) }
    }

    @objc private func about() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        let credits = NSAttributedString(string: "MyTextEditor on GitHub", attributes: [.link: repository])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "MyTextEditor",
            .applicationVersion: version,
            .version: build,
            .credits: credits
        ])
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
    }

    @objc private func checkUpdates() {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            let endpoint = URL(string: "https://api.github.com/repos/BillsWorkbench/MyTextEditor/releases?per_page=100")!
            let releases = repository.appendingPathComponent("releases")
            do {
                let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                let published = try JSONDecoder().decode([Release].self, from: data).filter { !$0.draft }
                let candidates = published.compactMap { release in
                    ReleaseVersion(release.tag_name).map { ($0, release) }
                }
                guard let current = ReleaseVersion(version),
                      let (latest, release) = candidates.max(by: { $0.0 < $1.0 }) else {
                    show("No comparable release found", "Installed version \(version).", link: releases, button: "View Releases")
                    return
                }
                if current < latest {
                    let title = release.prerelease ? "New prerelease available" : "Update available"
                    show(title, "GitHub lists \(release.tag_name). You have \(version).",
                         link: releases.appendingPathComponent("tag").appendingPathComponent(release.tag_name))
                } else {
                    show("MyTextEditor is up to date", "No newer release or prerelease was found for \(version).")
                }
            } catch {
                show("Couldn’t check for updates", error.localizedDescription, link: releases, button: "View Releases")
            }
        }
    }
}

// Bundle versions use “1.0.0 RC2” while GitHub tags use “v1.0.0-rc.2”.
private struct ReleaseVersion: Comparable {
    let parts: [Int]

    init?(_ value: String) {
        let pattern = /^v?([0-9]+)\.([0-9]+)\.([0-9]+)(?:[- ]?(alpha|beta|rc)\.?([0-9]+))?$/
        guard let match = value.lowercased().wholeMatch(of: pattern),
              let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3),
              let sequence = Int(match.5 ?? "0") else { return nil }
        let stage = ["alpha", "beta", "rc"].firstIndex(of: String(match.4 ?? "")) ?? 3
        parts = [major, minor, patch, stage, sequence]
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}
