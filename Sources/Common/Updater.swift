import AppKit

/// Checks GitHub for a newer release once a day (and on demand). When one exists, `available` is set and the menu
/// shows "Update to vX…", which opens the release page with the new DMG.
public final class Updater {
    public static var shared: Updater!
    public private(set) var available: (version: String, url: URL)?
    public var onChange: () -> Void = {}
    private let repo: String
    private var timer: Timer?

    public static func start(repo: String) {
        shared = Updater(repo: repo)
    }

    private init(repo: String) {
        self.repo = repo
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check(quiet: true) }
        timer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { [weak self] _ in self?.check(quiet: true) }
    }

    public static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// "0.10" > "0.9": compares dot-separated numbers.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 }
        let y = b.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    public func check(quiet: Bool) {
        guard let api = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return }
        var req = URLRequest(url: api)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self else { return }
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard let tag = json?["tag_name"] as? String,
                      let page = (json?["html_url"] as? String).flatMap(URL.init(string:)) else {
                    if !quiet { Toast.show(tr("Could not check for updates")) }
                    return
                }
                if Updater.isNewer(tag, than: Updater.currentVersion) {
                    self.available = (tag, page)
                    self.onChange()
                    if !quiet { self.offer() }
                } else {
                    self.available = nil
                    self.onChange()
                    if !quiet { Toast.show(tr("You have the latest version") + " (\(Updater.currentVersion))") }
                }
            }
        }.resume()
    }

    public func offer() {
        guard let a = available else { return }
        let alert = NSAlert()
        alert.messageText = tr("A new version is available") + ": \(a.version)"
        alert.informativeText = tr("Download the new DMG from the release page, then replace the app in Applications.")
        alert.addButton(withTitle: tr("Open Release Page"))
        alert.addButton(withTitle: tr("Later"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(a.url) }
    }

    /// Adds "Check for Updates…" (or "Update to vX…") to a menu; call `refresh` from menuNeedsUpdate.
    public func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: tr("Check for Updates…"), action: #selector(UpdaterTarget.clicked), keyEquivalent: "")
        item.target = UpdaterTarget.shared
        return item
    }

    public func refresh(_ item: NSMenuItem) {
        if let a = available { item.title = tr("Update to") + " \(a.version)…" } else { item.title = tr("Check for Updates…") }
    }
}

final class UpdaterTarget: NSObject {
    static let shared = UpdaterTarget()
    @objc func clicked() {
        if Updater.shared.available != nil { Updater.shared.offer() } else { Updater.shared.check(quiet: false) }
    }
}

/// Translates an AppKit string through the app's Localizable.strings (SwiftUI `Text("…")` does this by itself).
public func tr(_ s: String) -> String {
    Bundle.main.localizedString(forKey: s, value: s, table: nil)
}

/// Translates every title in a menu tree. Called once after a menu is built and again before it opens.
public func localize(_ menu: NSMenu) {
    for item in menu.items {
        if !item.title.isEmpty { item.title = tr(item.title) }
        if let sub = item.submenu { localize(sub) }
    }
}
