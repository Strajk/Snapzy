//
//  HistoryKeepCleanupTests.swift
//  SnapzyTests
//
//  Every path that deletes captures on its own must spare kept ones, and delete nothing at all
//  when the kept list cannot be read. Each test also has an unkept capture that does go away.
//

import XCTest
@testable import Snapzy

@MainActor
final class HistoryKeepCleanupTests: XCTestCase {
  private let history = CaptureHistoryStore.shared
  private let keep = HistoryKeepStore.shared
  private let retention = CaptureHistoryRetentionService.shared
  private var defaults: UserDefaults!
  private var suiteName: String!
  private var directory: URL!
  private var annotations: AnnotationSessionStore!
  private var videoSessions: VideoEditorSessionStore!
  private var tempFiles: [URL] = []
  private let originalArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)

  override func setUpWithError() throws {
    suiteName = "SnapzyTests.HistoryKeepCleanup.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)
    defaults.set(true, forKey: PreferencesKeys.historyEnabled)
    defaults.set(7, forKey: PreferencesKeys.historyRetentionDays)
    defaults.set(0, forKey: PreferencesKeys.historyMaxCount)
    directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("SnapzyTests_KeepCleanup_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    annotations = AnnotationSessionStore(rootDirectory: directory.appendingPathComponent("Annotations"))
    videoSessions = VideoEditorSessionStore(rootDirectory: directory.appendingPathComponent("Videos"))
    history.userDefaults = defaults
    retention.userDefaults = defaults
    retention.annotationSessionStore = annotations
    retention.videoEditorSessionStore = videoSessions
    retention.thumbnailGenerator = HistoryThumbnailGenerator(
      thumbnailsDirectory: directory.appendingPathComponent("Thumbnails")
    )
    retention.referencedHistoryPathsProvider = nil
    resetKeptList()
    history.removeAll()
  }

  override func tearDown() {
    QuickAccessManager.shared.dismissAll()
    resetKeptList()
    history.removeAll()
    history.userDefaults = .standard
    retention.userDefaults = .standard
    retention.annotationSessionStore = .shared
    retention.videoEditorSessionStore = .shared
    retention.thumbnailGenerator = .shared
    UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
    UserDefaults.standard.setVolatileDomain(originalArguments, forName: UserDefaults.argumentDomain)
    UserDefaults.standard.removePersistentDomain(forName: suiteName)
    tempFiles.forEach { try? FileManager.default.removeItem(at: $0) }
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Retention

  func testAgeSweepSparesTheKeptRecordFileThumbnailAndSidecar() async throws {
    let kept = try addTempCapture(daysOld: 90), unkept = try addTempCapture(daysOld: 90)
    let thumbnails = try [kept, unkept].map(writeThumbnail)
    for record in [kept, unkept] { XCTAssertTrue(annotations.persist(sessionData, for: record.fileURL)) }
    XCTAssertTrue(keep.setKept(true, for: [kept]))

    await retention.sweep()

    XCTAssertEqual(history.fetchRecords()?.map(\.id), [kept.id])
    XCTAssertTrue(exists(kept.fileURL))
    XCTAssertFalse(exists(unkept.fileURL))
    XCTAssertTrue(exists(thumbnails[0]))
    XCTAssertFalse(exists(thumbnails[1]))
    XCTAssertNotNil(annotations.load(for: kept.fileURL))
    XCTAssertFalse(exists(sidecar("Annotations", unkept.fileURL)))
  }

  func testMaxCountIgnoresKeptRecords() async throws {
    defaults.set(0, forKey: PreferencesKeys.historyRetentionDays)
    defaults.set(2, forKey: PreferencesKeys.historyMaxCount)
    // Newest first: kept, 1, 2, 3, kept. Two unkept fit next to both kept ones.
    let records = try (0..<5).map { try addTempCapture(daysOld: Double($0)) }
    XCTAssertTrue(keep.setKept(true, for: [records[0], records[4]]))

    await retention.sweep()

    XCTAssertEqual(history.fetchRecords()?.map(\.id), [records[0], records[1], records[2], records[4]].map(\.id))
    XCTAssertFalse(exists(records[3].fileURL))
    for index in [0, 1, 2, 4] { XCTAssertTrue(exists(records[index].fileURL), "\(index)") }
  }

  func testStoreTrimFunctionsSpareKeptRecordsWhenCalledDirectly() {
    let kept = makeKeptRecord("/tmp/kept.png", daysOld: 90), old = makeKeptRecord("/tmp/old.png", daysOld: 80)
    let newer = makeKeptRecord("/tmp/newer.png", daysOld: 2), newest = makeKeptRecord("/tmp/newest.png", daysOld: 1)
    [kept, old, newer, newest].forEach(history.add)
    XCTAssertTrue(keep.setKept(true, for: [kept]))

    history.removeOlderThan(days: 30)
    XCTAssertEqual(history.fetchRecords()?.map(\.id), [newest.id, newer.id, kept.id])
    history.trimToMaxCount(1)
    XCTAssertEqual(history.fetchRecords()?.map(\.id), [newest.id, kept.id])
  }

  func testKeptSidecarsSurviveWhileTheSourceFileIsUnreachable() async throws {
    let image = try addCapture(directory.appendingPathComponent("disk.png"), daysOld: 1)
    let video = try addCapture(directory.appendingPathComponent("disk.mov"), type: .video, daysOld: 1)
    let snapshot = directory.appendingPathComponent("master.mov")
    try Data("master".utf8).write(to: snapshot)
    XCTAssertTrue(annotations.persist(sessionData, for: image.fileURL))
    XCTAssertTrue(videoSessions.persist(VideoEditorSessionData(sourceSnapshotURL: snapshot), for: video.fileURL))
    XCTAssertTrue(keep.setKept(true, for: [image, video]))
    try FileManager.default.removeItem(at: image.fileURL)
    try FileManager.default.removeItem(at: video.fileURL)

    await retention.sweep()
    XCTAssertTrue(exists(sidecar("Annotations", image.fileURL)))
    XCTAssertTrue(exists(sidecar("Videos", video.fileURL)))

    XCTAssertTrue(keep.setKept(false, for: [image, video]))
    await retention.sweep()
    XCTAssertFalse(exists(sidecar("Annotations", image.fileURL)))
    XCTAssertFalse(exists(sidecar("Videos", video.fileURL)))
  }

  func testCaptureIsCleanedUpAgainAfterStopKeeping() async throws {
    let record = try addTempCapture(daysOld: 90)
    XCTAssertTrue(keep.setKept(true, for: [record]))
    await retention.sweep()
    XCTAssertTrue(exists(record.fileURL))

    XCTAssertTrue(keep.setKept(false, for: [record]))
    await retention.sweep()
    XCTAssertFalse(exists(record.fileURL))
  }

  // MARK: - Launch and storage cleanup

  func testLaunchCleanupSparesAKeptFileEvenAfterTheDatabaseLostItsRow() throws {
    let kept = try writeCapture(directory.appendingPathComponent("Captures/kept.png"), daysOld: 90)
    let orphan = try writeCapture(directory.appendingPathComponent("Captures/orphan.png"), daysOld: 90)
    // Never added to History, like after a database reset.
    XCTAssertTrue(keep.setKept(true, for: [makeKeptRecord(kept.path)]))

    launchCleanup()

    XCTAssertTrue(exists(kept))
    XCTAssertFalse(exists(orphan))
  }

  func testLaunchCleanupFollowsARenamedKeptFile() throws {
    let record = try addCapture(directory.appendingPathComponent("Captures/old-name.png"), daysOld: 90)
    XCTAssertTrue(keep.setKept(true, for: [record]))
    let renamed = directory.appendingPathComponent("Captures/new-name.png")
    try FileManager.default.moveItem(at: record.fileURL, to: renamed)
    XCTAssertEqual(history.updateFilePath(from: record.filePath, to: renamed.path), 1)

    XCTAssertEqual(keep.keptFilePathsByID(), [record.id: renamed.path])
    launchCleanup()
    XCTAssertTrue(exists(renamed))
  }

  func testClearCacheSparesKeptFilesAndTheirFolders() async throws {
    let kept = try addCapture(directory.appendingPathComponent("Captures/Folder/kept.png"), daysOld: 1)
    let unkept = try addCapture(directory.appendingPathComponent("Captures/unkept.png"), daysOld: 1)
    XCTAssertTrue(keep.setKept(true, for: [kept]))

    try await storage.clearCache()

    XCTAssertTrue(exists(kept.fileURL))
    XCTAssertFalse(exists(unkept.fileURL))
    XCTAssertTrue(history.hasRecord(forFilePath: kept.filePath))
  }

  // MARK: - Quick Access

  func testDismissingAKeptCardWithHistoryTurnedOffLeavesItsFile() async throws {
    let kept = try addTempCapture(daysOld: 1), unkept = try addTempCapture(daysOld: 1)
    XCTAssertTrue(keep.setKept(true, for: [kept]))
    // Only in this process: suites run in parallel processes that share the persistent defaults.
    var arguments = originalArguments
    arguments[PreferencesKeys.historyEnabled] = false
    UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
    UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

    for record in [kept, unkept] {
      await QuickAccessManager.shared.addScreenshot(url: record.fileURL)
      let item = try XCTUnwrap(QuickAccessManager.shared.items.first { $0.url == record.fileURL })
      QuickAccessManager.shared.removeItem(id: item.id)
    }
    await waitUntilGone(unkept.fileURL)

    XCTAssertFalse(exists(unkept.fileURL))
    XCTAssertTrue(exists(kept.fileURL))
  }

  func testDeletingAKeptCardOnPurposeRemovesTheFile() async throws {
    let kept = try addTempCapture(daysOld: 1)
    XCTAssertTrue(keep.setKept(true, for: [kept]))
    await QuickAccessManager.shared.addScreenshot(url: kept.fileURL)
    let item = try XCTUnwrap(QuickAccessManager.shared.items.first { $0.url == kept.fileURL })

    QuickAccessManager.shared.deleteItem(id: item.id)
    await waitUntilGone(kept.fileURL)

    XCTAssertFalse(exists(kept.fileURL))
    XCTAssertEqual(keep.keptFilePathsByID(), [:])
  }

  func testClosingAPinReclaimsOnlyUnkeptFiles() throws {
    let kept = try writeTempFile(daysOld: 1), unkept = try writeTempFile(daysOld: 1)
    XCTAssertTrue(keep.setKept(true, for: [makeKeptRecord(kept.path)]))

    TempCaptureManager.shared.deleteIfUnreferenced(kept)
    TempCaptureManager.shared.deleteIfUnreferenced(unkept)

    XCTAssertTrue(exists(kept))
    XCTAssertFalse(exists(unkept))
  }

  // MARK: - Fail closed

  func testNothingIsDeletedWhileTheKeptListIsUnreadable() async throws {
    defaults.set(1, forKey: PreferencesKeys.historyMaxCount)
    let records = try (0..<3).map { _ in try addTempCapture(daysOld: 90) }
    let thumbnails = try records.map(writeThumbnail)
    let orphanThumbnail = try writeThumbnail(makeKeptRecord("/tmp/gone.png"))
    for record in records { XCTAssertTrue(annotations.persist(sessionData, for: record.fileURL)) }
    let orphan = try writeCapture(directory.appendingPathComponent("Captures/orphan.png"), daysOld: 90)
    let unreferenced = try writeTempFile(daysOld: 90)
    try corruptKeptList()

    await retention.sweep()
    history.removeOlderThan(days: 7)
    history.trimToMaxCount(1)
    retention.deleteUnreferencedTempFiles(paths: [unreferenced.path])
    launchCleanup()
    let clearedCount = try await storage.clearCache()
    TempCaptureManager.shared.deleteIfUnreferenced(unreferenced)

    XCTAssertEqual(clearedCount, 0)
    XCTAssertEqual(history.fetchRecords()?.count, 3)
    for url in records.map(\.fileURL) + thumbnails + [orphanThumbnail, orphan, unreferenced] {
      XCTAssertTrue(exists(url), url.lastPathComponent)
    }
    for record in records { XCTAssertNotNil(annotations.load(for: record.fileURL)) }

    // The same calls do delete once the list is readable, so the checks above mean something.
    resetKeptList()
    await retention.sweep()
    launchCleanup()
    TempCaptureManager.shared.deleteIfUnreferenced(unreferenced)
    XCTAssertEqual(history.fetchRecords()?.count, 0)
    for url in records.map(\.fileURL) + thumbnails + [orphanThumbnail, orphan, unreferenced] {
      XCTAssertFalse(exists(url), url.lastPathComponent)
    }
  }

  // MARK: - Helpers

  private var sessionData: AnnotationSessionData {
    AnnotationSessionData(
      originalImageData: Data("original".utf8), annotations: [],
      canvasEffects: AnnotationCanvasEffects(), cropRect: nil
    )
  }

  private var storage: CaptureStorageManager {
    CaptureStorageManager(capturesDirectory: directory.appendingPathComponent("Captures"))
  }

  private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  private func resetKeptList() {
    try? FileManager.default.removeItem(at: keep.fileURL)
    keep.reload()
  }

  private func corruptKeptList() throws {
    try Data("broken".utf8).write(to: keep.fileURL)
    keep.reload()
  }

  private func launchCleanup() {
    TempCaptureManager(
      defaults: defaults, tempCaptureDirectory: directory.appendingPathComponent("Captures")
    ).cleanupOrphanedFiles()
  }

  private func waitUntilGone(_ url: URL) async {
    for _ in 0..<100 where exists(url) { try? await Task.sleep(nanoseconds: 20_000_000) }
  }

  private func writeCapture(_ url: URL, daysOld: Double) throws -> URL {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("capture".utf8).write(to: url)
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSinceNow: -86_400 * daysOld)], ofItemAtPath: url.path
    )
    return url
  }

  private func addCapture(
    _ url: URL, type: CaptureHistoryType = .screenshot, daysOld: Double
  ) throws -> CaptureHistoryRecord {
    let record = makeKeptRecord(try writeCapture(url, daysOld: daysOld).path, type: type, daysOld: daysOld)
    history.add(record)
    return record
  }

  /// In the app's own captures folder, the only place retention deletes files from.
  private func writeTempFile(daysOld: Double) throws -> URL {
    let url = TempCaptureManager.shared.tempCaptureDirectory
      .appendingPathComponent("SnapzyKeep_\(UUID().uuidString).png")
    tempFiles.append(url)
    return try writeCapture(url, daysOld: daysOld)
  }

  private func addTempCapture(daysOld: Double) throws -> CaptureHistoryRecord {
    try addCapture(writeTempFile(daysOld: daysOld), daysOld: daysOld)
  }

  private func writeThumbnail(_ record: CaptureHistoryRecord) throws -> URL {
    let url = retention.thumbnailGenerator.thumbnailsDirectory
      .appendingPathComponent("\(record.id.uuidString).jpg")
    try Data("thumbnail".utf8).write(to: url)
    return url
  }

  private func sidecar(_ root: String, _ source: URL) -> URL {
    let hash = AnnotationSessionStore.pathHash(for: AnnotationSessionStore.normalizedPath(for: source))
    return directory.appendingPathComponent(root).appendingPathComponent(hash)
  }
}
