import XCTest
@testable import Snapzy

final class AnnotateRecentExportImagesTests: XCTestCase {
  private var tempDir: URL!

  override func setUpWithError() throws {
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_RecentExport_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let tempDir {
      try? FileManager.default.removeItem(at: tempDir)
    }
    tempDir = nil
  }

  func testReturnsNewestImagesAndSkipsVideosAndNestedFiles() throws {
    let now = Date()
    try write("old.png", modified: now.addingTimeInterval(-60))
    try write("newer.jpg", modified: now.addingTimeInterval(-40))
    try write("newest.webp", modified: now.addingTimeInterval(-10))
    try write("also-new.heic", modified: now.addingTimeInterval(-20))
    try write("clip.gif", modified: now.addingTimeInterval(-30))
    try write("ignored.mp4", modified: now)
    try write("notes.txt", modified: now)
    try write("hidden.png", modified: now, hiddenPrefix: true)

    let nested = tempDir.appendingPathComponent("nested", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try write("nested.png", in: nested, modified: now)

    let urls = AnnotateRecentExportImages.latest(in: tempDir)
    XCTAssertEqual(
      urls.map(\.lastPathComponent),
      ["newest.webp", "also-new.heic", "clip.gif", "newer.jpg", "old.png"]
    )
  }

  func testRespectsLimitAndEmptyDirectory() throws {
    XCTAssertEqual(AnnotateRecentExportImages.latest(in: tempDir), [])

    let now = Date()
    try write("a.png", modified: now.addingTimeInterval(-3))
    try write("b.png", modified: now.addingTimeInterval(-2))
    try write("c.png", modified: now.addingTimeInterval(-1))

    let urls = AnnotateRecentExportImages.latest(in: tempDir, limit: 2)
    XCTAssertEqual(urls.map(\.lastPathComponent), ["c.png", "b.png"])
  }

  func testCaptionUsesTimeOnlyForToday() throws {
    try write("today.png", modified: Date())
    let url = tempDir.appendingPathComponent("today.png")
    let caption = AnnotateRecentExportImages.caption(for: url)
    XCTAssertFalse(caption.isEmpty)
    XCTAssertFalse(caption.contains("2020"))
  }

  private func write(
    _ name: String,
    in directory: URL? = nil,
    modified: Date,
    hiddenPrefix: Bool = false
  ) throws {
    let folder = directory ?? tempDir!
    let filename = hiddenPrefix ? ".\(name)" : name
    let url = folder.appendingPathComponent(filename)
    XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8)))
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
  }
}
