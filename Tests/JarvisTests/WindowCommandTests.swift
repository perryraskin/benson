import XCTest
@testable import JarvisCore

final class WindowCommandTests: XCTestCase {
    private let inventory = WindowInventory(windows: [
        .init(id: "w1", app: "Canvas", minimized: true, focused: false),
        .init(id: "w2", app: "Canvas", minimized: false, focused: true),
        .init(id: "w3", app: "Other", minimized: true, focused: false)
    ], history: [.init(operation: "minimize_window", ids: ["w1", "gone"])])

    func testOnlyCurrentWindowIDsAreAccepted() {
        XCTAssertEqual(inventory.targets("restore_window", "recent"), ["w1"])
        XCTAssertEqual(inventory.targets("restore_window", "w3"), ["w3"])
        XCTAssertEqual(inventory.targets("minimize_window", "all"), ["w2"])
        for target in ["Canvas", "gone", "w2", "all", ""] {
            XCTAssertTrue(inventory.targets("restore_window", target).isEmpty)
        }
        XCTAssertTrue(inventory.targets("minimize_window", "w1").isEmpty)
        XCTAssertTrue(inventory.targets("unknown", "w1").isEmpty)
    }

    func testHistoryDoesNotReplayOlderActions() {
        let event = WindowInventory.Event(operation: "restore_window", ids: ["w2"])
        let newer = WindowInventory(windows: inventory.windows, history: inventory.history + [event])
        XCTAssertTrue(newer.targets("restore_window", "recent").isEmpty)
    }

    func testPlannerSchema() throws {
        let schema = JarvisPrompts.executeBatchJSONSchema
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let actions = try XCTUnwrap(properties["actions"] as? [String: Any])
        let items = try XCTUnwrap(actions["items"] as? [String: Any])
        let fields = try XCTUnwrap(items["properties"] as? [String: Any])
        let op = try XCTUnwrap(fields["op"] as? [String: Any])
        let options = try XCTUnwrap(op["enum"] as? [String])
        for name in ["minimize_window", "restore_window"] {
            XCTAssertTrue(options.contains(name))
            XCTAssertTrue(JarvisPrompts.systemPrompt.contains(name))
        }
    }

    func testJournalRestoresWindowsWithoutKeystrokes() {
        let entries: [ActionJournal.ReversibleEntry] = [.minimizedWindows(id: UUID(), count: 3)]
        XCTAssertEqual(ActionJournal.summarize(entries: entries), "3 windows")
        XCTAssertEqual(ActionJournal.rewindPlan(for: entries), ["restore_windows"])
    }
}
