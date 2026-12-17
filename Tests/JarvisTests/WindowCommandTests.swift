import XCTest
@testable import JarvisCore

final class WindowCommandTests: XCTestCase {
    func testSpokenWindowRequests() {
        XCTAssertEqual(WindowCommand.parse("and I need you to minimize everything."), .all)
        XCTAssertEqual(WindowCommand.parse("Can you please minimize all my windows?"), .all)
        XCTAssertEqual(WindowCommand.parse("Minimize this window."), .focused)
        XCTAssertEqual(WindowCommand.parse("Undo it."), .undo)
        XCTAssertEqual(WindowCommand.parse("Put it all back."), .restore)
        XCTAssertEqual(WindowCommand.parse("I need you to put it all back."), .restore)
    }

    func testRejectsAmbiguousAndCompoundCommands() {
        for text in ["Everything.", "Don't minimize everything", "Minimize everything except Safari",
                     "minimize this and close it", "undo typing", "what if I minimize everything?"] {
            XCTAssertNil(WindowCommand.parse(text))
        }
    }

    func testJournalRestoresWindowsWithoutKeystrokes() {
        let entries: [ActionJournal.ReversibleEntry] = [.minimizedWindows(id: UUID(), count: 3)]
        XCTAssertEqual(ActionJournal.summarize(entries: entries), "3 windows")
        XCTAssertEqual(ActionJournal.rewindPlan(for: entries), ["restore_windows"])
    }
}
