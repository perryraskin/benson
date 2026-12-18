import AppKit

enum WindowCommand: Equatable {
    case focused, all, restore, restoreRecent, undo

    static func parse(_ text: String) -> Self? {
        var words = text.lowercased().split { $0.isWhitespace || ".,!?".contains($0) }.map(String.init)
        for prefix in [["and"], ["now"], ["please"], ["i", "want", "you", "to"], ["i", "need", "you", "to"], ["can", "you"], ["could", "you"], ["please"]] {
            if words.starts(with: prefix) { words.removeFirst(prefix.count) }
        }
        if words.last == "please" { words.removeLast() }
        switch words.joined(separator: " ") {
        case "minimize", "minimize window", "minimize this window", "minimize app", "minimize this",
             "minimize it", "minimize the window", "minimize the current window", "minimize current window":
            return .focused
        case "minimize everything", "minimize all", "minimize all windows", "minimize all the windows",
             "minimize all my windows", "minimize all apps", "minimize them all", "minimize all of them":
            return .all
        case "put it back", "put that back", "put the window back", "put it back up",
             "bring it back", "bring that back", "bring it back up", "bring the window back",
             "restore it", "restore that window", "unminimize it", "un minimize it", "undo the minimize":
            return .restoreRecent
        case "put it all back", "put everything back", "put them back", "put them all back",
             "restore windows", "restore all windows", "restore minimized windows", "undo minimize",
             "unminimize", "unminimize everything", "unminimize all windows":
            return .restore
        case "undo", "undo that", "undo it": return .undo
        default: return nil
        }
    }
}

struct NamedWindowRequest: Equatable {
    let name: String
    let restore: Bool
    let needsConfirmation: Bool

    static func normalized(_ input: String) -> String {
        input.lowercased().split { $0.isWhitespace || ".,!?".contains($0) }.joined(separator: " ")
    }

    static func parse(_ input: String) -> Self? {
        var text = normalized(input)
        for prefix in ["no ", "actually ", "please ", "i want you to ", "i need you to ", "can you ", "could you ", "please "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.hasSuffix(" please") { text.removeLast(7) }
        if WindowCommand.parse(text) == .restoreRecent { return nil }
        if (text.hasPrefix("bring ") || text.hasPrefix("put ")) && text.hasSuffix(" back") {
            text = "restore " + text.drop(while: { $0 != " " }).dropFirst().dropLast(5)
        }
        for verb in ["minimize", "unminimize", "restore", "unminimized", "easy to minimize", "un minimize"] where text.hasPrefix(verb + " ") {
            let name = String(text.dropFirst(verb.count + 1))
            guard !name.isEmpty, WindowCommand.parse(text) == nil,
                  !name.split(separator: " ").contains(where: { ["and", "then", "except", "or"].contains($0) }) else { return nil }
            return Self(name: name, restore: verb != "minimize" && verb != "easy to minimize",
                        needsConfirmation: verb == "unminimized" || verb == "easy to minimize")
        }
        return nil
    }

    func matches(_ app: String) -> Bool {
        let actual = Self.normalized(app)
        if actual == name { return true }
        return ["t3", "t 3", "t three", "t3 code", "t three code"].contains(name)
            && ["t3 code", "t3 code (beta)", "t3 code (nightly)"].contains(actual)
    }
}

struct WindowFollowUp {
    let pid: pid_t
    let name: String
    let restore: Bool
    let pending: Bool
    let created: TimeInterval

    func resolve(_ input: String, now: TimeInterval) -> Bool? {
        guard (0...20).contains(now - created) else { return nil }
        switch NamedWindowRequest.normalized(input) {
        case "yes please", "do it", "please do it", "i want you to do it", "yes do it":
            return pending ? restore : nil
        case "restore it", "unminimize it", "no restore it", "no unminimize it", "actually restore it":
            return true
        case "no minimize it", "actually minimize it", "minimize it":
            return false
        default: return nil
        }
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

    private var windows: [AXUIElement] = []
    private var batchID: UUID?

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

    func minimize(pids: [pid_t], all: Bool) -> (id: UUID, count: Int)? {
        var changed: [AXUIElement] = []
        for pid in pids {
            if Task.isCancelled { break }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            let candidates: [AXUIElement]
            if all {
                candidates = read(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
            } else if let ref = read(app, kAXFocusedWindowAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() {
                candidates = [ref as! AXUIElement]
            } else if let ref = read(app, kAXMainWindowAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() {
                candidates = [ref as! AXUIElement]
            } else {
                candidates = read(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
            }
            for window in candidates {
                if Task.isCancelled { break }
                AXUIElementSetMessagingTimeout(window, 0.5)
                guard read(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                      read(window, "AXFullScreen") as? Bool != true else { continue }
                if change(window, minimized: true) {
                    changed.append(window)
                    if !all { break }
                }
            }
        }
        guard !changed.isEmpty else { return nil }
        let id = UUID()
        windows = changed
        batchID = id
        return (id, changed.count)
    }

    func restoreOne(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let candidates = read(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for window in windows.reversed() + candidates {
            guard !Task.isCancelled else { return false }
            var owner: pid_t = 0
            guard AXUIElementGetPid(window, &owner) == .success, owner == pid,
                  read(window, kAXRoleAttribute) as? String == kAXWindowRole,
                  change(window, minimized: false) else { continue }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            windows.removeAll { CFEqual($0, window) }
            return true
        }
        return false
    }

    func restore(id: UUID, eligible: Set<pid_t>) -> Int {
        guard batchID == id else { return 0 }
        defer { windows = []; batchID = nil }
        var count = 0
        for window in windows.reversed() {
            if Task.isCancelled { break }
            var pid: pid_t = 0
            guard AXUIElementGetPid(window, &pid) == .success, eligible.contains(pid) else { continue }
            if change(window, minimized: false) { count += 1 }
        }
        return count
    }
}
