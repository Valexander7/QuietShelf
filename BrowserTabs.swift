import AppKit
import ApplicationServices

/// Identifiers are opaque strings in Chrome's scripting dictionary. They survive
/// reordering and are only used for the lifetime of one context menu.
struct BrowserTab: Equatable {
    let id: String
    let title: String
    let active: Bool

    // Measure with the native menu font. Character counts give very different
    // widths for narrow letters, emoji and non-Latin titles.
    @MainActor
    func label(font: NSFont, width: CGFloat = 264) -> String {
        let line = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !line.isEmpty else { return "Untitled tab" }
        func fits(_ text: String) -> Bool {
            (text as NSString).size(withAttributes: [.font: font]).width <= width
        }
        if fits(line) { return line }
        var lo = 0, hi = line.count
        while hi - lo > 1 {
            let middle = (lo + hi) / 2
            if fits(String(line.prefix(middle)) + "…") { lo = middle } else { hi = middle }
        }
        return String(line.prefix(lo)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

struct TabWindow {
    let id: String
    let tabs: [BrowserTab]
}

enum TabIssue: Error {
    case permission, changed, unavailable
}

/// Only communicate with an already running browser. The Apple event codes below
/// come from Chrome and Brave's identical scripting.sdef files. No URLs, page
/// contents or JavaScript are involved. All event calls run off the main thread.
struct BrowserTabs {
    static func supported(_ id: String) -> Bool {
        id == "com.google.Chrome" || id == "com.brave.Browser"
    }

    let pid: pid_t
    private typealias Descriptor = NSAppleEventDescriptor
    private func code(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func spec(_ kind: String, _ form: String, _ key: Descriptor,
                      in parent: Descriptor = .null()) throws -> Descriptor {
        let item = Descriptor.record()
        item.setDescriptor(Descriptor(typeCode: code(kind)), forKeyword: code("want"))
        item.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
        item.setDescriptor(parent, forKeyword: code("from"))
        item.setDescriptor(key, forKeyword: code("seld"))
        guard let value = item.coerce(toDescriptorType: code("obj ")) else { throw TabIssue.unavailable }
        return value
    }

    private func property(_ name: String, of parent: Descriptor) throws -> Descriptor {
        try spec("prop", "prop", Descriptor(typeCode: code(name)), in: parent)
    }

    // Ask Chrome for "every window whose mode is normal". Private windows
    // are excluded by the browser before it returns any tab titles.
    private func normalWindows() throws -> Descriptor {
        let match = Descriptor.record()
        guard let current = Descriptor(descriptorType: code("exmn"), bytes: nil, length: 0) else {
            throw TabIssue.unavailable
        }
        match.setDescriptor(Descriptor(enumCode: code("=   ")), forKeyword: code("relo"))
        match.setDescriptor(try property("mode", of: current), forKeyword: code("obj1"))
        match.setDescriptor(Descriptor(string: "normal"), forKeyword: code("obj2"))
        guard let test = match.coerce(toDescriptorType: code("cmpd")) else { throw TabIssue.unavailable }
        return try spec("cwin", "test", test)
    }

    private func allTabs(in parent: Descriptor) throws -> Descriptor {
        var all = code("all ")
        guard let ordinal = Descriptor(descriptorType: code("abso"), bytes: &all, length: 4) else {
            throw TabIssue.unavailable
        }
        return try spec("CrTb", "indx", ordinal, in: parent)
    }

    private func event(_ key: String, of object: Descriptor, set value: Descriptor? = nil) throws -> Descriptor {
        let message = Descriptor(eventClass: code("core"), eventID: code(value == nil ? "getd" : "setd"),
            targetDescriptor: Descriptor(processIdentifier: pid), returnID: -1, transactionID: 0)
        message.setParam(try property(key, of: object), forKeyword: code("----"))
        if let value { message.setParam(value, forKeyword: code("data")) }
        let reply: Descriptor
        do {
            // Only request access at the explicit consent point in read().
            let noPrompt = NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))
            reply = try message.sendEvent(options: [.waitForReply, .neverInteract, noPrompt], timeout: 0.75)
        } catch {
            let status = (error as NSError).code
            if status == errAEEventNotPermitted || status == errAEEventWouldRequireUserConsent {
                throw TabIssue.permission
            }
            throw TabIssue.unavailable
        }
        let status = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0
        if status == errAEEventNotPermitted || status == errAEEventWouldRequireUserConsent { throw TabIssue.permission }
        if status == -1728 { throw TabIssue.changed }
        guard status == 0 else { throw TabIssue.unavailable }
        if value != nil { return .null() }
        guard let result = reply.paramDescriptor(forKeyword: code("----")) else { throw TabIssue.unavailable }
        return result
    }

    private func items(_ list: Descriptor) throws -> [Descriptor] {
        guard list.descriptorType == code("list") else { throw TabIssue.changed }
        return try (0..<list.numberOfItems).map { index in
            guard let item = list.atIndex(index + 1) else { throw TabIssue.changed }
            return item
        }
    }

    private func ids(_ list: Descriptor) throws -> [String] {
        try items(list).map {
            guard let id = $0.stringValue, !id.isEmpty else { throw TabIssue.changed }
            return id
        }
    }

    private func snapshot() throws -> [TabWindow] {
        let windows = try normalWindows()
        let windowIDs = try ids(event("ID  ", of: windows))
        guard !windowIDs.isEmpty else { return [] }
        let all = try allTabs(in: windows)
        let tabIDs = try items(event("ID  ", of: all)).map(ids)
        let titles = try items(event("pnam", of: all))
        let active = try items(event("acTI", of: windows))
        // A tab may have moved or closed between the batched reads.
        guard windowIDs.count == tabIDs.count, titles.count == tabIDs.count, active.count == tabIDs.count,
              try items(event("ID  ", of: all)).map(ids) == tabIDs else { throw TabIssue.changed }
        return try windowIDs.indices.compactMap { i in
            let names = try items(titles[i])
            guard names.count == tabIDs[i].count else { throw TabIssue.changed }
            if names.isEmpty { return nil }
            let tabs = names.indices.map { j in
                BrowserTab(id: tabIDs[i][j], title: names[j].stringValue ?? "",
                           active: Int(active[i].int32Value) == j + 1)
            }
            return TabWindow(id: windowIDs[i], tabs: tabs)
        }
    }

    func read(ask: Bool) throws -> [TabWindow] {
        let address = Descriptor(processIdentifier: pid)
        let status = AEDeterminePermissionToAutomateTarget(address.aeDesc, typeWildCard, typeWildCard, ask)
        if status == errAEEventNotPermitted || status == errAEEventWouldRequireUserConsent { throw TabIssue.permission }
        guard status == noErr else { throw TabIssue.unavailable }
        do { return try snapshot() }
        catch TabIssue.changed { return try snapshot() }
    }

    // Re-resolve by stable ID at click time, even if a tab moved to another window.
    func select(_ id: String, raiseWindow: Bool = true) throws {
        let windows = try normalWindows()
        let windowIDs = try ids(event("ID  ", of: windows))
        let groups = try items(event("ID  ", of: allTabs(in: windows))).map(ids)
        guard groups.count == windowIDs.count, let row = groups.firstIndex(where: { $0.contains(id) }) else {
            throw TabIssue.changed
        }
        let window = try spec("cwin", "ID  ", Descriptor(string: windowIDs[row]))
        guard try event("mode", of: window).stringValue == "normal" else { throw TabIssue.changed }
        let current = try ids(event("ID  ", of: allTabs(in: window)))
        guard let index = current.firstIndex(of: id) else { throw TabIssue.changed }
        _ = try event("acTI", of: window, set: Descriptor(int32: Int32(index + 1)))
        let active = try property("acTa", of: window)
        guard try event("ID  ", of: active).stringValue == id else { throw TabIssue.changed }
        guard raiseWindow else { return }
        if try event("pmnd", of: window).booleanValue {
            _ = try event("pmnd", of: window, set: Descriptor(boolean: false))
        }
        _ = try event("pidx", of: window, set: Descriptor(int32: 1))
    }
}

struct TabSession {
    let read: () throws -> [TabWindow]
    let choose: (String) throws -> Void
    let activate: () -> Void

    static func running(_ bundleID: String) -> TabSession? {
        guard BrowserTabs.supported(bundleID),
              let browser = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { !$0.isTerminated && $0.activationPolicy == .regular }) else { return nil }
        let link = BrowserTabs(pid: browser.processIdentifier)
        return TabSession(read: {
            guard !browser.isTerminated else { throw TabIssue.unavailable }
            return try link.read(ask: true)
        }, choose: { tabID in
            guard !browser.isTerminated else { throw TabIssue.changed }
            try link.select(tabID)
        }, activate: {
            if !browser.isTerminated { browser.activate() }
        })
    }
}
