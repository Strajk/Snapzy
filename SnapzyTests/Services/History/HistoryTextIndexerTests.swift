//
//  HistoryTextIndexerTests.swift
//  SnapzyTests
//
//  Which screenshots get read, when, and what removes their text again.
//

import AppKit
import Combine
import XCTest
@testable import Snapzy

@MainActor
final class HistoryTextIndexerTests: XCTestCase {
  private var folder: URL!
  private var defaults: UserDefaults!
  private var suiteName: String!
  private var store: HistoryTextIndexStore!
  private var records: CurrentValueSubject<[CaptureHistoryRecord], Never>!
  private var databaseIsReadable = true
  private var isBusy = false
  private var readFiles: [String] = []
  private var onRecognize: (URL) async throws -> String = { try String(contentsOf: $0, encoding: .utf8) }

  override func setUp() {
    super.setUp()
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_HistoryTextIndexer_\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    suiteName = "SnapzyTests.HistoryTextIndexer.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)
    store = makeStore()
    records = CurrentValueSubject([])
  }

  override func tearDown() async throws {
    defaults.set(false, forKey: PreferencesKeys.historyTextSearchEnabled)
    defaults.removePersistentDomain(forName: suiteName)
    store.destroy()
    await store.flush()
    try? FileManager.default.removeItem(at: folder)
    try await super.tearDown()
  }

  func testReadsScreenshotsNewestFirstAndSkipsVideos() async throws {
    let old = try makeRecord("old", age: 100)
    let new = try makeRecord("new", age: 1)
    let video = try makeRecord("clip", age: 0, type: .video)
    records.value = [video, new, old]
    let indexer = startIndexer()

    try await waitUntil { indexer.status == .upToDate(count: 2) }
    XCTAssertEqual(readFiles, ["new", "old"])
    XCTAssertEqual(found("new"), [new.id])
    XCTAssertEqual(found("clip"), [])
  }

  func testRelaunchReadsOnlyWhatIsMissing() async throws {
    let first = try makeRecord("first", age: 2)
    records.value = [first]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }

