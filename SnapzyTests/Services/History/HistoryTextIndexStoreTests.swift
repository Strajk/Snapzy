//
//  HistoryTextIndexStoreTests.swift
//  SnapzyTests
//
//  The on-disk index: lifecycle, privacy of deleted text, damaged files, and searching it.
//

import XCTest
@testable import Snapzy

@MainActor
final class HistoryTextIndexStoreTests: XCTestCase {
  private var directory: URL!
  private var store: HistoryTextIndexStore!
  private let signature = HistoryFileSignature(size: 10, modifiedAt: 1234.567891)

  override func setUp() {
    super.setUp()
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_HistoryTextIndex_\(UUID().uuidString)", isDirectory: true)
    store = HistoryTextIndexStore(directory: directory)
    store.activate()
  }

  override func tearDown() async throws {
    store.destroy()
    await store.flush()
    try await super.tearDown()
  }

  func testSavedTextSurvivesReopening() async {
    let id = UUID()
    store.save(id: id, signature: signature, text: "Přehled faktur")
    await store.flush()

    let reopened = HistoryTextIndexStore(directory: directory)
    reopened.activate()
    let states = await reopened.states()
    XCTAssertEqual(states, [id: .init(signature: signature, isComplete: true, attempts: 0)])
    XCTAssertEqual(reopened.recordIDs(containing: ["prehled", "xyz"]), ["prehled": [id], "xyz": []])
  }

  func testAttemptsCountPerSignatureAndResetOnSuccess() async {
    let id = UUID()
    store.beginAttempt(id: id, signature: signature)
    store.beginAttempt(id: id, signature: signature)
    var state = await store.states()[id]
    XCTAssertEqual(state, .init(signature: signature, isComplete: false, attempts: 2))

    let changed = HistoryFileSignature(size: 11, modifiedAt: 1234)
    store.beginAttempt(id: id, signature: changed)
    state = await store.states()[id]
    XCTAssertEqual(state?.attempts, 1)

    store.save(id: id, signature: changed, text: "")
    state = await store.states()[id]
    XCTAssertEqual(state, .init(signature: changed, isComplete: true, attempts: 0))
  }

  func testStartingAnAttemptDropsTheOldText() {
    let id = UUID()
    store.save(id: id, signature: signature, text: "secret")
    store.beginAttempt(id: id, signature: HistoryFileSignature(size: 11, modifiedAt: 1))
    XCTAssertEqual(store.recordIDs(containing: ["secret"]), ["secret": []])
  }

  func testRemovedTextIsNotLeftInTheFile() async throws {
    let kept = UUID()
    let removed = UUID()
    store.save(id: kept, signature: signature, text: "harmless words")
    store.save(id: removed, signature: signature, text: "topsecretpassphrase")
    await store.flush()
    XCTAssertNotNil(try Data(contentsOf: store.databaseURL).range(of: Data("topsecretpassphrase".utf8)))

    store.removeAll(except: [kept])
    await store.flush()
    let states = await store.states()
    XCTAssertEqual(Set(states.keys), [kept])
    for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
      XCTAssertNil(try Data(contentsOf: file).range(of: Data("topsecretpassphrase".utf8)), file.lastPathComponent)
    }
  }

  func testDestroyDeletesTheFilesAndIgnoresLateSaves() async {
    store.save(id: UUID(), signature: signature, text: "secret")
    await store.flush()
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))

    store.destroy()
    store.save(id: UUID(), signature: signature, text: "late result")
    await store.flush()
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    XCTAssertEqual(store.recordIDs(containing: ["secret"]), [:])

    store.activate()
    let states = await store.states()
    XCTAssertTrue(states.isEmpty)
  }

  func testDamagedFileIsRebuilt() async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(repeating: 0x41, count: 8192).write(to: store.databaseURL)

    let id = UUID()
    store.save(id: id, signature: signature, text: "after repair")
    XCTAssertEqual(store.recordIDs(containing: ["repair"]), ["repair": [id]])
  }

  func testFolderIsPrivateAndNotBackedUp() async throws {
    store.save(id: UUID(), signature: signature, text: "x")
    await store.flush()
    let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
    XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    // A fresh URL: `directory` caches resource values.
    let values = try URL(fileURLWithPath: directory.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(values.isExcludedFromBackup, true)
  }

  // MARK: - Search

  func testSearchMatchesNameOrTextWithWordsInAnyOrder() {
    let byName = makeRecord("Invoice March.png")
    let byText = makeRecord("Snapzy_1.png")
    let mixed = makeRecord("March_2.png")
    let neither = makeRecord("Snapzy_3.png")
    store.save(id: byText.id, signature: signature, text: "MARCH\nyour invoice is ready")
    store.save(id: mixed.id, signature: signature, text: "Invoice total")
    store.save(id: neither.id, signature: signature, text: "March only")

    let result = search("invoice march", in: [byName, byText, mixed, neither])
    XCTAssertEqual(result.records.map(\.id), [byName.id, byText.id, mixed.id])
    XCTAssertEqual(Set(result.snippets.keys), [byText.id, mixed.id])
  }

  func testSearchTreatsSpecialCharactersLiterally() {
    let record = makeRecord("a.png")
    store.save(id: record.id, signature: signature, text: "50% off 'sale' * x_y")
    for query in ["50%", "'sale'", "*", "x_y"] {
      XCTAssertEqual(search(query, in: [record]).records.count, 1, query)
    }
    for query in ["5%f", "xzy", "\"", "sale*"] {
      XCTAssertTrue(search(query, in: [record]).records.isEmpty, query)
    }
  }

  func testEmptySearchReturnsEverythingWithoutSnippets() {
    let records = [makeRecord("a.png"), makeRecord("b.png")]
    let result = search("  ", in: records)
    XCTAssertEqual(result.records, records)
    XCTAssertTrue(result.snippets.isEmpty)
  }

  func testFilenameSearchWorksWithoutAnIndex() {
    store.destroy()
    let record = makeRecord("Résumé.png")
    XCTAssertEqual(search("resume", in: [record]).records, [record])
  }

  func testSearchStaysFastWithALargeIndex() async {
    let filler = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 90)
    let records = (0..<2000).map { makeRecord("Snapzy_\($0).png") }
    for (index, record) in records.enumerated() {
      store.save(id: record.id, signature: signature, text: filler + "row\(index)")
    }
    await store.flush()

    let start = Date()
    XCTAssertEqual(search("row1999 fox", in: records).records.count, 1)
    let rare = Date().timeIntervalSince(start)
    XCTAssertEqual(search("lazy", in: records).snippets.count, 2000)
    let common = Date().timeIntervalSince(start) - rare
    print("history text search over 8 MB: rare \(rare) s, every record \(common) s")
    XCTAssertLessThan(rare, 1)
    XCTAssertLessThan(common, 3)
  }

  private func search(_ text: String, in records: [CaptureHistoryRecord]) -> HistoryTextSearch.Result {
    HistoryTextSearch.run(HistoryTextQuery(text), in: records, index: store)
  }

  private func makeRecord(_ name: String) -> CaptureHistoryRecord {
    CaptureHistoryRecord(
      id: UUID(), filePath: "/tmp/\(name)", fileName: name, captureType: .screenshot,
      fileSize: 1, capturedAt: Date(), isDeleted: false
    )
  }
}
