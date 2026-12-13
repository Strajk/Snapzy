//
//  ScreenshotLastAreaStoreTests.swift
//  SnapzyTests
//
//  Unit tests for repeat-area screenshot rect persistence.
//

import AppKit
import XCTest
@testable import Snapzy

@MainActor
final class ScreenshotLastAreaStoreTests: XCTestCase {

  private var previousRects: Any?
  private var previousLast: Any?

  override func setUp() {
    super.setUp()
    previousLast = UserDefaults.standard.object(forKey: PreferencesKeys.screenshotLastAreaRect)
    previousRects = UserDefaults.standard.object(forKey: PreferencesKeys.screenshotRecentAreaRects)
    UserDefaults.standard.removeObject(forKey: PreferencesKeys.screenshotRecentAreaRects)
    UserDefaults.standard.removeObject(forKey: PreferencesKeys.screenshotLastAreaRect)
  }

  override func tearDown() {
    UserDefaults.standard.set(previousRects, forKey: PreferencesKeys.screenshotRecentAreaRects)
    UserDefaults.standard.set(previousLast, forKey: PreferencesKeys.screenshotLastAreaRect)
    super.tearDown()
  }

  func testRecentAreasMigrateDeduplicateAndSkipDisconnectedScreens() throws {
    let name = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let display = CGRect(x: 0, y: 0, width: 900, height: 900)
    let areas = (0 ... 10).map { CGRect(x: 10 * $0, y: 10, width: 60, height: 80) }
    defaults.set(["x": 0.0, "y": 10.0, "width": 60.0, "height": 80.0], forKey: PreferencesKeys.screenshotLastAreaRect)
    func recent() -> [CGRect] { ScreenshotLastAreaStore.recent(defaults: defaults, screens: [display]) }
    XCTAssertEqual(recent(), [areas[0]])
    for area in areas.dropFirst() { ScreenshotLastAreaStore.save(area, defaults: defaults) }
    XCTAssertEqual(recent(), Array(areas.suffix(8).reversed()))
    ScreenshotLastAreaStore.save(areas[6], defaults: defaults)
    XCTAssertEqual(recent().count, 8)
    XCTAssertEqual(recent().first, areas[6])
    ScreenshotLastAreaStore.save(.zero, defaults: defaults)
    ScreenshotLastAreaStore.save(display.offsetBy(dx: 1000, dy: 0), defaults: defaults)
    XCTAssertEqual(recent().count, 7)
    XCTAssertEqual(recent().first, areas[6])
  }

  func testRecallMovesFromAnchorAndCyclesWithoutMutatingSavedAreas() throws {
    let display = CGRect(x: -500, y: 0, width: 500, height: 500)
    let first = CGRect(x: -200, y: 120, width: 40, height: 60)
    let second = first.offsetBy(dx: -100, dy: 0)
    var recall = try XCTUnwrap(AreaRecall(areas: [first, second], older: true))
    XCTAssertEqual(recall.rect, first)
    recall.beginMove(at: .zero)
    recall.move(to: CGPoint(x: 15, y: 10), screens: [display])
    recall.move(to: CGPoint(x: 35, y: -7), screens: [display])
    recall.move(to: CGPoint(x: 5000, y: 0), screens: [display])
    recall.endMove()
    recall.move(to: .zero, screens: [display])
    XCTAssertEqual(recall.rect, first.offsetBy(dx: 35, dy: -7))
    recall.cycle(older: false)
    XCTAssertEqual(recall.rect, second)
    recall.cycle(older: true)
    XCTAssertEqual(recall.rect, first)
    XCTAssertNil(AreaRecall(areas: [], older: true))
  }

  func testLoadReturnsNilWhenNothingStored() {
    XCTAssertNil(ScreenshotLastAreaStore.load())
  }

  func testSaveThenLoadRoundTripsRect() {
    let screenFrame = NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let rect = screenFrame.insetBy(dx: 100, dy: 100)

    ScreenshotLastAreaStore.save(rect)

    XCTAssertEqual(ScreenshotLastAreaStore.load(), rect)
  }

  func testLoadReturnsNilForCorruptedPayload() {
    UserDefaults.standard.set(["x": "not-a-number"], forKey: PreferencesKeys.screenshotLastAreaRect)

    XCTAssertNil(ScreenshotLastAreaStore.load())
  }

  func testLoadReturnsNilWhenRectIsOffAllScreens() {
    let offscreen = CGRect(x: -1_000_000, y: -1_000_000, width: 200, height: 200)
    ScreenshotLastAreaStore.save(offscreen)

    XCTAssertNil(ScreenshotLastAreaStore.load())
  }
}
