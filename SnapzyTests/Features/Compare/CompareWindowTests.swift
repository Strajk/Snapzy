//
//  CompareWindowTests.swift
//  SnapzyTests
//

import AppKit
@testable import Snapzy
import XCTest

@MainActor
final class CompareWindowTests: XCTestCase {
  private var directory: URL!
  private var controller: CompareWindowController!
  private var session: CompareSession {
    controller.session
  }

  override func setUp() async throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_CompareWindow_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let sources = try [CGFloat(1), 0].enumerated().map { index, value in
      let url = directory.appendingPathComponent("\(index).png")
      let color = CGColor(srgbRed: value, green: value, blue: value, alpha: 1)
      try CompareTestImages.write(CompareTestImages.make(3_000, 2_000, background: color), to: url)
      return CompareSource(url: url, capturedAt: Date(timeIntervalSince1970: Double(index)), isScreenshot: true)
    }
    controller = CompareWindowController(session: CompareSession(older: sources[0], newer: sources[1]))
    // Laid out but never ordered in, so nothing appears on screen.
    controller.window?.contentView?.layoutSubtreeIfNeeded()
    session.load()
    try await waitUntil { self.session.phase == .ready && self.window.canvas != nil && self.session.viewport.isFit }
  }

  override func tearDown() async throws {
    controller.window?.close()
    controller = nil
    try? FileManager.default.removeItem(at: directory)
  }

  private var window: CompareWindow {
    controller.window as! CompareWindow
  }

  private func press(_ keyCode: UInt16, _ characters: String = "", flags: NSEvent.ModifierFlags = []) throws {
    let event = try XCTUnwrap(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
      context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
      keyCode: keyCode
    ))
    if flags.contains(.command) {
      XCTAssertTrue(window.performKeyEquivalent(with: event))
    } else {
      window.makeFirstResponder(window.canvas)
      window.sendEvent(event)
    }
  }

  func testKeysSwitchModesAndSwap() throws {
    XCTAssertEqual(session.mode, .slider)
    // Czech digit row: the characters are letters, the positions are what counts.
    try press(20, "š")
    XCTAssertEqual(session.mode, .difference)
    try press(19, "ě")
    XCTAssertEqual(session.mode, .sideBySide)
    try press(18, "+")
    XCTAssertEqual(session.mode, .slider)
    try press(1, "s")
    XCTAssertTrue(session.isSwapped)
  }

  func testArrowsMoveTheDividerOnlyInSliderMode() throws {
    try press(124)
    XCTAssertEqual(session.divider, 0.51, accuracy: 0.0001)
    try press(123, flags: .shift)
    XCTAssertEqual(session.divider, 0.41, accuracy: 0.0001)
    for _ in 0 ..< 6 {
      try press(123, flags: .shift)
    }
    XCTAssertEqual(session.divider, 0)

    session.mode = .difference
    session.viewport.zoom(toPercent: 400)
    try press(124)
    XCTAssertEqual(session.divider, 0)
    XCTAssertLessThan(session.viewport.pan.width, 0)
  }

  func testBracketsChangeToleranceInDifferenceMode() throws {
    try press(30, "]")
    XCTAssertEqual(session.tolerancePercent, CompareSession.defaultTolerancePercent)
    session.mode = .difference
    try press(30, "]")
    XCTAssertEqual(session.tolerancePercent, CompareSession.defaultTolerancePercent + 1)
    for _ in 0 ..< 10 {
      try press(33, "[")
    }
    XCTAssertEqual(session.tolerancePercent, 0)
  }

  func testCommandKeysZoomAndFit() throws {
    let fitted = session.viewport.scale
    try press(24, "=", flags: .command)
    XCTAssertGreaterThan(session.viewport.scale, fitted)
    try press(29, "0", flags: .command)
    XCTAssertTrue(session.viewport.isFit)
    try press(27, "-", flags: .command)
    XCTAssertLessThan(session.viewport.scale, fitted)
  }

  func testSpaceIsReleasedWhenTheWindowLosesFocus() throws {
    try press(49, " ")
    XCTAssertEqual(window.canvas?.isSpaceHeld, true)
    window.resignKey()
    XCTAssertEqual(window.canvas?.isSpaceHeld, false)
  }

  func testEscapeAndCommandWClose() throws {
    var closed = 0
    controller.onClose = { _ in closed += 1 }
    window.orderBack(nil)
    try press(53, "\u{1b}")
    XCTAssertEqual(closed, 1)
    XCTAssertNil(session.pair)
    window.orderBack(nil)
    try press(13, "w", flags: .command)
    XCTAssertEqual(closed, 2)
  }

  func testLabelledModesFollowTheSwap() {
    XCTAssertEqual(session.beforeSource, session.olderSource)
    XCTAssertTrue(session.beforeImage?.pixels === session.pair?.older.pixels)
    session.swap()
    XCTAssertEqual(session.beforeSource, session.newerSource)
    XCTAssertTrue(session.beforeImage?.pixels === session.pair?.newer.pixels)
    XCTAssertTrue(session.suggestedFileName().hasPrefix("0 "))
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !condition() {
      guard Date() < deadline else { return XCTFail("Timed out") }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
  }
}
