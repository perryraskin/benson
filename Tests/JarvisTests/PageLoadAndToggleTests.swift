import CoreGraphics
import Foundation
import XCTest
@testable import JarvisCore

/// Waiting for pages after a navigation, going straight to search results, toggles that already show the
/// requested state, and the local click model's speed and experiment rules.
final class PageLoadAndToggleTests: XCTestCase {

    // MARK: - Page load

    func testLoadStateFromTheBrowser() {
        XCTAssertEqual(PageLoadPolicy.isLoaded(loaded: true, progress: nil), true)
        XCTAssertEqual(PageLoadPolicy.isLoaded(loaded: nil, progress: 1.0), true)
        XCTAssertEqual(PageLoadPolicy.isLoaded(loaded: false, progress: 0.4), false)
        XCTAssertEqual(PageLoadPolicy.isLoaded(loaded: nil, progress: 0.6), false)
        XCTAssertNil(PageLoadPolicy.isLoaded(loaded: nil, progress: nil))
    }

    func testBlankScreenshotsAreRecognised() {
        // The owner's blank YouTube page: 21 KB at 1024 x 665.
        XCTAssertTrue(PageLoadPolicy.looksBlank(jpegBytes: 21 * 1024, width: 1024, height: 665))
        // Real pages in the same log: 66 KB and more.
        XCTAssertFalse(PageLoadPolicy.looksBlank(jpegBytes: 66 * 1024, width: 1024, height: 665))
        XCTAssertFalse(PageLoadPolicy.looksBlank(jpegBytes: 154 * 1024, width: 1024, height: 665))
        XCTAssertFalse(PageLoadPolicy.looksBlank(jpegBytes: 0, width: 1024, height: 665))
    }

    // MARK: - Search results URL

    func testRequestsAreRead() {
        XCTAssertEqual(ToggleStatePolicy.intents(in: "and press play").first?.desired, .playing)
        XCTAssertEqual(ToggleStatePolicy.intents(in: "Switch Bluetooth on.").first?.desired, .on)
        XCTAssertEqual(ToggleStatePolicy.intents(in: "Switch Bluetooth on.").first?.subject, ["bluetooth"])
        XCTAssertEqual(ToggleStatePolicy.intents(in: "turn off wi-fi").first?.desired, .off)
        XCTAssertEqual(ToggleStatePolicy.intents(in: "unmute the video").first?.desired, .unmuted)
        XCTAssertTrue(ToggleStatePolicy.intents(in: "open my playlist on the display").isEmpty)
    }

    func testLatestRequestWinsAndVagueOnesKeepTheSubject() {
        let conversation = "Switch Bluetooth on.\nSwitch it off."
        let intent = ToggleStatePolicy.currentIntent(from: conversation)
        XCTAssertEqual(intent?.desired, .off)
        XCTAssertEqual(intent?.subject, ["bluetooth"])
        XCTAssertNil(ToggleStatePolicy.currentIntent(from: "pause it, then play the next one"))
        XCTAssertNil(ToggleStatePolicy.currentIntent(from: "open the downloads folder"))
    }

    func testPlayWhenTheButtonSaysPauseIsAlreadyDone() {
        let intent = ToggleStatePolicy.currentIntent(from: "Open YouTube and search for the best lo-fi music and press play.")
        XCTAssertNotNil(ToggleStatePolicy.alreadyDone(intent: intent, title: "Pause (k)", value: nil, role: "AXButton"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: intent, title: "Play (k)", value: nil, role: "AXButton"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: intent, title: "Next (SHIFT+n)", value: nil, role: "AXButton"))
        let pause = ToggleStatePolicy.currentIntent(from: "pause the music")
        XCTAssertNotNil(ToggleStatePolicy.alreadyDone(intent: pause, title: "Play", value: nil, role: "AXButton"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: pause, title: "Pause", value: nil, role: "AXButton"))
    }

    func testBluetoothSwitchThatIsAlreadyOn() {
        let on = ToggleStatePolicy.currentIntent(from: "Switch Bluetooth on.")
        XCTAssertNotNil(ToggleStatePolicy.alreadyDone(intent: on, title: "Bluetooth", value: "on", role: "AXCheckBox"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: on, title: "Bluetooth", value: "off", role: "AXCheckBox"))
        // A switch for something else is pressed as normal.
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: on, title: "AirDrop", value: "on", role: "AXCheckBox"))
        // "Switch it off" after "switch Bluetooth on": the Bluetooth switch that is already off.
        let off = ToggleStatePolicy.currentIntent(from: "Switch Bluetooth on.\nSwitch it off.")
        XCTAssertNotNil(ToggleStatePolicy.alreadyDone(intent: off, title: "Bluetooth", value: "off", role: "AXSwitch"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: off, title: "Bluetooth", value: "on", role: "AXSwitch"))
        // No value to read, or not a switch: press as normal.
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: on, title: "Bluetooth", value: nil, role: "AXCheckBox"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: on, title: "Bluetooth", value: "on", role: "AXRow"))
    }

    func testMuteButtons() {
        let unmute = ToggleStatePolicy.currentIntent(from: "unmute it")
        XCTAssertNotNil(ToggleStatePolicy.alreadyDone(intent: unmute, title: "Mute (m)", value: nil, role: "AXButton"))
        let mute = ToggleStatePolicy.currentIntent(from: "mute the video")
        XCTAssertNotNil(ToggleStatePolicy.alreadyDone(intent: mute, title: "Unmute (m)", value: nil, role: "AXButton"))
        XCTAssertNil(ToggleStatePolicy.alreadyDone(intent: mute, title: "Mute (m)", value: nil, role: "AXButton"))
    }
}
