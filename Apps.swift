import AppKit

struct ShelfItem: Identifiable {
    let id: String
    let name: String
    let url: URL
    let icon: NSImage
}

@MainActor
final class AppCatalog {
    static let finderID = "com.apple.finder"
    static func canQuit(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier, app.bundleURL != nil,
              app.activationPolicy == .regular, !app.isTerminated,
              app.processIdentifier > 1, app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return false }
        return id != finderID && id != "org.quietshelf.launcher" && id != "com.apple.dock"
    }

    private static let key = "QuietShelf.favorites.v1"
    private let defaults: UserDefaults
    private let workspace = NSWorkspace.shared
    private let readDock: () -> [String: Any]?
    private var icons: [URL: NSImage] = [:]

    private(set) var pins: [ShelfItem] = []
    private(set) var others: [ShelfItem] = []

    init(defaults: UserDefaults = .standard, readDock: @escaping () -> [String: Any]? = {
        UserDefaults.standard.persistentDomain(forName: "com.apple.dock")
    }) {
        self.defaults = defaults
        self.readDock = readDock
        loadPins()
        refresh()
    }

    // Never write to com.apple.dock. Keep a snapshot until the user imports again.
    private func dockFavorites() -> [[String: String]]? {
        let dock = readDock()
        guard let tiles = dock?["persistent-apps"] as? [[String: Any]] else { return nil }
        return tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any] else { return nil }
            let file = data["file-data"] as? [String: Any]
            return ["id": data["bundle-identifier"] as? String ?? "",
                    "url": file?["_CFURLString"] as? String ?? ""]
        }
    }

    private func loadPins() {
        let saved = defaults.array(forKey: Self.key) as? [[String: String]]
        let imported = saved == nil ? dockFavorites() : nil
        let finder = ["id": Self.finderID, "url": "file:///System/Library/CoreServices/Finder.app/"]
        var seen = Set<String>()
        pins = ([finder] + (saved ?? imported ?? [])).compactMap { record in
            let id = record["id"] ?? ""
            let url = URL(string: record["url"] ?? "")
            if let path = url, path.isFileURL, path.pathExtension == "app",
               let actualID = Bundle(url: path)?.bundleIdentifier, id.isEmpty || id == actualID {
                guard seen.insert(actualID).inserted else { return nil }
                return item(id: actualID, url: path)
            }
            guard !id.isEmpty, let installed = workspace.urlForApplication(withBundleIdentifier: id),
                  seen.insert(id).inserted else { return nil }
            return item(id: id, url: installed)
        }
        if let imported { defaults.set(imported, forKey: Self.key) }
    }

    private func item(id: String, url: URL, name: String? = nil) -> ShelfItem {
        let url = url.standardizedFileURL
        let icon = icons[url] ?? workspace.icon(forFile: url.path)
        icons[url] = icon
        let title = name ?? FileManager.default.displayName(atPath: url.path)
        return ShelfItem(id: id, name: title.hasSuffix(".app") ? String(title.dropLast(4)) : title,
                         url: url, icon: icon)
    }

    func refresh() {
        var seen = Set(pins.map(\.id))
        if let ownID = Bundle.main.bundleIdentifier { seen.insert(ownID) }
        others = workspace.runningApplications.compactMap { app -> ShelfItem? in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let id = app.bundleIdentifier, let url = app.bundleURL,
                  seen.insert(id).inserted else { return nil }
            return item(id: id, url: url, name: app.localizedName)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let visible = Set((pins + others).map(\.url))
        icons = icons.filter { visible.contains($0.key) }
    }

    private func save() {
        defaults.set(pins.filter { $0.id != Self.finderID }.map {
            ["id": $0.id, "url": $0.url.absoluteString]
        }, forKey: Self.key)
        refresh()
    }

    func pin(_ item: ShelfItem) {
        guard !pins.contains(where: { $0.id == item.id }) else { return }
        pins.append(item)
        save()
    }

    // Drop boundaries are indexed against the row before the item moves.
    func place(_ item: ShelfItem, at slot: Int) {
        guard item.id != Self.finderID, slot >= 1, slot <= pins.count else { return }
        if let old = pins.firstIndex(where: { $0.id == item.id }) {
            let index = slot > old ? slot - 1 : slot
            guard index != old else { return }
            let existing = pins.remove(at: old)
            pins.insert(existing, at: index)
        } else {
            pins.insert(item, at: slot)
        }
        save()
    }

    func unpin(_ item: ShelfItem) {
        guard item.id != Self.finderID, let index = pins.firstIndex(where: { $0.id == item.id }) else { return }
        pins.remove(at: index)
        save()
    }

    func move(_ item: ShelfItem, by delta: Int) {
        guard item.id != Self.finderID, let index = pins.firstIndex(where: { $0.id == item.id }),
              delta != 0, delta >= 1 - index, delta < pins.count - index else { return }
        pins.insert(pins.remove(at: index), at: index + delta)
        save()
    }

    func reset() {
        guard let favorites = dockFavorites() else { return }
        defaults.set(favorites, forKey: Self.key)
        loadPins()
        refresh()
    }

    func open(_ item: ShelfItem, failure: @escaping (String) -> Void) {
        // Launch Services also reopens already running applications with closed windows.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        let url = FileManager.default.fileExists(atPath: item.url.path)
            ? item.url : workspace.urlForApplication(withBundleIdentifier: item.id)
        guard let url else {
            failure("Couldn’t find \(item.name) on this Mac.")
            return
        }
        workspace.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                DispatchQueue.main.async { failure(error.localizedDescription) }
            }
        }
    }
}

// Keep smoke tests and UI previews out of the real app's preferences.
final class EphemeralDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func array(forKey key: String) -> [Any]? { values[key] as? [Any] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}
