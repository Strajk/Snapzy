//
//  CompareSelectionTests.swift
//  SnapzyTests
//

import AppKit
@testable import Snapzy
import XCTest

@MainActor
final class CompareSelectionTests: XCTestCase {
  private func source(_ name: String, _ time: TimeInterval, isScreenshot: Bool = true) -> CompareSource {
    CompareSource(
      url: URL(fileURLWithPath: "/captures/\(name)"),
      capturedAt: Date(timeIntervalSince1970: time), isScreenshot: isScreenshot
    )
  }

  private func resolve(_ sources: [CompareSource], missing: String? = nil) -> CompareSelection {
    CompareSelection.resolve(sources) { $0.lastPathComponent != missing }
  }

  func testOlderCaptureIsBeforeInAnySelectionOrder() {
    let older = source("z.png", 10)
    let newer = source("a.png", 20)
    XCTAssertEqual(resolve([older, newer]), .ready(before: older, after: newer))
    XCTAssertEqual(resolve([newer, older]), .ready(before: older, after: newer))
  }

  func testSameInstantKeepsAStableOrder() {
    let two = source("Shot 2.png", 10)
    let ten = source("Shot 10.png", 10)
    XCTAssertEqual(resolve([ten, two]), .ready(before: two, after: ten))
    XCTAssertEqual(resolve([two, ten]), .ready(before: two, after: ten))
  }

  func testEveryRefusalExplainsItself() {
    let shot = source("a.png", 1)
    let refusals: [(CompareSelection, CompareSelection)] = [
      (resolve([]), .needsTwoScreenshots),
      (resolve([shot]), .needsTwoScreenshots),
      (resolve([shot, shot, shot]), .needsTwoScreenshots),
      (resolve([shot, source("b.mov", 2, isScreenshot: false)]), .containsMedia),
      (resolve([shot, source("b.png", 2)], missing: "b.png"), .missingFile(name: "b.png")),
    ]
    for (actual, expected) in refusals {
      XCTAssertEqual(actual, expected)
      XCTAssertFalse(actual.explanation?.isEmpty ?? true)
    }
    XCTAssertTrue(CompareSelection.missingFile(name: "b.png").explanation?.contains("b.png") == true)
    XCTAssertNil(resolve([shot, source("b.png", 2)]).explanation)
  }

  func testQuickAccessItemsAreClassified() {
    let image = NSImage(size: NSSize(width: 1, height: 1))
    func item(_ name: String, _ type: QuickAccessItemType) -> CompareSource {
      CompareSource(item: QuickAccessItem(
        id: UUID(), url: URL(fileURLWithPath: "/captures/\(name)"), thumbnail: image,
        capturedAt: Date(), itemType: type, duration: nil
      ))
    }
    XCTAssertTrue(item("a.png", .screenshot).isScreenshot)
    XCTAssertFalse(item("a.GIF", .screenshot).isScreenshot)
    XCTAssertFalse(item("a.mov", .video).isScreenshot)
  }
}