    readFiles = []
    store = makeStore()
    records = CurrentValueSubject([try makeRecord("second", age: 1), first])
    let relaunched = startIndexer()
    try await waitUntil { relaunched.status == .upToDate(count: 2) }
    XCTAssertEqual(readFiles, ["second"])
  }

  func testNewCaptureGoesBeforeTheRemainingBackfill() async throws {
    let backfill = try (0..<4).map { try makeRecord("old\($0)", age: 100 + Double($0)) }
    let new = try makeRecord("new", age: 0)
    records.value = backfill
    onRecognize = { [unowned self] url in
      if url.lastPathComponent == "old0" { records.value = [new] + backfill }
      return url.lastPathComponent
    }
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 5) }
    XCTAssertEqual(readFiles, ["old0", "new", "old1", "old2", "old3"])
  }

  func testRenamedFileKeepsItsText() async throws {
    var record = try makeRecord("before", age: 1)
    records.value = [record]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }

    let renamed = folder.appendingPathComponent("after")
    try FileManager.default.moveItem(at: record.fileURL, to: renamed)
    record.filePath = renamed.path
    record.fileName = "after"
    records.value = [record]
    try await settle()
    XCTAssertEqual(readFiles, ["before"])
    XCTAssertEqual(found("before"), [record.id])
  }

  func testChangedFileIsReadAgain() async throws {
    let record = try makeRecord("note", age: 1)
    records.value = [record]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }

    try "edited version".write(to: record.fileURL, atomically: true, encoding: .utf8)
    NotificationCenter.default.post(name: .captureHistoryFileDidChange, object: nil)
    try await waitUntil { [self] in found("edited") == [record.id] }
    XCTAssertEqual(found("note"), [])
  }

  func testFileEditedWhileReadIsNotStoredWithTheOldText() async throws {
    let record = try makeRecord("draft", age: 1)
    records.value = [record]
    var isFirst = true
    onRecognize = { url in
      let text = try String(contentsOf: url, encoding: .utf8)
      if isFirst { try "final version".write(to: url, atomically: true, encoding: .utf8) }
      isFirst = false
      return text
    }
    _ = startIndexer()
    try await waitUntil { [self] in found("final") == [record.id] }
    XCTAssertEqual(found("draft"), [])
  }

  func testDeletedRecordLosesItsText() async throws {
    let kept = try makeRecord("kept", age: 1)
    let deleted = try makeRecord("deleted", age: 2)
    records.value = [kept, deleted]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 2) }

    records.value = [kept]
    await store.flush()
    let ids = await Set(store.states().keys)
    XCTAssertEqual(ids, [kept.id])
  }

  func testRecordDeletedWhileItIsReadLeavesNoText() async throws {
    let record = try makeRecord("gone", age: 1)
    let other = try makeRecord("other", age: 2)
    records.value = [record, other]
    onRecognize = { [unowned self] url in
      if url.lastPathComponent == "gone" { records.value = [other] }
      return url.lastPathComponent
    }
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }
    let ids = await Set(store.states().keys)
    XCTAssertEqual(ids, [other.id])
  }

  func testClearedHistoryEmptiesTheIndexButAnUnreadableDatabaseDoesNot() async throws {
    let record = try makeRecord("text", age: 1)
    records.value = [record]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }

    databaseIsReadable = false
    records.value = []
    await store.flush()
    XCTAssertEqual(found("text"), [record.id])

    databaseIsReadable = true
    records.value = []
    await store.flush()
    let states = await store.states()
    XCTAssertTrue(states.isEmpty)
  }

  func testTurningOffDeletesTheIndexAndOnRebuildsIt() async throws {
    let record = try makeRecord("text", age: 1)
    records.value = [record]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }

    defaults.set(false, forKey: PreferencesKeys.historyTextSearchEnabled)
    try await waitUntil { indexer.status == .off }
    await store.flush()
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.databaseURL.deletingLastPathComponent().path))

    defaults.set(true, forKey: PreferencesKeys.historyTextSearchEnabled)
    try await waitUntil { indexer.status == .upToDate(count: 1) }
    XCTAssertEqual(found("text"), [record.id])
  }

  func testTurningOffWhileReadingStoresNothing() async throws {
    records.value = [try makeRecord("slow", age: 1)]
    onRecognize = { [unowned self] _ in
      defaults.set(false, forKey: PreferencesKeys.historyTextSearchEnabled)
      try? await Task.sleep(nanoseconds: 100_000_000)
      return "slow"
    }
    let indexer = startIndexer()
    try await waitUntil { [self] in !readFiles.isEmpty && indexer.status == .off }
    try await settle()
    await store.flush()
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.databaseURL.path))
  }

  func testStartingTurnedOffDeletesALeftoverIndex() async throws {
    store.activate()
    store.save(id: UUID(), signature: .init(size: 1, modifiedAt: 1), text: "leftover")
    await store.flush()
    defaults.set(false, forKey: PreferencesKeys.historyTextSearchEnabled)
    store = makeStore()
    _ = startIndexer()
    await store.flush()
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.databaseURL.path))
  }

  func testWaitsWhileCapturing() async throws {
    isBusy = true
    records.value = [try makeRecord("text", age: 1)]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .indexing(done: 0, total: 1) }
    try await settle()
    XCTAssertEqual(readFiles, [])

    isBusy = false
    try await waitUntil { indexer.status == .upToDate(count: 1) }
  }

  func testUnreadableFileIsGivenUpAfterThreeAttempts() async throws {
    let record = try makeRecord("broken", age: 1)
    records.value = [record]
    onRecognize = { _ in throw OCRError.imageConversionFailed }
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 0) }
    for _ in 0..<6 {
      try await settle()
      records.value = [record]
    }
    try await settle()
    XCTAssertEqual(readFiles.count, HistoryTextIndexer.maxAttempts)
  }

  func testUnavailableEngineDoesNotUseUpAttempts() async throws {
    let record = try makeRecord("text", age: 1)
    records.value = [record]
    onRecognize = { [unowned self] _ in
      if readFiles.count <= HistoryTextIndexer.maxAttempts + 1 {
        throw OCRError.engineUnavailable(NSError(domain: "test", code: 13))
      }
      return "text"
    }
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }
    XCTAssertEqual(found("text"), [record.id])
  }

  func testMissingFileIsSkippedAndKeepsEarlierText() async throws {
    let missing = try makeRecord("never", age: 1)
    try FileManager.default.removeItem(at: missing.fileURL)
    let unmounted = try makeRecord("unmounted", age: 2)
    records.value = [missing, unmounted]
    let indexer = startIndexer()
    try await waitUntil { indexer.status == .upToDate(count: 1) }

    try FileManager.default.removeItem(at: unmounted.fileURL)
    records.value = [missing, unmounted]
    try await settle()
    XCTAssertEqual(readFiles, ["unmounted"])
    XCTAssertEqual(found("unmounted"), [unmounted.id])
  }

  // MARK: - Large images

  func testLargeImagesAreCutIntoOverlappingTiles() {
    let side = HistoryTextImage.maxTileSide
    XCTAssertEqual(HistoryTextImage.tiles(width: side, height: 900), [CGRect(x: 0, y: 0, width: side, height: 900)])
    XCTAssertEqual(HistoryTextImage.tiles(width: 6016, height: 3384).count, 32)

    for height in [side + 1, 3000, 20000, 60001] {
      let tiles = HistoryTextImage.tiles(width: 1600, height: height)
      XCTAssertEqual(tiles.first?.minY, 0)
      XCTAssertEqual(tiles.last?.maxY, CGFloat(height))
      XCTAssertTrue(tiles.allSatisfy { $0.height <= CGFloat(side) && $0.height > CGFloat(side) / 2 }, "\(height)")
      for (upper, lower) in zip(tiles, tiles.dropFirst()) {
        XCTAssertGreaterThanOrEqual(upper.maxY - lower.minY, CGFloat(HistoryTextImage.tileOverlap))
      }
    }
  }

  func testDecodedSizeIsBounded() {
    XCTAssertEqual(HistoryTextImage.decodedLongSide(width: 2400, height: 1600), 2400)
    let side = HistoryTextImage.decodedLongSide(width: 4000, height: 100_000)
    XCTAssertLessThanOrEqual(side * side * 4000 / 100_000, HistoryTextImage.maxDecodedPixels)
    XCTAssertGreaterThan(side, 30_000)
  }

  // MARK: - Built-in recognition

  func testRecognizesTextWithTheBuiltInEngineEvenWhenACustomOneIsSelected() async throws {
    let key = PreferencesKeys.ocrSelectedModel
    let previous = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.set("custom:\(UUID().uuidString)", forKey: key)
    defer { UserDefaults.standard.set(previous, forKey: key) }

    let url = folder.appendingPathComponent("invoice.png")
    try writePNG(OCRTestImageRenderer.renderImage(text: "Invoice 2048"), to: url)
    let text = try await HistoryTextRecognizer.text(in: url) {}
    XCTAssertTrue(HistoryTextQuery.fold(text).contains("invoice"), text)
    // Resolving the selection would have replaced the missing endpoint with the built-in one.
    XCTAssertTrue(UserDefaults.standard.string(forKey: key)?.hasPrefix("custom:") == true)
  }

  /// Vision alone finds none of this text: it scales a tall image down first.
  func testReadsSmallTextInALongScrollingCapture() async throws {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 1600, height: 8000, bitsPerComponent: 8, bytesPerRow: 0,
      space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: 1600, height: 8000))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    for line in 0..<100 {
      ("Entry \(1000 + line) processed" as NSString).draw(
        at: NSPoint(x: 40, y: 7930 - line * 78),
        withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black]
      )
    }
    NSGraphicsContext.restoreGraphicsState()
    let url = folder.appendingPathComponent("scroll.png")
    try writePNG(try XCTUnwrap(context.makeImage()), to: url)

    let text = try await HistoryTextRecognizer.text(in: url) {}
    let found = (0..<100).filter { text.contains("\(1000 + $0)") }.count
    XCTAssertGreaterThanOrEqual(found, 95)
  }

  /// Every line crosses the seam between two tiles, each at another letter.
  func testLinesCrossingATileSeamAreReadWhole() async throws {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 1600, height: 1500, bitsPerComponent: 8, bytesPerRow: 0,
      space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1500))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let line = "The quarterly statement lists several unpaid invoices for the northern warehouse this month"
    for row in 0..<20 {
      (line as NSString).draw(
        at: NSPoint(x: 60 + row * 9, y: 1420 - row * 72),
        withAttributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black]
      )
    }
    NSGraphicsContext.restoreGraphicsState()
    let url = folder.appendingPathComponent("seams.png")
    try writePNG(try XCTUnwrap(context.makeImage()), to: url)

    let text = try await HistoryTextRecognizer.text(in: url) {}
    XCTAssertEqual(text.components(separatedBy: "\n"), Array(repeating: line, count: 20))
  }

  func testDamagedImageThrows() async {
    let url = folder.appendingPathComponent("broken.png")
    try? Data("not an image".utf8).write(to: url)
    do {
      _ = try await HistoryTextRecognizer.text(in: url) {}
      XCTFail("expected an error")
    } catch {}
  }

  // MARK: - Helpers

  private func makeStore() -> HistoryTextIndexStore {
    HistoryTextIndexStore(directory: folder.appendingPathComponent("index", isDirectory: true))
  }

  private func startIndexer() -> HistoryTextIndexer {
    let indexer = HistoryTextIndexer(
      store: store,
      records: records.eraseToAnyPublisher(),
      fetchRecords: { [unowned self] in databaseIsReadable ? records.value : nil },
      recognize: { [unowned self] url, _ in
        readFiles.append(url.lastPathComponent)
        return try await onRecognize(url)
      },
      userDefaults: defaults,
      timing: .init(launchDelay: 0, settleDelay: 0.02, pauseBetweenItems: 0, busyPollInterval: 0.02, engineRetryDelay: 0.02)
    )
    indexer.start { [unowned self] in isBusy }
    addTeardownBlock { _ = indexer }
    return indexer
  }

  private func found(_ term: String) -> Set<UUID> {
    store.recordIDs(containing: [term])[term] ?? []
  }

  private func makeRecord(_ name: String, age: TimeInterval, type: CaptureHistoryType = .screenshot) throws -> CaptureHistoryRecord {
    let url = folder.appendingPathComponent(name)
    try name.write(to: url, atomically: true, encoding: .utf8)
    return CaptureHistoryRecord(
      id: UUID(), filePath: url.path, fileName: name, captureType: type,
      fileSize: 1, capturedAt: Date(timeIntervalSinceNow: -age), isDeleted: false
    )
  }

  private func writePNG(_ image: CGImage, to url: URL) throws {
    try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: url)
  }

  private func settle() async throws {
    try await Task.sleep(nanoseconds: 150_000_000)
  }

  private func waitUntil(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    for _ in 0..<500 {
      if condition() { return }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("timed out", file: file, line: line)
  }
}
