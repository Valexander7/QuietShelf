import AppKit

// No preferences are written and no app is opened during tests.
@main
enum AppsTest {
    @MainActor
    static func main() {
        let store = EphemeralDefaults()
        let catalog = AppCatalog(defaults: store)
        let initial = catalog.pins.map(\.id)
        let others = catalog.others.map(\.id)
        precondition(initial.first == "com.apple.finder")
        precondition(Set(initial + others).count == initial.count + others.count)
        precondition(zip(catalog.others, catalog.others.dropFirst()).allSatisfy {
            $0.name.localizedStandardCompare($1.name) != .orderedDescending
        })
        if let open = catalog.others.first {
            catalog.pin(open)
            precondition(!catalog.others.contains { $0.id == open.id })
            catalog.unpin(open)
            precondition(catalog.others.contains { $0.id == open.id })
        }

        let finder = catalog.pins[0]
        catalog.unpin(finder)
        catalog.move(finder, by: 1)
        precondition(catalog.pins.map(\.id) == initial)
        for app in catalog.pins.dropFirst() { catalog.unpin(app) }
        precondition(AppCatalog(defaults: store).pins.map(\.id) == [finder.id])
        func app(_ name: String) -> ShelfItem {
            let url = URL(fileURLWithPath: "/System/Applications/\(name).app", isDirectory: true)
            return ShelfItem(id: Bundle(url: url)!.bundleIdentifier!, name: name,
                             url: url, icon: NSImage(size: NSSize(width: 16, height: 16)))
        }
        let text = app("TextEdit")
        let notes = app("Notes")
        catalog.pin(text)
        catalog.pin(notes)
        catalog.pin(text)
        catalog.pin(finder)
        catalog.move(text, by: -1)
        catalog.move(notes, by: 1)
        precondition(catalog.pins.map(\.id) == [finder.id, text.id, notes.id])
        catalog.move(notes, by: -1)
        precondition(AppCatalog(defaults: store).pins.map(\.id) == [finder.id, notes.id, text.id])
        catalog.move(notes, by: 1)
        catalog.unpin(text)
        precondition(AppCatalog(defaults: store).pins.map(\.id) == [finder.id, notes.id])
        catalog.reset()
        precondition(catalog.pins.map(\.id) == initial)
        precondition(AppCatalog(defaults: store).pins.map(\.id) == initial)

        // A later Dock change must not silently change an imported shelf.
        let isolated = EphemeralDefaults()
        func dock(_ app: ShelfItem) -> [String: Any] {
            ["persistent-apps": [["tile-data": ["bundle-identifier": app.id,
              "file-data": ["_CFURLString": app.url.absoluteString]]]]]
        }
        var source: [String: Any]? = dock(text)
        func relaunch() -> AppCatalog { AppCatalog(defaults: isolated, readDock: { source }) }
        precondition(relaunch().pins.map(\.id) == [finder.id, text.id])
        source = dock(notes)
        let saved = relaunch()
        precondition(saved.pins.map(\.id) == [finder.id, text.id])
        saved.reset()
        source = nil
        precondition(relaunch().pins.map(\.id) == [finder.id, notes.id])
        saved.reset()
        precondition(saved.pins.map(\.id) == [finder.id, notes.id])
        var failed = false
        let missing = ShelfItem(id: "example.org.missing", name: "Missing",
            url: URL(fileURLWithPath: "/QuietShelf-missing-app.app"), icon: text.icon)
        saved.open(missing) { _ in failed = true }
        precondition(failed)
        print("AppCatalog passed. Imported \(initial.count) including Finder, \(others.count) other running apps.")
    }
}
