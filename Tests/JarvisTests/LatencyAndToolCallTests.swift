import CoreGraphics
import Foundation
import XCTest
@testable import JarvisCore

/// Latency instrumentation, OpenRouter caching, sending less, tool-call repair and per-model prompt fit.
final class LatencyAndToolCallTests: XCTestCase {

    // MARK: - Helpers

    private func payload(
        model: String,
        messages: [ConversationMessage],
        baseURL: String? = nil
    ) -> LLMRequestPayload {
        LLMRequestPayload(
            systemPrompt: JarvisPrompts.systemPrompt,
            messages: messages,
            tier: .vision,
            modelID: model,
            apiKey: "test-key",
            customBaseURL: baseURL,
            reasoningEffort: .lowest
        )
    }

    private func node(_ id: Int, _ role: String, _ title: String, x: Int = 10, y: Int = 10, focused: Bool = false) -> AXNodeSnapshot {
        AXNodeSnapshot(id: id, role: role, title: title, value: nil, x: x, y: y, w: 40, h: 20, isFocused: focused)
    }

    private func desktop(_ elements: [AXNodeSnapshot]) -> DesktopContextSnapshot {
        DesktopContextSnapshot(
            appName: "Google Chrome",
            bundleID: "com.google.Chrome",
            pid: 7,
            windowTitle: "Example",
            windowFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            screenSize: CGSize(width: 1440, height: 900),
            elements: elements,
            secureFieldRects: [],
            elapsedMs: 1
        )
    }

    func testTraceMeasuresEachStageAndTheBreakdownLineReadsCleanly() throws {
        final class Clock: @unchecked Sendable {
            var t = 100.0
        }
        let clock = Clock()
        let trace = LLMRequestTrace(
            provider: "OpenRouter",
            api: "messages",
            model: "anthropic/claude-haiku-5.5",
            streaming: true,
            perception: LLMPerceptionTiming(turn: 1, perceptionMs: 310, captureMs: 180, jpegEncodeMs: 22, axShown: 40, axTotal: 64),
            now: { clock.t }
        )
        clock.t = 100.004
        trace.markBuilt(bodyBytes: 217_000, messages: [
            ConversationMessage(role: .user, text: "x", imageBase64: String(repeating: "A", count: 192_000), imageWidth: 1024, imageHeight: 665)
        ])
        trace.markSent()
        clock.t = 100.650; trace.markHeaders(status: 200); trace.markFirstEvent()
        clock.t = 101.020; trace.markFirstDelta()
        clock.t = 101.250; trace.markFirstAction()
        trace.setUsage(LLMTokenUsage(inputTokens: 1240, cachedReadTokens: 3100, outputTokens: 85, estimatedUSD: 0))
        trace.setToolCall(.valid)
        trace.noteUpstream(in: ["provider": "Amazon Bedrock"])
        trace.noteUpstream(in: ["provider": "Google"])
        clock.t = 101.600
        let log = LLMLatencyLog()
        let rec = trace.finish(log: log)

        XCTAssertEqual(rec.buildMs, 4)
        XCTAssertEqual(rec.headersMs, 650)
        XCTAssertEqual(rec.firstDeltaMs, 1020)
        XCTAssertEqual(rec.firstActionMs, 1250)
        XCTAssertEqual(rec.totalMs, 1600)
        XCTAssertEqual(rec.imageCount, 1)
        XCTAssertEqual(rec.imageBytes, 192_000)
        XCTAssertEqual(log.recent().count, 1)
        XCTAssertEqual(log.toolCallStats(model: "Anthropic/Claude-Haiku-5.5").valid, 1)
        // Finishing again records nothing new.
        _ = trace.finish(log: log)
        XCTAssertEqual(log.recent().count, 1)

        let line = LLMLatencyLog.breakdownLine(rec)
        XCTAssertEqual(rec.upstream, "Amazon Bedrock")
        XCTAssertTrue(line.hasPrefix("Latency turn 1, OpenRouter anthropic/claude-haiku-5.5 via Amazon Bedrock: "), line)
        XCTAssertTrue(line.contains("prep 310 ms (screenshot 180 ms, encode 22 ms, AX 40 of 64)"), line)
        XCTAssertTrue(line.contains("body 212 KB (1 image, 188 KB)"), line)
        XCTAssertTrue(line.contains("first event 646 ms"), line)
        XCTAssertTrue(line.contains("first token 1.02 s"), line)
        XCTAssertTrue(line.contains("first action 1.25 s"), line)
        XCTAssertTrue(line.contains("tokens 1,240 new + 3,100 cached, 85 out"), line)
        XCTAssertTrue(line.contains("tool call valid"), line)
        XCTAssertFalse(line.contains("—"))
    }

