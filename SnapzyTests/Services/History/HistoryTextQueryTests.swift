//
//  HistoryTextQueryTests.swift
//  SnapzyTests
//
//  Matching and snippet rules for searching History by recognized text.
//

import XCTest
@testable import Snapzy

final class HistoryTextQueryTests: XCTestCase {

  // MARK: - Query

  func testQuerySplitsFoldsAndDeduplicatesWords() {
    XCTAssertEqual(HistoryTextQuery("  Invoice\tCAFÉ \n invoice ").terms, ["invoice", "cafe"])
    XCTAssertTrue(HistoryTextQuery(" \n ").isEmpty)
  }

  func testFoldIgnoresCaseDiacriticsWidthAndStrokes() {
    XCTAssertEqual(HistoryTextQuery.fold("Příliš ŽLUŤOUČKÝ"), "prilis zlutoucky")
    XCTAssertEqual(HistoryTextQuery.fold("Tổng cộng: 5.000 đồng"), "tong cong: 5.000 dong")
    XCTAssertEqual(HistoryTextQuery.fold("ＡＢＣ１２３"), "abc123")
  }

  // MARK: - Snippet

  func testSnippetIsOneLineAndHighlightsTheOriginalSpelling() throws {
    let snippet = try XCTUnwrap(HistoryTextSnippet.make(from: "Účet\n\nFaktúra č. 42 \n Spolu", terms: ["faktura"]))
    XCTAssertEqual(snippet.text, "Účet Faktúra č. 42 Spolu")
    XCTAssertEqual(highlighted(snippet), ["Faktúra"])
  }

  func testSnippetHighlightsStrokeLetters() throws {
    let snippet = try XCTUnwrap(HistoryTextSnippet.make(from: "Giá 5.000 đồng", terms: ["dong"]))
    XCTAssertEqual(highlighted(snippet), ["đồng"])
  }

  func testSnippetKeepsTheMatchNearTheStart() throws {
    let source = String(repeating: "lorem ipsum ", count: 200) + "TypeError: x is undefined" + String(repeating: " dolor", count: 200)
    let snippet = try XCTUnwrap(HistoryTextSnippet.make(from: source, terms: ["typeerror"]))
    XCTAssertTrue(snippet.text.hasPrefix("…"))
    XCTAssertTrue(snippet.text.hasSuffix("…"))
    XCTAssertLessThan(try XCTUnwrap(snippet.highlights.first).location, 20)
    XCTAssertLessThan(snippet.text.count, 120)
    XCTAssertEqual(highlighted(snippet), ["TypeError"])
  }

  func testSnippetPrefersThePlaceWithMostWords() throws {
    let source = "error log " + String(repeating: "filler ", count: 60) + "network error timeout"
    let snippet = try XCTUnwrap(HistoryTextSnippet.make(from: source, terms: ["error", "timeout"]))
    XCTAssertEqual(highlighted(snippet), ["error", "timeout"])
  }

  func testSnippetMergesOverlappingMatches() throws {
    let snippet = try XCTUnwrap(HistoryTextSnippet.make(from: "invoice", terms: ["invo", "voice"]))
    XCTAssertEqual(highlighted(snippet), ["invoice"])
  }

  func testSnippetNeverSplitsEmoji() throws {
    let source = String(repeating: "👩‍👩‍👧‍👦", count: 40) + "needle" + String(repeating: "👩‍👩‍👧‍👦", count: 40)
    let snippet = try XCTUnwrap(HistoryTextSnippet.make(from: source, terms: ["needle"]))
    XCTAssertFalse(snippet.text.unicodeScalars.contains("\u{FFFD}"))
    XCTAssertTrue(snippet.text.filter { $0 != "…" && !"needle".contains($0) }.allSatisfy { $0 == "👩‍👩‍👧‍👦" })
    XCTAssertEqual(highlighted(snippet), ["needle"])
  }

  func testSnippetOfEmptyTextIsNil() {
    XCTAssertNil(HistoryTextSnippet.make(from: " \n", terms: ["a"]))
  }

  private func highlighted(_ snippet: HistoryTextSnippet) -> [String] {
    snippet.highlights.map { (snippet.text as NSString).substring(with: $0) }
  }
}
