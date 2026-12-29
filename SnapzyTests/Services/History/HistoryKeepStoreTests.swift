//
//  HistoryKeepStoreTests.swift
//  SnapzyTests
//

import XCTest
@testable import Snapzy

@MainActor
final class HistoryKeepStoreTests: XCTestCase {
  private var directory: URL!
  private var fileURL: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_KeepStore_\(UUID().uuidString)", isDirectory: true)
    fileURL = directory.appendingPathComponent("KeptCaptures.json")
  }

  override func tearDown() {
    try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL.path)
    try? FileManager.default.removeItem(at: directory)
  }

  func testMissingFileMeansNothingIsKept() {
    let store = HistoryKeepStore(fileURL: fileURL)
    XCTAssertTrue(store.isListReadable)
    XCTAssertEqual(store.keptFilePathsByID(), [:])
  }

  func testKeepAndStopKeepingSurviveARelaunch() {
    let first = makeKeptRecord("/tmp/a.png"), second = makeKeptRecord("/tmp/b.png")
    XCTAssertTrue(HistoryKeepStore(fileURL: fileURL).setKept(true, for: [first, second]))

    let relaunched = HistoryKeepStore(fileURL: fileURL)
    XCTAssertEqual(relaunched.keptIDs, [first.id, second.id])
    XCTAssertEqual(relaunched.keepsFile(atPath: "/tmp/../tmp/a.png"), true)
    XCTAssertTrue(relaunched.setKept(false, for: [first]))

    XCTAssertEqual(HistoryKeepStore(fileURL: fileURL).keptIDs, [second.id])
  }

  func testUnreadableContentsAreNeverReportedAsEmptyOrOverwritten() throws {
    let badContents = [
      "", "not json", #"{"version":1}"#, #"{"version":2,"captures":[]}"#,
      #"{"version":1,"captures":[{"id":"not-a-uuid","filePath":"/tmp/a.png"}]}"#,
    ]
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for contents in badContents {
      try Data(contents.utf8).write(to: fileURL)
      let store = HistoryKeepStore(fileURL: fileURL)

      XCTAssertFalse(store.isListReadable, contents)
      XCTAssertNil(store.keptFilePathsByID(), contents)
      XCTAssertNil(store.keepsFile(atPath: "/tmp/a.png"), contents)
      XCTAssertFalse(store.setKept(true, for: [makeKeptRecord("/tmp/b.png")]), contents)
      store.forget([UUID()])
      XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), contents)
    }
  }

  func testPermissionErrorIsUnreadableAndRecoversWithoutARelaunch() throws {
    let record = makeKeptRecord("/tmp/a.png")
    XCTAssertTrue(HistoryKeepStore(fileURL: fileURL).setKept(true, for: [record]))
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fileURL.path)

    let store = HistoryKeepStore(fileURL: fileURL)
    XCTAssertNil(store.keptFilePathsByID())

    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL.path)
    XCTAssertEqual(store.keptFilePathsByID(), [record.id: record.filePath])
  }

  func testFailedSaveKeepsThePreviousState() throws {
    // A plain file where the folder should be makes every save fail.
    try Data().write(to: directory)
    let store = HistoryKeepStore(fileURL: fileURL)
    XCTAssertFalse(store.setKept(true, for: [makeKeptRecord("/tmp/a.png")]))
    XCTAssertTrue(store.keptIDs.isEmpty)
  }

  func testStartNewListSetsTheUnreadableFileAside() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("broken".utf8).write(to: fileURL)
    let store = HistoryKeepStore(fileURL: fileURL)

    XCTAssertTrue(store.startNewList())
    XCTAssertEqual(store.keptFilePathsByID(), [:])
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertEqual(names.count, 1)
    XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(names[0]), encoding: .utf8), "broken")
  }
}

func makeKeptRecord(
  _ path: String,
  type: CaptureHistoryType = .screenshot,
  daysOld: Double = 0
) -> CaptureHistoryRecord {
  CaptureHistoryRecord(
    id: UUID(), filePath: path, fileName: (path as NSString).lastPathComponent, captureType: type,
    fileSize: 1, capturedAt: Date(timeIntervalSinceNow: -86_400 * daysOld), width: 10, height: 10,
    duration: nil, thumbnailPath: nil, isDeleted: false
  )
}
