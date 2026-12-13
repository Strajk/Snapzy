//
//  AreaSelectionLivePassthroughKeyboardTests.swift
//  SnapzyTests
//
//  Regression coverage for https://github.com/duongductrong/Snapzy/issues/635: a passthrough
//  overlay that took key status resigned the key window of the app beneath, and Qt apps
//  (DaVinci Resolve) dismiss their tooltips on that deactivation — so OCR never saw them.
//  The overlay now stays non-key and keystrokes arrive through the capture event tap; these
//  tests pin which keys the session consumes so none reaches (and dismisses hover UI in)
//  the app beneath.
//

import AppKit
@testable import Snapzy
import XCTest

final class AreaSelectionLivePassthroughKeyboardTests: XCTestCase {
  override func tearDown() {
    AreaSelectionController.shared.cancelSelection()
    super.tearDown()
  }

  private func startSession(
    allowRepeat: Bool = false,
    completion: @escaping AreaSelectionResultCompletion = { _ in }
  ) throws -> AreaSelectionController {
    try skipIfRunningInCI(
      "Presents real overlay windows via the shared AreaSelectionController, which is flaky on headless CI runners"
    )
    let controller = AreaSelectionController.shared
    controller.startSelection(
      mode: .screenshot, backdrops: [:], applicationConfiguration: nil,
      allowsRepeatAreaCompletion: allowRepeat, completion: completion
    )
    guard !NSScreen.screens.isEmpty else {
      controller.cancelSelection()
      throw XCTSkip("no screens (headless host)")
    }
    return controller
  }

  private func keyEvent(_ keyCode: CGKeyCode, down: Bool = true, flags: CGEventFlags = []) throws -> CGEvent {
    let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down))
    event.flags = flags
    return event
  }

  func testRecallKeysPreviewMoveAndConfirmWithoutChangingInstantRepeat() throws {
    let frame = try XCTUnwrap(NSScreen.screens.first?.frame)
    let latest = CGRect(x: frame.midX, y: frame.midY, width: 90, height: 45)
    let previous = latest.offsetBy(dx: -100, dy: -100)
    let defaults = UserDefaults.standard
    let keys = [PreferencesKeys.screenshotLastAreaRect, PreferencesKeys.screenshotRecentAreaRects]
    let saved = keys.map { defaults.object(forKey: $0) }
    defer {
      for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
    }
    for key in keys { defaults.removeObject(forKey: key) }
    ScreenshotLastAreaStore.save(previous)
    ScreenshotLastAreaStore.save(latest)

    var results: [AreaSelectionResult?] = []
    let controller = try startSession(allowRepeat: true) { results.append($0) }
    func press(_ code: CGKeyCode, down: Bool = true) throws {
      XCTAssertTrue(controller.testHandleLivePassthroughKey(try keyEvent(code, down: down)))
    }
    try press(43) // comma
    try press(43)
    try press(47) // period
    try press(43)
    XCTAssertTrue(results.isEmpty)
    let anchor = CGPoint(x: 200, y: 200) // Quartz global coordinates, y grows downward
    controller.eventTapDidObserveMouseMoved(at: anchor)
    try press(49)
    controller.eventTapDidObserveMouseMoved(at: CGPoint(x: 215, y: 220))
    try press(49, down: false)
    try press(36)
    XCTAssertEqual(results.count, 1)
    XCTAssertEqual((results.last ?? nil)?.rect, previous.offsetBy(dx: 15, dy: -20))

    _ = try startSession(allowRepeat: true) { results.append($0) }
    try press(43)
    try press(53)
    XCTAssertEqual(results.count, 2)
    XCTAssertNil(results.last ?? nil)

    _ = try startSession(allowRepeat: true) { results.append($0) }
    try press(36)
    XCTAssertEqual(results.count, 3)
    XCTAssertEqual((results.last ?? nil)?.rect, latest)
  }

  func testEscape_isConsumedAndCancelsSession() throws {
    var cancelled = false
    let controller = try startSession { result in cancelled = result == nil }

    XCTAssertTrue(controller.testHandleLivePassthroughKey(try keyEvent(53)))
    XCTAssertTrue(cancelled)
    XCTAssertFalse(controller.isPresenting)
  }

  func testUnhandledPlainKeys_areConsumedSoTheAppBeneathNeverSeesThem() throws {
    let controller = try startSession()

    XCTAssertTrue(controller.testHandleLivePassthroughKey(try keyEvent(7)), "plain 'x' keyDown")
    XCTAssertTrue(controller.testHandleLivePassthroughKey(try keyEvent(7, down: false)), "plain 'x' keyUp")
    XCTAssertTrue(controller.testHandleLivePassthroughKey(try keyEvent(49)), "Space with no drag in progress")
    XCTAssertTrue(controller.testHandleLivePassthroughKey(try keyEvent(123)), "arrow key")
    XCTAssertTrue(controller.isPresenting, "unhandled keys must not end the session")
  }

  func testUnhandledCommandChords_passThrough() throws {
    let controller = try startSession()

    XCTAssertFalse(controller.testHandleLivePassthroughKey(try keyEvent(48, flags: .maskCommand)), "⌘Tab down")
    XCTAssertFalse(
      controller.testHandleLivePassthroughKey(try keyEvent(48, down: false, flags: .maskCommand)),
      "the keyUp of a passed-through keyDown follows it"
    )
    XCTAssertTrue(controller.isPresenting)
  }

  /// The capture hotkey's keyDown fires before the session (and its tap) exist, so its keyUp
  /// arrives with no keyDown seen. Swallowing it leaves the WindowServer treating the hotkey as
  /// held, and the next press of the same shortcut is dropped — every second press did nothing.
  func testHotkeyKeyUp_withoutKeyDownInSession_passesThrough() throws {
    let controller = try startSession()

    XCTAssertFalse(controller.testHandleLivePassthroughKey(try keyEvent(21, down: false, flags: [.maskCommand, .maskShift])))
    XCTAssertTrue(controller.isPresenting)
  }
}
