import AVFoundation
import Foundation
import XCTest
@testable import JarvisCore

/// Pure turn-taking decisions: dormant wake, endpointing, short answers, the local addressee
/// check, Voice ID gating, stage timings, spoken replies and error presentation.
final class VoiceTurnPolicyTests: XCTestCase {

    private let english = VoiceLexicon.Resolved(.builtIn, preferredLanguages: ["en-US"])

    func testInterruptWithDirectedSpeech() {
        XCTAssertTrue(OpenMicAddressee.shouldInterrupt("open the calendar", speaking: "Here is the weather."))
        XCTAssertTrue(OpenMicAddressee.shouldInterrupt("what is on my screen", speaking: "The time is noon."))
        XCTAssertFalse(OpenMicAddressee.shouldInterrupt("Open the calendar!", speaking: "You can open the calendar here."))
        XCTAssertFalse(OpenMicAddressee.shouldInterrupt("yeah", speaking: "Ready."))
        XCTAssertFalse(OpenMicAddressee.shouldInterrupt("we had lunch yesterday", speaking: "Ready."))
    }

    // MARK: - Dormant wake requires direct address (voice Bug 2)

    func testDormantWakeIgnoresNounMentions() {
        let mentions = [
            "the Benson team",
            "the Benson",
            "I told Benson yesterday",
            "this is Benson",
            "a guy called Benson",
            "Detective Benson, open up",
            "Captain Benson said so",
            "we should ask Benson about that later",
            "my friend Benson"
        ]
        for text in mentions {
            XCTAssertEqual(
                WakeAndSTTManager.classifyDormantWake(in: text, wakeWord: "benson", lexicon: english),
                .none,
                "\"\(text)\" is a mention, not an address"
            )
        }
    }

    func testDormantWakeAcceptsDirectAddress() {
        let cases: [(String, String)] = [
            ("Benson", ""),
            ("Benson open YouTube", "open YouTube"),
            ("Benson, what time is it", "what time is it"),
            ("hey Benson, scroll down", "scroll down"),
            ("okay Benson open my mail", "open my mail"),
            ("um Benson", ""),
            ("Thanks. Benson, close the tab", "close the tab"),
            ("see you at five Benson open YouTube", "open YouTube"),
            ("alright so Benson could you pause that", "could you pause that")
        ]
        for (text, command) in cases {
            XCTAssertEqual(
                WakeAndSTTManager.classifyDormantWake(in: text, wakeWord: "benson", lexicon: english),
                .direct(command: command),
                "\"\(text)\""
            )
        }
    }

