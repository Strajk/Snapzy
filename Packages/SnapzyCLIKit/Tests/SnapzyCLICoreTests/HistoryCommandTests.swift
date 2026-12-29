//
//  HistoryCommandTests.swift
//  SnapzyCLICoreTests
//
//  `snapzy history latest|list`: parsing, --since, output and the
//  nothing-found hints.
//

import ArgumentParser
@testable import SnapzyCLICore
@testable import SnapzyCLIProtocol
import XCTest

final class HistoryCommandTests: XCTestCase {
  private let utc = TimeZone(identifier: "UTC")!

  private func parse<Command: ParsableCommand>(_: Command.Type, _ arguments: [String]) throws -> Command {
    let command = try SnapzyCommand.parseAsRoot(arguments)
    return try XCTUnwrap(command as? Command, "parsed \(Swift.type(of: command))")
  }

  private func assertUsageError(_ arguments: [String], file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertThrowsError(try SnapzyCommand.parseAsRoot(arguments), file: file, line: line) { error in
      XCTAssertEqual(SnapzyCommand.exitCode(for: error), .validationFailure, file: file, line: line)
    }
  }

  private func item(_ path: String, type: String = "screenshot", missing: Bool = false) -> CLIHistoryItem {
    CLIHistoryItem(path: path, type: type, capturedAt: "2026-11-23T09:15:00Z",
                   width: 1512, height: 982, bytes: 340_000, missing: missing)
  }

  // MARK: - Parsing

  func testDefaults() throws {
    let latest = try parse(HistoryCommand.Latest.self, ["history", "latest"])
    XCTAssertEqual(latest.filters.params(limit: latest.limit), HistoryListParams(limit: 1))
    XCTAssertFalse(latest.path)

    let list = try parse(HistoryCommand.List.self, ["history", "list"])
    XCTAssertEqual(list.filters.params(limit: list.limit), HistoryListParams(limit: 20))
  }

  func testFilters() throws {
    let command = try parse(
      HistoryCommand.Latest.self,
      ["history", "latest", "-n", "3", "--type", "video", "--since", "2h", "--match", "demo", "--all", "--path"]
    )
    let now = Date(timeIntervalSince1970: 10000)

    XCTAssertTrue(command.path)
    XCTAssertEqual(
      command.filters.params(limit: command.limit, now: now),
      HistoryListParams(type: .video, limit: 3, since: 2800, match: "demo", includeMissing: true)
    )
    XCTAssertEqual(try parse(HistoryCommand.List.self, ["history", "list", "--limit", "500"]).limit, 500)
  }

  func testRejectsBadArguments() {
    assertUsageError(["history", "latest", "--type", "photo"])
    assertUsageError(["history", "latest", "-n", "0"])
    assertUsageError(["history", "list", "--limit", "501"])
    assertUsageError(["history", "list", "--since", "yesterday"])
    assertUsageError(["history", "list", "--match", ""])
    assertUsageError(["history", "latest", "--path", "--json"])
    assertUsageError(["history", "list", "--path"])
  }

  // MARK: - Since

  func testSince_ages() {
    XCTAssertEqual(HistorySince(argument: "45s"), .ago(45))
    XCTAssertEqual(HistorySince(argument: "10m"), .ago(600))
    XCTAssertEqual(HistorySince(argument: "2h"), .ago(7200))
    XCTAssertEqual(HistorySince(argument: "1.5h"), .ago(5400))
    XCTAssertEqual(HistorySince(argument: "3d"), .ago(259_200))
    XCTAssertEqual(HistorySince(argument: "1w"), .ago(604_800))
  }

  func testSince_dates() throws {
    let prague = try XCTUnwrap(TimeZone(identifier: "Europe/Prague"))
    func seconds(_ text: String, _ zone: TimeZone) -> Double? {
      guard case .at(let date) = HistorySince(argument: text, timeZone: zone) else { return nil }
      return date.timeIntervalSince1970
    }

    // 2026-11-23T09:15:00Z
    let expected = 1_795_425_300.0
    XCTAssertEqual(seconds("2026-11-23T09:15", utc), expected)
    XCTAssertEqual(seconds("2026-11-23 09:15:00", utc), expected)
    XCTAssertEqual(seconds("2026-11-23T10:15", prague), expected, "local time without a zone")
    XCTAssertEqual(seconds("2026-11-23T09:15:00Z", prague), expected)
    XCTAssertEqual(seconds("2026-11-23T10:15:00+01:00", utc), expected)
    XCTAssertEqual(seconds("2026-11-23T09:15:00.000Z", utc), expected)
    XCTAssertEqual(seconds("2026-11-23", prague), expected - 10 * 3600 - 15 * 60, "local midnight")
  }

  func testSince_errorSaysWhatIsAccepted() {
    XCTAssertThrowsError(try SnapzyCommand.parseAsRoot(["history", "list", "--since", "tomorrow"])) { error in
      XCTAssertTrue(SnapzyCommand.message(for: error).contains("10m, 2h or 3d"), SnapzyCommand.message(for: error))
    }
  }

  func testSince_rejectsNonsense() {
    for text in ["", "m", "10", "0m", "-5m", "10 m", "1e9d", "infd", "nand", "10y", "2026-13-01", "2026-02-30",
                 "26-1-2", "2026-11-23T25:00", "99999999999d"] {
      XCTAssertNil(HistorySince(argument: text, timeZone: utc), text)
    }
  }

  // MARK: - Output

  func testPathOutputIsBare() {
    let list = CLIHistoryList(captures: [item("/tmp/My Shot.png"), item("/tmp/b.png")])
    XCTAssertEqual(HistoryCommand.pathLines(list), "/tmp/My Shot.png\n/tmp/b.png\n")
  }

  func testHumanOutput() {
    let video = CLIHistoryItem(path: "/tmp/b.mov", type: "video", capturedAt: "2026-11-23T09:00:00Z",
                               durationSeconds: 65, bytes: 2_000_000, missing: true)
    XCTAssertEqual(
      CLIHistoryList(captures: [item("/tmp/a.png"), video]).humanDescription(timeZone: utc),
      """
      /tmp/a.png  screenshot  1512x982  340 KB  2026-11-23 09:15
      /tmp/b.mov  video  1m 5s  2 MB  2026-11-23 09:00  missing
      """
    )
    XCTAssertEqual(CLIHistoryList(captures: []).humanDescription, "No captures.")
  }

  func testNothingFound() {
    let empty = HistoryCommand.nothingFound(HistoryListParams(limit: 1))
    XCTAssertEqual(empty.code, .targetNotFound)
    XCTAssertEqual(empty.message, "No capture in History")
    XCTAssertTrue(empty.hint?.contains("--all") == true)

    let filtered = HistoryCommand.nothingFound(HistoryListParams(type: .gif, limit: 1, includeMissing: true))
    XCTAssertEqual(filtered.code, .targetNotFound)
    XCTAssertEqual(filtered.message, "No capture in History matches")
    XCTAssertFalse(filtered.hint?.contains("--all") == true)
  }
}