    func testLatencyLogPersistsOwnerOnlyJSONLinesWithoutContent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("benson-latency-\(UUID().uuidString)")
        let url = dir.appendingPathComponent("llm-requests.jsonl")
        let log = LLMLatencyLog(persistURL: url)
        var rec = LLMRequestRecord(provider: "Anthropic", api: "messages", model: "claude-haiku-5-5", streaming: true)
        rec.bodyBytes = 1200
        rec.toolCall = .repaired
        rec.repairs = ["done as boolean"]
        log.record(rec)
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: url.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.1)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text.split(separator: "\n").count, 1)
        XCTAssertTrue(text.contains("\"toolCall\":\"repaired\""))
        XCTAssertFalse(text.contains("startUptime"))
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
        try? FileManager.default.removeItem(at: dir)
    }

    func testStageTimingPlacesTheUsedRequestOnTheTurnTimeline() {
        final class Clock: @unchecked Sendable { var t = 50.0 }
        let clock = Clock()
        let recorder = StageTimingRecorder(now: { clock.t })
        recorder.beginTurn(source: "wake", wordCount: 4, silenceMsAlreadyElapsed: 300)
        var rec = LLMRequestRecord(provider: "OpenRouter", api: "messages", model: "m", streaming: true)
        rec.startUptime = 50.2
        rec.sentMs = 10
        rec.firstEventMs = 900
        recorder.noteModelRequest(rec)
        recorder.mark(.dispatch)
        clock.t = 52
        let turn = recorder.finishTurn()
        XCTAssertEqual(turn?.requestSentMs, 510)
        XCTAssertEqual(turn?.firstEventMs, 1400)
        XCTAssertTrue(StageTimingRecorder.summaryLine(turn!).contains("request 510 ms, first event 1.4 s"))
    }

    // MARK: - Tool-call repair

    private let validPlan = #"{"ignore":false,"actions":[{"op":"click","x":10,"y":20}],"done":false,"need_screenshot":false,"escalate_deep":false}"#

    func testValidPlanNeedsNoRepair() throws {
        let decoded = try JarvisPrompts.decodePlanDetailed(from: validPlan)
        XCTAssertTrue(decoded.repairs.isEmpty)
        XCTAssertEqual(decoded.plan.actions.first?.op, "click")
    }

    func testWrongTypesAreRepairedLocally() throws {
        let raw = #"{"ignore":"false","actions":[{"op":"scroll","dy":"-6.0"},{"op":"hotkey","keys":"cmd+t"},{"op":"click","x":"120","y":"88.5","id":"12"}],"done":"true","need_screenshot":0,"escalate_deep":false,"say":42}"#
        let decoded = try JarvisPrompts.decodePlanDetailed(from: raw)
        XCTAssertFalse(decoded.repairs.isEmpty)
        XCTAssertEqual(decoded.plan.done, true)
        XCTAssertEqual(decoded.plan.ignore, false)
        XCTAssertEqual(decoded.plan.say, "42")
        XCTAssertEqual(decoded.plan.actions.count, 3)
        XCTAssertEqual(decoded.plan.actions[0].dy, -6)
        XCTAssertEqual(decoded.plan.actions[1].keys ?? [], ["cmd", "t"])
        XCTAssertEqual(decoded.plan.actions[2].x, 120)
        XCTAssertEqual(decoded.plan.actions[2].y, 88.5)
        XCTAssertEqual(decoded.plan.actions[2].id, 12)
    }

    func testStrayWrappersAndLoneActionObjectsAreUnwrapped() throws {
        let wrapped = #"{"execute_batch":{"ignore":false,"actions":{"op":"open_url","url":"https://x.com"},"done":true,"need_screenshot":false,"escalate_deep":false}}"#
        let a = try JarvisPrompts.decodePlanDetailed(from: wrapped)
        XCTAssertEqual(a.plan.actions.map(\.op), ["open_url"])
        XCTAssertTrue(a.repairs.contains("unwrapped execute_batch"))

        let fnCall = #"{"name":"execute_batch","arguments":"{\"ignore\":false,\"actions\":[{\"op\":\"key\",\"key\":\"return\"}],\"done\":true,\"need_screenshot\":false,\"escalate_deep\":false}"}"#
        XCTAssertEqual(try JarvisPrompts.decodePlanDetailed(from: fnCall).plan.actions.first?.key, "return")

        let doubleEncoded = "\"" + validPlan.replacingOccurrences(of: "\"", with: "\\\"") + "\""
        XCTAssertEqual(try JarvisPrompts.decodePlanDetailed(from: doubleEncoded).plan.actions.first?.op, "click")
    }

    func testMisspelledOpsAreCorrectedOnlyWhenUnambiguousAndNeverIntoHighRiskOps() {
        XCTAssertEqual(ToolCallRepair.correctedOp("openURL"), "open_url")
        XCTAssertEqual(ToolCallRepair.correctedOp("Open-Url"), "open_url")
        XCTAssertEqual(ToolCallRepair.correctedOp("clik"), "click")
        XCTAssertEqual(ToolCallRepair.correctedOp("type_txt"), "type_text")
        XCTAssertEqual(ToolCallRepair.correctedOp("hotkeys"), "hotkey")
        XCTAssertNil(ToolCallRepair.correctedOp("click"))
        XCTAssertNil(ToolCallRepair.correctedOp("draw"), "legacy inline op stays valid")
        XCTAssertNil(ToolCallRepair.correctedOp("shel"), "never corrected into shell")
        XCTAssertNil(ToolCallRepair.correctedOp("applescrpt"))
        XCTAssertNil(ToolCallRepair.correctedOp("teleport"))
        XCTAssertNil(ToolCallRepair.correctedOp("go"))
    }

    func testStreamedAndFinalStepsAgreeAfterOpCorrection() throws {
        let raw = #"{"ignore":false,"actions":[{"op":"clik","x":1,"y":2},{"op":"type_text","text":"hi"}],"done":true,"need_screenshot":false,"escalate_deep":false}"#
        var scanner = StreamingActionScanner()
        var streamed: [ActionStep] = []
        for ch in raw { streamed += scanner.feed(String(ch)) }
        let final = try JarvisPrompts.decodePlanDetailed(from: raw)
        XCTAssertEqual(streamed.map(\.op), ["click", "type_text"])
        XCTAssertEqual(final.plan.actions.map(\.op), streamed.map(\.op))
        XCTAssertEqual(final.repairs, ["op clik -> click"])
    }

    func testRepairNeverInventsActionsOrGuessesIdentifiers() {
        // A fractional element id cannot be rounded into a different element.
        XCTAssertThrowsError(try JarvisPrompts.decodePlanDetailed(from: #"{"ignore":false,"actions":[{"op":"click","id":12.5}],"done":false,"need_screenshot":false,"escalate_deep":false}"#))
        // Not JSON at all stays an error.
        XCTAssertThrowsError(try JarvisPrompts.decodePlanDetailed(from: "I will click the button"))
        // Repairs keep the action count exactly.
        let plan = try? JarvisPrompts.decodePlanDetailed(from: #"{"ignore":"no","actions":[],"done":"yes","need_screenshot":false,"escalate_deep":false}"#)
        XCTAssertEqual(plan?.plan.actions.count, 0)
        // An unknown op that is not close to a real one is passed through for the executor to reject.
        XCTAssertEqual(try? JarvisPrompts.decodeActionStep(from: Data(#"{"op":"teleport"}"#.utf8)).op, "teleport")
    }

    func testComputerUseStyleCoordinatesAndOpAliases() throws {
        // "left_click" is not a Benson op and not a near spelling of one, so no op is invented.
        XCTAssertThrowsError(try JarvisPrompts.decodeActionStep(from: Data(#"{"action":"left_click","coordinate":[100,200]}"#.utf8)))
        // An exact op under another key is accepted.
        let step2 = try JarvisPrompts.decodeActionStep(from: Data(#"{"action":"click","coordinate":[100,200]}"#.utf8))
        XCTAssertEqual(step2.op, "click")
        XCTAssertEqual(step2.x, 100)
        XCTAssertEqual(step2.y, 200)
    }


    func testNavigationOnlyFirstTurnsAreRecognizedConservatively() {
        XCTAssertEqual(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "go to youtube and play lo fi music"), .url("https://youtube.com", label: "YouTube"))
        XCTAssertEqual(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "Please open github.com then search for swift packages"), .url("https://github.com", label: "github.com"))
        // Reading cues ("check my ...") keep the screenshot even after a navigation lead.
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "open github.com then check my notifications"))
        XCTAssertEqual(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "open notes and write a shopping list"), .app("Notes"))
        // Anything that points at the current screen keeps its screenshot.
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "open youtube and search for this song"))
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "open gmail and paste it in a new email"))
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "switch to chrome and open a new tab"))
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "what's on my screen"))
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "open the second link"))
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "click subscribe and then go to youtube"))
        XCTAssertNil(ScreenshotPolicy.navigationTarget(forFirstTurnCommand: "go to privacy and security"))
    }

    func testNavigationTargetAlreadyOnScreenKeepsTheScreenshot() {
        let yt = SpeculativeTarget.url("https://youtube.com", label: "YouTube")
        XCTAssertTrue(ScreenshotPolicy.navigationTargetAlreadyOnScreen(yt, frontAppName: "Google Chrome", windowTitle: "lofi hip hop radio - YouTube"))
        XCTAssertFalse(ScreenshotPolicy.navigationTargetAlreadyOnScreen(yt, frontAppName: "Google Chrome", windowTitle: "Inbox - Gmail"))
        let x = SpeculativeTarget.url("https://x.com", label: "X")
        XCTAssertTrue(ScreenshotPolicy.navigationTargetAlreadyOnScreen(x, frontAppName: "Safari", windowTitle: "Home / X"))
        XCTAssertFalse(ScreenshotPolicy.navigationTargetAlreadyOnScreen(x, frontAppName: "Safari", windowTitle: "Xcode release notes"))
        XCTAssertTrue(ScreenshotPolicy.navigationTargetAlreadyOnScreen(.app("Notes"), frontAppName: "Notes", windowTitle: "Shopping"))
    }

    func testEarlierCommandScreenshotsAreCountedForDroppingAndTextIsKept() {
        let msgs = [
            ConversationMessage(role: .user, text: "USER COMMAND: a", imageBase64: "AAAA", imageWidth: 10, imageHeight: 10),
            ConversationMessage(role: .assistant, text: "Ran: click"),
            ConversationMessage(role: .user, text: "OBSERVATION", imageBase64: "BBBB", imageWidth: 10, imageHeight: 10)
        ]
        XCTAssertEqual(JarvisOrchestrator.earlierCommandImageCount(in: msgs, enabled: true), 2)
        XCTAssertEqual(JarvisOrchestrator.earlierCommandImageCount(in: msgs, enabled: false), 0)
        let pruned = JarvisOrchestrator.pruneExpiredTaskImages(in: msgs)
        XCTAssertEqual(pruned.map(\.text), msgs.map(\.text))
        XCTAssertFalse(pruned.contains(where: \.hasImage))
    }

    // MARK: - Accessibility list trimming

    func testShortAccessibilityListsAreNeverTrimmed() {
        let elements = (1...30).map { node($0, "AXLink", "Link \($0)") }
        XCTAssertEqual(AXPromptTrim.select(elements, command: "click subscribe", hasScreenshot: true, visibleBounds: nil).count, 30)
    }

    func testLongListsKeepTheNamedAndFocusedElementsInOrderWithStableIDs() {
        var elements = (1...63).map { node($0, "AXStaticText", "Paragraph \($0)", y: 10 + $0 * 30) }
        elements.insert(node(64, "AXButton", "Subscribe", y: 3000), at: 63)
        elements[5] = node(6, "AXTextField", "Search", focused: true)
        let kept = AXPromptTrim.select(elements, command: "click the Subscribe button", hasScreenshot: true, visibleBounds: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertLessThanOrEqual(kept.count, AXPromptTrim.capWithScreenshot + 1)
        XCTAssertTrue(kept.contains { $0.id == 64 }, "the element the command names is always listed, even off screen")
        XCTAssertTrue(kept.contains { $0.id == 6 }, "the focused element is always listed")
        XCTAssertEqual(kept.map(\.id), kept.map(\.id).sorted(), "screen order kept")

        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 1024, height: 640)
        let summary = desktop(elements).compactPromptSummary(redactSecrets: true, imageLogicalBounds: bounds, imageEncodedSize: size, relevantTo: "click the Subscribe button")
        XCTAssertTrue(summary.contains("(40 of 64, most relevant to the command"), summary)
        XCTAssertTrue(summary.contains("[64] AXButton \"Subscribe\""))
        XCTAssertFalse(summary.contains("Paragraph 50\""))
        let full = desktop(elements).compactPromptSummary(redactSecrets: true, imageLogicalBounds: bounds, imageEncodedSize: size)
        XCTAssertTrue(full.contains("AX Elements (64, coords in attached screenshot px):"))
        // Without a screenshot the list is the only map, so up to 64 elements stay.
        let noShot = desktop(elements).compactPromptSummary(redactSecrets: true, relevantTo: "click the Subscribe button")
        XCTAssertTrue(noShot.contains("AX Elements (64, logical pts):"))
        XCTAssertEqual(AXPromptTrim.shownCount(total: 64, hasScreenshot: true), 40)
        XCTAssertEqual(AXPromptTrim.shownCount(total: 64, hasScreenshot: false), 64)
    }

    func testSizeOnDiskAddsUpFilesInAFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("benson-size-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("weights"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(count: 10_000).write(to: dir.appendingPathComponent("a.bin"))
        try Data(count: 50_000).write(to: dir.appendingPathComponent("weights/b.bin"))

        let size = LocalModelDisk.sizeOnDisk(at: dir)
        XCTAssertGreaterThanOrEqual(size, 60_000)
        XCTAssertLessThan(size, 200_000)
        XCTAssertGreaterThanOrEqual(LocalModelDisk.sizeOnDisk(at: dir.appendingPathComponent("a.bin")), 10_000)
        XCTAssertEqual(LocalModelDisk.sizeOnDisk(at: dir.appendingPathComponent("missing")), 0)
        XCTAssertEqual(LocalModelDisk.sizeOnDisk(at: nil), 0)
    }

    func testLocalModelsPointAtDistinctLocations() {
        let urls = LocalModelKind.allCases.compactMap(\.location).map(\.standardizedFileURL.path)
        XCTAssertEqual(urls.count, LocalModelKind.allCases.count)
        XCTAssertEqual(urls.count, Set(urls).count, "two models would share one delete target")
    }

    func testSensitiveOpsRequireExactNames() {
        for op in ToolCallRepair.exactOnlyOps {
            XCTAssertNil(ToolCallRepair.correctedOp(op.uppercased()))
            XCTAssertNil(ToolCallRepair.correctedOp(op + "s"))
        }
    }
}