    func testAmbiguousBareWakeIsDeferredNotFired() {
        // "hey" misheard as "a": wake only if nothing follows.
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "a Benson", wakeWord: "benson", lexicon: english), .ambiguousBare)
        // Once more words arrive it resolves one way or the other.
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "a Benson burner", wakeWord: "benson", lexicon: english), .none)
        XCTAssertEqual(
            WakeAndSTTManager.classifyDormantWake(in: "a Benson open Safari", wakeWord: "benson", lexicon: english),
            .direct(command: "open Safari")
        )
        // One stray word before a bare wake is also deferred; a title never is.
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "it Benson", wakeWord: "benson", lexicon: english), .ambiguousBare)
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "Detective Benson", wakeWord: "benson", lexicon: english), .none)
    }

    func testStrictWakeRequiresExactName() {
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "Bensen open Notes", wakeWord: "benson", exactOnly: true), .none)
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "Benson open Notes", wakeWord: "benson", exactOnly: true), .direct(command: "open Notes"))
    }

    func testHeyBensonWakePhrase() {
        XCTAssertEqual(
            WakeAndSTTManager.classifyDormantWake(in: "hey Benson open Notes", wakeWord: "hey benson", lexicon: english),
            .direct(command: "open Notes")
        )
        XCTAssertEqual(
            WakeAndSTTManager.classifyDormantWake(in: "Hay Bensen, open Notes", wakeWord: "hey benson", lexicon: english),
            .direct(command: "open Notes"),
            "Common spellings of both words still match"
        )
        // With the two-word phrase selected, the bare name no longer wakes.
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "Benson open Notes", wakeWord: "hey benson", lexicon: english), .none)
        XCTAssertEqual(WakeAndSTTManager.classifyDormantWake(in: "I said hey to Benson", wakeWord: "hey benson", lexicon: english), .none)

        // Leading wake phrase strips cleanly for stop and sleep parsing.
        XCTAssertEqual(WakeAndSTTManager.stripLeadingWakeWord(in: "hey benson stop", wakeWord: "hey benson"), "stop")
        XCTAssertTrue(WakeAndSTTManager.isExplicitStopIntent("hey benson stop", wakeWord: "hey benson"))
        XCTAssertTrue(WakeAndSTTManager.isDirectSleepCommand("hey benson go to sleep", wakeWord: "hey benson"))
        // The recognizer is biased toward the name only, not the greeting.
        XCTAssertEqual(WakeAndSTTManager.wakeBiasPhrase(for: "hey benson", lexicon: english), "benson")
        XCTAssertEqual(WakeAndSTTManager.wakeBiasPhrase(for: "Benson", lexicon: english), "Benson")
    }

    func testExistingWakeExtractionStillWorks() {
        // The non-dormant extraction keeps its behavior, including the legacy fallback.
        XCTAssertEqual(WakeAndSTTManager.extractAfterWakeWord(in: "Benson, open X", wakeWord: "benson"), "open X")
        XCTAssertNil(WakeAndSTTManager.extractAfterWakeWord(in: "the Benson team", wakeWord: "benson", requireDirectAddress: true))
        XCTAssertNotNil(WakeAndSTTManager.extractAfterWakeWord(in: "the Benson team", wakeWord: "benson"))
    }

    // MARK: - Endpointing (voice Bugs 4 and 10)

    func testDeicticCommandsNoLongerWaitTwoSeconds() {
        let earlybird = VoiceEndpointPolicy.Context(usingEarlybird: true)
        XCTAssertEqual(VoiceEndpointPolicy.targetSilenceMs(for: "what is this", context: earlybird, lexicon: english), 540)
        XCTAssertEqual(VoiceEndpointPolicy.targetSilenceMs(for: "can you explain that", context: earlybird, lexicon: english), 460)
        XCTAssertLessThan(VoiceEndpointPolicy.targetSilenceMs(for: "summarize this", context: earlybird, lexicon: english), 1000)
        // Real mid-thought endings still get the long wait.
        XCTAssertEqual(VoiceEndpointPolicy.targetSilenceMs(for: "send a message to", context: earlybird, lexicon: english), 2200)
        // Fallback timers follow the same list.
        XCTAssertEqual(WakeAndSTTManager.recommendedSilenceMs(for: "what is this"), 1100)
        XCTAssertEqual(WakeAndSTTManager.recommendedSilenceMs(for: "open youtube and"), 2500)
        XCTAssertEqual(WakeAndSTTManager.recommendedSilenceMs(for: "open the quarterly report now"), 850)
    }

    func testCompleteInstantCommandsCommitFast() {
        let instant = ["open YouTube", "Open Slack.", "new tab", "next tab", "go to GitHub", "switch to Safari", "please open youtube", "volume up", "pause video"]
        for text in instant {
            XCTAssertTrue(VoiceEndpointPolicy.isCompleteInstantCommand(text, lexicon: english), text)
        }
        // Destructive, unknown or unfinished commands never take the fast path.
        let notInstant = ["close Slack", "quit Safari", "delete that", "open", "open the", "open reports", "undo", "go back", "copy", "if I say open youtube"]
        for text in notInstant {
            XCTAssertFalse(VoiceEndpointPolicy.isCompleteInstantCommand(text, lexicon: english), text)
        }
        let earlybird = VoiceEndpointPolicy.Context(usingEarlybird: true)
        XCTAssertEqual(VoiceEndpointPolicy.targetSilenceMs(for: "open YouTube", context: earlybird, lexicon: english), 300)
        XCTAssertEqual(VoiceEndpointPolicy.targetSilenceMs(for: "close Slack", context: earlybird, lexicon: english), 700)
        // Steering, dictation and live scroll keep their own timings.
        XCTAssertEqual(
            VoiceEndpointPolicy.targetSilenceMs(for: "open YouTube", context: .init(usingEarlybird: true, isSteering: true), lexicon: english),
            620
        )
        XCTAssertEqual(
            VoiceEndpointPolicy.targetSilenceMs(for: "scroll down", context: .init(usingEarlybird: true, isPureLiveScroll: true), lexicon: english),
            240
        )
        XCTAssertEqual(
            VoiceEndpointPolicy.targetSilenceMs(for: "type hello there", context: .init(usingEarlybird: false, isLiveDictating: true), lexicon: english),
            720
        )
    }

    // MARK: - Short answers (voice Bug 3)

    func testShortAnswersPassOnlyWhileAQuestionIsShowing() {
        for answer in ["yes", "no", "okay", "ok", "yeah", "nope", "sure", "the second one", "yes please"] {
            XCTAssertTrue(ShortAnswerWindow.isShortAnswer(answer, lexicon: english), answer)
            XCTAssertFalse(
                WakeAndSTTManager.isTrivialOpenSessionNoise(answer, wakeWord: "benson", allowShortAnswers: true),
                "\(answer) answers a question"
            )
        }
        for noise in ["yes", "no", "okay", "um", "uh"] {
            XCTAssertTrue(WakeAndSTTManager.isTrivialOpenSessionNoise(noise, wakeWord: "benson", allowShortAnswers: false), noise)
        }
        // Fillers stay noise even while a question is showing.
        XCTAssertTrue(WakeAndSTTManager.isTrivialOpenSessionNoise("um", wakeWord: "benson", allowShortAnswers: true))
        XCTAssertFalse(ShortAnswerWindow.isShortAnswer("um", lexicon: english))
        XCTAssertFalse(ShortAnswerWindow.isShortAnswer("yes I think we should leave now", lexicon: english))
    }

    func testShortAnswerWindowOpensAndExpires() {
        ShortAnswerWindow.close()
        XCTAssertFalse(ShortAnswerWindow.isOpen(now: 100))
        XCTAssertTrue(ShortAnswerWindow.replyInvitesAnswer("Which one, the first or the second?"))
        XCTAssertFalse(ShortAnswerWindow.replyInvitesAnswer("Opened YouTube."))

        ShortAnswerWindow.open(forSeconds: 20, now: 100)
        XCTAssertTrue(ShortAnswerWindow.isOpen(now: 110))
        XCTAssertFalse(ShortAnswerWindow.isOpen(now: 121))
        ShortAnswerWindow.open(forSeconds: 20, now: 100)
        ShortAnswerWindow.close()
        XCTAssertFalse(ShortAnswerWindow.isOpen(now: 101))
    }

    // MARK: - Local addressee check (F2)

    func testAddresseeCheckIsConservative() {
        let addressed = [
            "open my calendar", "scroll down", "can you summarize this page", "please close that tab",
            "what is this", "okay so open mail", "yeah so can you open that", "new tab", "what time is it"
        ]
        for text in addressed {
            XCTAssertEqual(OpenMicAddressee.assess(text, lexicon: english), .addressed, text)
        }
        let chatter = [
            "I think we should leave around six", "did you see the game last night", "she said it moved to Friday",
            "we're going to be late again", "you know what I mean", "he was really annoyed about it",
            "thanks", "how are you doing today", "good morning"
        ]
        for text in chatter {
            XCTAssertEqual(OpenMicAddressee.assess(text, lexicon: english), .sideChatter, text)
        }
        // Anything in between stays unclear and is still handed to the agent when idle.
        let unclear = ["the blue one", "no the other one", "how do I export this as a PDF", "weather tomorrow", "I want to open the report"]
        for text in unclear {
            XCTAssertNotEqual(OpenMicAddressee.assess(text, lexicon: english), .sideChatter, text)
        }
    }

    func testOpenMicCommandFilterAndSteeringGate() {
        XCTAssertTrue(WakeAndSTTManager.shouldDropOpenMicCommand("I think we should leave", filterEnabled: true, answerWindowOpen: false))
        XCTAssertFalse(WakeAndSTTManager.shouldDropOpenMicCommand("I think we should leave", filterEnabled: false, answerWindowOpen: false))
        XCTAssertFalse(WakeAndSTTManager.shouldDropOpenMicCommand("open mail", filterEnabled: true, answerWindowOpen: false))
        // A short answer is never filtered while a question is showing.
        XCTAssertFalse(WakeAndSTTManager.shouldDropOpenMicCommand("yes", filterEnabled: true, answerWindowOpen: true))
        XCTAssertFalse(WakeAndSTTManager.shouldDropOpenMicCommand("no thanks", filterEnabled: true, answerWindowOpen: true))

        // Steering halts a running job, so it needs a command or a clear correction.
        XCTAssertTrue(OpenMicAddressee.allowsSteering("use Safari instead", lexicon: english))
        XCTAssertTrue(OpenMicAddressee.allowsSteering("no the other one", lexicon: english))
        XCTAssertTrue(OpenMicAddressee.allowsSteering("wait", lexicon: english))
        XCTAssertTrue(OpenMicAddressee.allowsSteering("actually no, click on that video in the top left", lexicon: english))
        XCTAssertTrue(OpenMicAddressee.allowsSteering("About actually click on that okay, no more thinking tonight video.", lexicon: english))
        XCTAssertEqual(OpenMicAddressee.assess("No, I meant X quick.", lexicon: english), .addressed)
        XCTAssertFalse(OpenMicAddressee.allowsSteering("I think the pizza is here", lexicon: english))
        XCTAssertFalse(OpenMicAddressee.allowsSteering("the weather looks nice today outside", lexicon: english))
        XCTAssertFalse(OpenMicAddressee.allowsSteering("did you feed the dog", lexicon: english))

        // Open-mic visual Listening orb promotes immediately for clear commands, never for side talk.
        XCTAssertTrue(OpenMicAddressee.shouldShowListeningOrb("Click play", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertTrue(OpenMicAddressee.shouldShowListeningOrb("Great. Can you take me to X?", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertTrue(OpenMicAddressee.shouldShowListeningOrb("Close that other tab", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertTrue(OpenMicAddressee.shouldShowListeningOrb("Right click that", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertTrue(OpenMicAddressee.shouldShowListeningOrb("yes", shortAnswerWindowOpen: true, lexicon: english))
        XCTAssertFalse(OpenMicAddressee.shouldShowListeningOrb("Click", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertFalse(OpenMicAddressee.shouldShowListeningOrb("Right, so today we are", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertFalse(OpenMicAddressee.shouldShowListeningOrb("I think we should leave", shortAnswerWindowOpen: false, lexicon: english))
        XCTAssertFalse(OpenMicAddressee.shouldShowListeningOrb("yes", shortAnswerWindowOpen: false, lexicon: english))
    }

    // MARK: - Stage timings (F5, voice Bug 9)

    func testStageTimingRecorderMeasuresFromEndOfSpeech() {
        final class Clock: @unchecked Sendable {
            var t: Double = 1_000
        }
        let clock = Clock()
        let recorder = StageTimingRecorder(persistURL: nil, now: { clock.t })

        // Speech ended 460 ms before commit: the endpoint wait is part of the measurement.
        recorder.beginTurn(source: "wake", wordCount: 5, silenceMsAlreadyElapsed: 460)
        recorder.mark(.commit)
        XCTAssertFalse(recorder.hasDispatchedTurn)
        // Model output before dispatch belongs to an earlier task and is ignored.
        recorder.mark(.firstToken)

        clock.t += 0.095
        recorder.mark(.sttDone, backend: "Parakeet", wordCount: 6)
        recorder.mark(.dispatch)
        XCTAssertTrue(recorder.hasDispatchedTurn)
        clock.t += 0.400
        recorder.mark(.firstToken)
        clock.t += 0.050
        recorder.mark(.firstToken) // Only the first occurrence counts.
        clock.t += 0.150
        recorder.mark(.firstAction)
        clock.t += 1.0
        let finished = recorder.finishTurn()

        XCTAssertEqual(finished?.commitMs, 460)
        XCTAssertEqual(finished?.sttDoneMs, 555)
        XCTAssertEqual(finished?.dispatchMs, 555)
        XCTAssertEqual(finished?.firstTokenMs, 955)
        XCTAssertEqual(finished?.firstActionMs, 1155)
        XCTAssertEqual(finished?.doneMs, 2155)
        XCTAssertEqual(finished?.sttBackend, "Parakeet")
        XCTAssertEqual(finished?.wordCount, 6)
        XCTAssertEqual(recorder.latest, finished)
        XCTAssertFalse(recorder.hasDispatchedTurn)

        let line = StageTimingRecorder.summaryLine(try! XCTUnwrap(finished))
        XCTAssertEqual(line, "wake 6w: commit 460 ms, STT 555 ms (Parakeet), first token 955 ms, first action 1.2 s, done 2.2 s")

        // A turn that never reached the agent is not recorded.
        recorder.beginTurn(source: "open", wordCount: 1)
        recorder.mark(.commit)
        XCTAssertNil(recorder.finishTurn())
        recorder.discardActiveTurn()
        XCTAssertEqual(recorder.recent().count, 1)

        // History is bounded.
        for _ in 0..<(StageTimingRecorder.maxHistory + 10) {
            recorder.beginTurn(source: "typed", wordCount: 2)
            recorder.mark(.dispatch)
            clock.t += 0.2
            recorder.finishTurn()
        }
        XCTAssertEqual(recorder.recent().count, StageTimingRecorder.maxHistory)
        let stats = StageTimingRecorder.percentiles(recorder.recent(), stage: .done)
        XCTAssertEqual(stats?.p50, 200)
        XCTAssertEqual(StageTimingRecorder.summaryLine(recorder.recent()[0]), "typed 2w: done 200 ms")
    }

    func testStageTimingsPersistAsOwnerOnlyJSONLines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("benson-timings-\(UUID().uuidString)")
        let url = dir.appendingPathComponent("stage-timings.jsonl")
        defer { try? FileManager.default.removeItem(at: dir) }
        let recorder = StageTimingRecorder(persistURL: url)
        recorder.beginTurn(source: "wake", wordCount: 3)
        recorder.mark(.commit)
        recorder.mark(.dispatch)
        XCTAssertNotNil(recorder.finishTurn())

        // The write is asynchronous on a utility queue.
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: url.path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(text.contains("\"source\":\"wake\""))
        XCTAssertFalse(text.contains("command"), "Only counts and timings are stored, never the command text")
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
    }
}
