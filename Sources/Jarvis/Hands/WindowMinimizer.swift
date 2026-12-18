import AppKit

struct WindowInventory: Codable, Sendable {
    struct Item: Codable, Sendable {
        let id: String
        let app: String
        let minimized: Bool
        let focused: Bool
    }

    struct Event: Codable, Sendable {
        let operation: String
        let ids: [String]
    }

    let windows: [Item]
    let history: [Event]

    func targets(_ op: String, _ target: String?) -> [String] {
        guard let target, op == "minimize_window" || op == "restore_window" else { return [] }
        let restoring = op == "restore_window"
        let eligible = windows.filter { $0.minimized == restoring }
        if target == "all" && !restoring { return eligible.map(\.id) }
        if target == "recent" && restoring {
            guard let last = history.last, last.operation == "minimize_window" else { return [] }
            return eligible.filter { last.ids.contains($0.id) }.map(\.id)
        }
        return eligible.filter { $0.id == target }.map(\.id)
    }
}

actor WindowMinimizer {
    static let shared = WindowMinimizer()

    @MainActor
    static func eligiblePIDs(all: Bool, state: AppState) -> [pid_t] {
        let workspace = NSWorkspace.shared
        let apps = all ? workspace.runningApplications : [workspace.frontmostApplication].compactMap { $0 }
        let excluded = state.excludedAppNameSet()
        return apps.compactMap { app in
            guard app.activationPolicy == .regular, !app.isHidden, !app.isTerminated,
                  let id = app.bundleIdentifier, !PrivacyAppPolicy.isSystemSecurityOrSelf(bundleID: id),
                  !state.enablePrivacyShield || !PrivacyAppPolicy.isPrivacyBlocked(
                    appName: app.localizedName ?? "", bundleID: id, userExcludedApps: excluded
                  ) else { return nil }
            return app.processIdentifier
        }
    }

    struct App: Sendable {
        let pid: pid_t
        let name: String
        let front: Bool
    }

    @MainActor
    static func context() async -> String {
        guard AXIsProcessTrusted() else { return "Window controls unavailable: Accessibility disabled." }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let apps = eligiblePIDs(all: true, state: AppState.shared).compactMap { pid -> App? in
            guard let name = NSRunningApplication(processIdentifier: pid)?.localizedName else { return nil }
            return App(pid: pid, name: name, front: front == pid)
        }
        return await shared.snapshot(apps)
    }

    private struct Entry {
        let pid: pid_t
        let ref: AXUIElement
        let item: WindowInventory.Item
    }

    private var entries: [Entry] = []
    private var history: [WindowInventory.Event] = []
    private var serial = 0
    private var batchID: UUID?
    private var batch: [String] = []

    func clear() {
        entries = []
        history = []
        batchID = nil
        batch = []
    }

    private func snapshot(_ apps: [App]) -> String {
        let attributes = [kAXMinimizedAttribute, kAXSubroleAttribute, "AXFullScreen"] as CFArray
        var next: [Entry] = []
        for app in apps {
            if Task.isCancelled { return "" }
            let ref = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(ref, 0.1)
            guard let windows = read(ref, kAXWindowsAttribute) as? [AXUIElement] else { continue }
            let focused = app.front ? read(ref, kAXFocusedWindowAttribute) : nil
            for window in windows {
                AXUIElementSetMessagingTimeout(window, 0.1)
                var values: CFArray?
                let minimized: Bool
                if AXUIElementCopyMultipleAttributeValues(window, attributes, [], &values) == .success,
                   let fields = values as? [Any], fields.count == 3,
                   let flag = fields[0] as? Bool {
                    guard flag || (fields[1] as? String == kAXStandardWindowSubrole
                        && fields[2] as? Bool != true) else { continue }
                    minimized = flag
                } else {
                    guard let flag = read(window, kAXMinimizedAttribute) as? Bool,
                          flag || (read(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
                            && read(window, "AXFullScreen") as? Bool != true) else { continue }
                    minimized = flag
                }
                let old = entries.first { $0.pid == app.pid && CFEqual($0.ref, window) }
                if old == nil { serial += 1 }
                let item = WindowInventory.Item(id: old?.item.id ?? "w\(serial)", app: app.name,
                    minimized: minimized, focused: focused.map { CFEqual($0, window) } ?? false)
                next.append(Entry(pid: app.pid, ref: window, item: item))
            }
        }
        entries = next
        let present = Set(next.map(\.item.id))
        let visibleHistory = history.map { WindowInventory.Event(operation: $0.operation, ids: $0.ids.filter(present.contains)) }
        let inventory = WindowInventory(windows: next.map(\.item), history: visibleHistory)
        guard let data = try? JSONEncoder().encode(inventory) else { return "" }
        return "WINDOW INVENTORY (history oldest first): " + String(decoding: data, as: UTF8.self)
    }

    private func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private func change(_ window: AXUIElement, minimized: Bool) -> Bool {
        AXUIElementSetMessagingTimeout(window, 0.5)
        guard read(window, kAXMinimizedAttribute) as? Bool == !minimized else { return false }
        let value = NSNumber(value: minimized)
        let result = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, value)
        guard result == .success || result == .cannotComplete else { return false }
        for attempt in 0...5 {
            if read(window, kAXMinimizedAttribute) as? Bool == minimized { return true }
            if attempt < 5 { Thread.sleep(forTimeInterval: 0.04) }
        }
        return false
    }

    func perform(op: String, target: String?, eligible: Set<pid_t>, task: UUID) -> [String] {
        let inventory = WindowInventory(windows: entries.map(\.item), history: history)
        let ids = inventory.targets(op, target)
        let minimizing = op == "minimize_window"
        var changed: [String] = []
        for index in entries.indices where ids.contains(entries[index].item.id) {
            if Task.isCancelled { break }
            let entry = entries[index]
            var owner: pid_t = 0
            guard eligible.contains(entry.pid), AXUIElementGetPid(entry.ref, &owner) == .success,
                  owner == entry.pid, read(entry.ref, kAXRoleAttribute) as? String == kAXWindowRole,
                  !minimizing || (read(entry.ref, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
                    && read(entry.ref, "AXFullScreen") as? Bool != true),
                  change(entry.ref, minimized: minimizing) else { continue }
            if !minimizing { AXUIElementPerformAction(entry.ref, kAXRaiseAction as CFString) }
            let item = entry.item
            entries[index] = Entry(pid: owner, ref: entry.ref, item: .init(id: item.id, app: item.app,
                minimized: minimizing, focused: false))
            changed.append(item.id)
        }
        guard !changed.isEmpty else { return [] }
        if minimizing {
            if batchID != task { batch = [] }
            batchID = task
            batch += changed
        } else {
            batch.removeAll { changed.contains($0) }
        }
        history.append(.init(operation: op, ids: changed))
        history = Array(history.suffix(8))
        return changed
    }

    func restore(id: UUID, eligible: Set<pid_t>) -> Int {
        guard batchID == id else { return 0 }
        let ids = batch
        return ids.reduce(0) { count, target in
            count + perform(op: "restore_window", target: target, eligible: eligible, task: id).count
        }
    }
}
