import AppKit
import Combine
@testable import Snapzy
import XCTest

@MainActor
final class ClipboardOnlyCaptureTests: XCTestCase {
  private let selection = AreaSelectionResult(
    target: .rect(CGRect(x: 0, y: 0, width: 20, height: 10)),
    displayID: 1, mode: .screenshot, clipboardOnly: true
  )

  func testDoesNotOverrideAutomationOrSubsequentShots() {
    let automation = CaptureContext.empty.withRouting(.automation(runID: UUID()))
    XCTAssertEqual(automation.forAreaSelection(selection), automation)
    XCTAssertTrue(CaptureContext.empty.forAreaSelection(selection).clipboardOnly)
    XCTAssertFalse(CaptureContext.empty.clipboardOnly)
  }

  func testCopiesPixelsWithoutWritingFileOrPublishingCompletion() async throws {
    let manager = ScreenCaptureManager.shared
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let subscription = manager.captureCompletedPublisher.sink { _ in XCTFail("Published a file capture") }
    defer { subscription.cancel() }
    let bitmap = try XCTUnwrap(CGContext(
      data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    bitmap.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    let result = await manager.saveProcessedImage(
      try XCTUnwrap(bitmap.makeImage()), to: directory, scaleFactor: 2,
      context: CaptureContext.empty.forAreaSelection(selection), pasteboard: board
    )
    guard case .copiedToClipboard = result else { return XCTFail("Expected clipboard-only result") }
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    XCTAssertNil(board.data(forType: .fileURL))
    let png = try XCTUnwrap(board.data(forType: .png))
    let decoded = try XCTUnwrap(NSBitmapImageRep(data: png))
    XCTAssertEqual(decoded.pixelsWide, 40)
    XCTAssertEqual(decoded.pixelsHigh, 20)
    XCTAssertEqual(decoded.size.width, 20, accuracy: 0.1)
  }
}
