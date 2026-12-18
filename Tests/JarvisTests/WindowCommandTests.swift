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

    func testPutItBackAfterMinimizingT3() throws {
        let first = try XCTUnwrap(NamedWindowRequest.parse("I need you to minimize T3."))
        XCTAssertTrue(first.matches("T3 Code (Beta)"))
        XCTAssertFalse(first.restore)
        for text in ["Put it back.", "Bring it back up!", "Please put it back", "Can you put that back?",
                     "Now bring it back", "Un minimize it", "Restore that window"] {
            XCTAssertEqual(WindowCommand.parse(text), .restoreRecent)
            XCTAssertNil(NamedWindowRequest.parse(text))
        }
        for text in ["Put T3 back", "Bring T3 back"] {
            let named = try XCTUnwrap(NamedWindowRequest.parse(text))
            XCTAssertTrue(named.restore)
            XCTAssertTrue(named.matches("T3 Code (Beta)"))
        }
        for text in ["Don't put it back", "Put it back and close it", "Put it back in the folder"] {
            XCTAssertNil(WindowCommand.parse(text))
            XCTAssertNil(NamedWindowRequest.parse(text))
        }
    }

    func testNamedApplications() throws {
        let direct = try XCTUnwrap(NamedWindowRequest.parse("Can you please minimize T3?"))
        XCTAssertTrue(direct.matches("T3 Code (Beta)"))
        XCTAssertFalse(direct.matches("T3 Helper"))
        XCTAssertFalse(direct.needsConfirmation)
        XCTAssertFalse(direct.restore)
        XCTAssertTrue(try XCTUnwrap(NamedWindowRequest.parse("Unminimize T three.")).restore)
        XCTAssertTrue(try XCTUnwrap(NamedWindowRequest.parse("Restore Google Chrome")).matches("Google Chrome"))
        for text in ["Don't minimize T3", "minimize T3 and close it", "minimize all windows", "minimize it"] {
            XCTAssertNil(NamedWindowRequest.parse(text))
        }
    }

    func testTranscriptionCorrections() throws {
        for (phrase, restore) in [("Easy to minimize T3.", false), ("unminimized T3.", true)] {
            let request = try XCTUnwrap(NamedWindowRequest.parse(phrase))
            XCTAssertTrue(request.needsConfirmation)
            XCTAssertEqual(request.restore, restore)
            let turn = WindowFollowUp(pid: 42, name: "T3", restore: request.restore, pending: true, created: 1)
            XCTAssertEqual(turn.resolve("I want you to do it.", now: 11), restore)
            XCTAssertEqual(turn.resolve("No, restore it.", now: 11), true)
            XCTAssertNil(turn.resolve("Do it", now: 22))
            XCTAssertNil(turn.resolve("Don't do it", now: 11))
            XCTAssertNil(turn.resolve("yes", now: 11))
        }
        let completed = WindowFollowUp(pid: 42, name: "Safari", restore: false, pending: false, created: 1)
        XCTAssertNil(completed.resolve("do it", now: 2))
        XCTAssertEqual(completed.resolve("unminimize it", now: 2), true)
    }

    func testJournalRestoresWindowsWithoutKeystrokes() {
        let entries: [ActionJournal.ReversibleEntry] = [.minimizedWindows(id: UUID(), count: 3)]
        XCTAssertEqual(ActionJournal.summarize(entries: entries), "3 windows")
        XCTAssertEqual(ActionJournal.rewindPlan(for: entries), ["restore_windows"])
    }
}
