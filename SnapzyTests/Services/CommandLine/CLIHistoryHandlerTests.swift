//
//  CLIHistoryHandlerTests.swift
//  SnapzyTests
//
//  `history.list`: filters, ordering, missing files, what is exposed, and the
//  difference between History off, empty and unreadable.
//

import GRDB
@testable import Snapzy
import SnapzyCLIProtocol
import XCTest

@MainActor
final class CLIHistoryHandlerTests: XCTestCase {
  private var directory: URL!
  private var defaults: UserDefaults!
  private let base = Date(timeIntervalSince1970: 1_795_425_300)

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_CLIHistory_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defaults = UserDefaultsFactory.make()
    defaults.set(true, forKey: PreferencesKeys.historyEnabled)
    CaptureHistoryStore.shared.userDefaults = defaults
    CaptureHistoryStore.shared.removeAll()
  }

  override func tearDownWithError() throws {
    CaptureHistoryStore.shared.removeAll()
    CaptureHistoryStore.shared.userDefaults = .standard
    try? FileManager.default.removeItem(at: directory)
  }

  /// `minutesAgo` orders the rows; `bytes: nil` leaves the file missing.
  @discardableResult
  private func add(
    _ name: String,
    _ type: CaptureHistoryType = .screenshot,
    minutesAgo: Double,
    bytes: Int? = 3,
    duration: Double? = nil
  ) throws -> String {
    let url = directory.appendingPathComponent(name)
    if let bytes { try Data(count: bytes).write(to: url) }
    CaptureHistoryStore.shared.add(CaptureHistoryRecord(
      id: UUID(), filePath: url.path, fileName: name, captureType: type, fileSize: 77,
      capturedAt: base.addingTimeInterval(-minutesAgo * 60), width: 20, height: 10, duration: duration,
      thumbnailPath: "/private/thumb.png", isDeleted: false, projectPath: "/private/secret.snapzy"
    ))
    return url.path
  }

  private func list(_ params: HistoryListParams) async throws -> [CLIHistoryItem] {
    try await CLIHistoryListHandler()
      .handle(params, context: CLIRequestContext(connectionID: UUID(), peerPID: nil)).captures
  }

  private func names(_ params: HistoryListParams) async throws -> [String] {
    try await list(params).map { ($0.path as NSString).lastPathComponent }
  }

  private func assertError(_ code: CLIErrorCode, _ body: () async throws -> Void,
                           line: UInt = #line) async -> CLIError? {
    do {
      try await body()
      XCTFail("expected \(code)", line: line)
      return nil
    } catch {
      let error = error as? CLIError
      XCTAssertEqual(error?.code, code, line: line)
      return error
    }
  }

  func testNewestFirstWithLimit() async throws {
    try add("old.png", minutesAgo: 30)
    try add("new.png", minutesAgo: 1)
    try add("middle.png", minutesAgo: 10)

    let all = try await names(HistoryListParams(limit: 20))
    let latest = try await names(HistoryListParams(limit: 1))

    XCTAssertEqual(all, ["new.png", "middle.png", "old.png"])
    XCTAssertEqual(latest, ["new.png"])
  }

  func testFilters() async throws {
    try add("Résumé page.png", minutesAgo: 1)
    try add("demo.mov", .video, minutesAgo: 2, duration: 4)
    try add("demo.gif", .gif, minutesAgo: 120)

    let videos = try await names(HistoryListParams(type: .video, limit: 9))
    let recent = try await names(HistoryListParams(limit: 9, since: base.addingTimeInterval(-3600).timeIntervalSince1970))
    let demos = try await names(HistoryListParams(limit: 9, match: "DEMO"))
    let accents = try await names(HistoryListParams(limit: 9, match: "resume"))
    let folder = try await names(HistoryListParams(limit: 9, match: "SnapzyTests_CLIHistory"))
    let wildcard = try await names(HistoryListParams(limit: 9, match: "%"))

    XCTAssertEqual(videos, ["demo.mov"])
    XCTAssertEqual(recent, ["Résumé page.png", "demo.mov"])
    XCTAssertEqual(demos, ["demo.mov", "demo.gif"])
    XCTAssertEqual(accents, ["Résumé page.png"])
    XCTAssertEqual(folder, [], "matches the file name, not the folder")
    XCTAssertEqual(wildcard, [])
  }

  func testSinceIsInclusiveAndSurvivesExtremeValues() async throws {
    try add("a.png", minutesAgo: 0)

    let exact = try await names(HistoryListParams(limit: 9, since: base.timeIntervalSince1970))
    let ancient = try await names(HistoryListParams(limit: 9, since: -1e300))
    let distant = try await names(HistoryListParams(limit: 9, since: 1e300))

    XCTAssertEqual(exact, ["a.png"])
    XCTAssertEqual(ancient, ["a.png"])
    XCTAssertEqual(distant, [])
  }

  func testMissingFilesAreSkippedUnlessAskedFor() async throws {
    try add("gone.png", minutesAgo: 1, bytes: nil)
    try add("here.png", minutesAgo: 2)

    let latest = try await names(HistoryListParams(limit: 1))
    let all = try await list(HistoryListParams(limit: 9, includeMissing: true))

    XCTAssertEqual(latest, ["here.png"], "a missing file must not use up the limit")
    XCTAssertEqual(all.map { ($0.path as NSString).lastPathComponent }, ["gone.png", "here.png"], "\(all)")
    XCTAssertEqual(all.map(\.missing), [true, false])
    XCTAssertEqual(all.map(\.bytes), [77, 3], "recorded size when missing, current size otherwise")
  }

  func testAFolderAtThePathCountsAsMissing() async throws {
    let path = try add("folder.png", minutesAgo: 1, bytes: nil)
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)

    let found = try await list(HistoryListParams(limit: 1))
    XCTAssertEqual(found, [])
  }

  func testSameFileIsListedOnce() async throws {
    try add("shot.png", minutesAgo: 5)
    try add("shot.png", minutesAgo: 1)
    try add("other.png", minutesAgo: 3)

    let found = try await names(HistoryListParams(limit: 2))
    XCTAssertEqual(found, ["shot.png", "other.png"])
  }

  func testExposesOnlyTheDocumentedFields() async throws {
    let path = try add("clip.mov", .video, minutesAgo: 0, duration: 2.5)

    let found = try await list(HistoryListParams(limit: 1))
    let json = try String(decoding: CLIJSON.makeEncoder().encode(XCTUnwrap(found.first)), as: UTF8.self)

    XCTAssertEqual(
      json,
      #"{"bytes":3,"capturedAt":"2026-11-23T09:15:00Z","durationSeconds":2.5,"height":10,"missing":false,"#
        + #""path":"\#(path)","type":"video","width":20}"#
    )
  }

  func testRejectsLimitsOutsideTheRange() async {
    for limit in [0, -1, HistoryListParams.maxLimit + 1] {
      _ = await assertError(.invalidArguments) { _ = try await self.list(HistoryListParams(limit: limit)) }
    }
  }

  func testHistoryOffIsDisabledEvenWithRowsLeft() async throws {
    try add("a.png", minutesAgo: 1)
    defaults.set(false, forKey: PreferencesKeys.historyEnabled)

    let error = await assertError(.disabled) { _ = try await self.list(HistoryListParams(limit: 1)) }
    XCTAssertEqual(error?.message, "History is turned off in Snapzy")
  }

  func testEmptyHistoryIsNotAnError() async throws {
    let found = try await list(HistoryListParams(limit: 1))
    XCTAssertEqual(found, [])
  }

  func testUnreadableDatabaseIsUnavailable() async throws {
    // Opens, but has no history table: what a damaged or half-restored database looks like.
    let empty = try DatabaseQueue()
    for database in [nil, empty] as [(any DatabaseReader)?] {
      let error = await assertError(.appUnavailable) {
        _ = try await CLIHistorySource.list(HistoryListParams(limit: 1), isEnabled: true, database: database)
      }
      XCTAssertEqual(error?.message, "Snapzy could not read its History")
    }
  }

  func testDamagedRowsAreSkippedInsteadOfCrashing() async throws {
    try add("good.png", minutesAgo: 5)
    try add("bad.png", minutesAgo: 1)
    try await DatabaseManager.shared().dbPool.write { db in
      try db.execute(sql: """
      UPDATE captureHistoryRecord SET capturedAt = 'not a date', width = 'wide' WHERE fileName = 'bad.png'
      """)
    }

    let found = try await names(HistoryListParams(limit: 9))
    // `removeAll` decodes every row first, so it cannot clear a damaged one for the next test.
    try await DatabaseManager.shared().dbPool.write { db in
      try db.execute(sql: "DELETE FROM captureHistoryRecord")
    }
    XCTAssertEqual(found, ["good.png"])
  }
}
