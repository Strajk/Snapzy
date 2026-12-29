//
//  HistoryTextTileMergerTests.swift
//  SnapzyTests
//

import XCTest
@testable import Snapzy

final class HistoryTextTileMergerTests: XCTestCase {
  private typealias Merger = HistoryTextTileMerger

  func testWordsCutOnBothSidesOfASeamAreJoined() {
    XCTAssertEqual(
      sideBySide("Uncaught TypeError: Cannot rea", 500...1000, "ror: Cannot read properties", 800...1300),
      "Uncaught TypeError: Cannot read properties"
    )
  }

  func testAMisreadCutLetterIsReplacedByTheWholeOne() {
    XCTAssertEqual(
      sideBySide("of undefined (reading 'n", 600...1000, "ed (reading 'map')", 800...1100),
      "of undefined (reading 'map')"
    )
  }

  func testALineInsideTheOverlapIsKeptOnce() {
    XCTAssertEqual(sideBySide("Total", 850...950, "Total", 850...950), "Total")
  }

  func testTextWithoutSpacesIsJoined() {
    XCTAssertEqual(sideBySide("請求書の合計金額", 760...1000, "計金額は千円です", 940...1180), "請求書の合計金額は千円です")
  }

  func testReadingsThatDisagreeAreBothKept() {
    XCTAssertEqual(sideBySide("alpha", 700...1000, "zyx", 900...1200), "alpha zyx")
  }

  func testNeighbouringColumnsStaySeparate() {
    XCTAssertEqual(sideBySide("Name", 700...820, "Price", 900...1000), "Name\nPrice")
  }

  func testLinesInTheVerticalOverlapAreKeptOnceAndCutOnesDropped() {
    let upper = Merger.Tile(rect: CGRect(x: 0, y: 0, width: 1000, height: 1000), lines: [
      line("first", 0...100, y: 100), line("near the middle", 0...300, y: 880), line("cut in ha", 0...300, y: 975),
    ])
    let lower = Merger.Tile(rect: CGRect(x: 0, y: 800, width: 1000, height: 1000), lines: [
      line("sliced top", 0...300, y: 800), line("near the middle", 0...300, y: 882),
      line("cut in half", 0...300, y: 975), line("last", 0...100, y: 1500),
    ])
    XCTAssertEqual(Merger.text(of: [upper, lower]), "first\nnear the middle\ncut in half\nlast")
  }

  func testATileWithoutTextKeepsItsNeighboursLines() {
    let upper = Merger.Tile(rect: CGRect(x: 0, y: 0, width: 1000, height: 1000), lines: [line("only", 0...100, y: 100)])
    let lower = Merger.Tile(rect: CGRect(x: 0, y: 800, width: 1000, height: 1000), lines: [])
    XCTAssertEqual(Merger.text(of: [upper, lower]), "only")
    XCTAssertEqual(Merger.text(of: [lower]), "")
  }

  // MARK: - Helpers

  /// Tiles 0...1000 and 800...1800.
  private func sideBySide(_ left: String, _ leftX: ClosedRange<Int>, _ right: String, _ rightX: ClosedRange<Int>) -> String {
    Merger.text(of: [
      .init(rect: CGRect(x: 0, y: 0, width: 1000, height: 900), lines: [line(left, leftX, y: 300)]),
      .init(rect: CGRect(x: 800, y: 0, width: 1000, height: 900), lines: [line(right, rightX, y: 303)]),
    ])
  }

  private func line(_ text: String, _ x: ClosedRange<Int>, y: Int) -> Merger.Line {
    .init(text: text, box: CGRect(x: x.lowerBound, y: y, width: x.count - 1, height: 30))
  }
}
