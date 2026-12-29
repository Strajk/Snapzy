//
//  CompareDifferenceTests.swift
//  SnapzyTests
//

import AppKit
@testable import Snapzy
import UniformTypeIdentifiers
import XCTest

@MainActor
final class CompareDifferenceTests: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SnapzyTests_Compare_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: directory)
  }

  private func gray(_ value: CGFloat, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: value / 255, green: value / 255, blue: value / 255, alpha: alpha)
  }

  private func difference(_ first: CGImage, _ second: CGImage) throws -> CompareDifference {
    try CompareDifference.compute(CompareTestImages.pair(first, second))
  }

  func testIdenticalCapturesHaveNoDifference() throws {
    let image = try CompareTestImages.make(300, 200) { $0.fill(CGRect(x: 5, y: 5, width: 50, height: 20)) }
    let result = try difference(image, image)
    XCTAssertTrue(result.isIdentical)
    XCTAssertEqual(result.changedFraction(threshold: 0), 0)
  }

  func testCountsExactlyTheShiftedPixels() throws {
    /// A box moved 2 px right: 2 columns appear and 2 disappear.
    func box(at x: Int) throws -> CGImage {
      try CompareTestImages.make(200, 100) {
        $0.setFillColor(self.gray(0))
        $0.fill(CGRect(x: x, y: 20, width: 60, height: 30))
      }
    }
    let result = try difference(box(at: 50), box(at: 52))
    XCTAssertEqual(result.changedPixels(threshold: 13), 4 * 30)
    XCTAssertEqual(result.changedFraction(threshold: 13), 120.0 / 20_000, accuracy: 1e-9)
  }

  func testToleranceIsInclusive() throws {
    let result = try difference(
      CompareTestImages.make(10, 10, background: gray(200)), CompareTestImages.make(10, 10, background: gray(210))
    )
    XCTAssertEqual(result.changedPixels(threshold: 9), 100)
    XCTAssertEqual(result.changedPixels(threshold: 10), 0)
    XCTAssertFalse(result.isIdentical)
    XCTAssertEqual(result.changedPixels(threshold: 255), 0)
  }

  func testAreaOnlyOneCaptureCoversAlwaysCounts() throws {
    let result = try difference(CompareTestImages.make(100, 40), CompareTestImages.make(80, 60))
    XCTAssertEqual(result.uncoveredPixels, 20 * 40 + 80 * 20)
    // The corner neither covers is not part of the total.
    XCTAssertEqual(result.totalPixels, 80 * 40 + 20 * 40 + 80 * 20)
    XCTAssertEqual(result.changedPixels(threshold: 255), result.uncoveredPixels)
  }

  func testAlphaCountsButHiddenColorDoesNot() throws {
    let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0)
    let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 0)
    XCTAssertTrue(try difference(
      CompareTestImages.make(8, 8, background: red), CompareTestImages.make(8, 8, background: blue)
    ).isIdentical)
    XCTAssertEqual(try difference(
      CompareTestImages.make(8, 8, background: nil), CompareTestImages.make(8, 8, background: gray(0, alpha: 0.5))
    ).changedPixels(threshold: 13), 64)
  }

  func testSameColorInDifferentProfilesIsNotAChange() throws {
    let color = CGColor(srgbRed: 0.2, green: 0.55, blue: 0.9, alpha: 1)
    let sRGB = try CompareTestImages.make(16, 16, background: color)
    let p3 = try CompareTestImages.make(16, 16, space: CGColorSpace.displayP3, background: color)
    let result = try difference(sRGB, p3)
    XCTAssertEqual(result.changedPixels(threshold: 2), 0)
  }

  func testWideGamutChangeIsNotClippedAway() throws {
    // Both are outside sRGB and would clip to the same pure red there.
    let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
    let first = try XCTUnwrap(CGColor(colorSpace: space, components: [1, 0, 0, 1]))
    let second = try XCTUnwrap(CGColor(colorSpace: space, components: [0.93, 0, 0, 1]))
    let result = try difference(
      CompareTestImages.make(4, 4, space: CGColorSpace.displayP3, background: first),
      CompareTestImages.make(4, 4, space: CGColorSpace.displayP3, background: second)
    )
    XCTAssertEqual(result.changedPixels(threshold: 13), 16)
  }

  func testOnePixelChangeSurvivesEveryZoomLevel() throws {
    let plain = try CompareTestImages.make(2_051, 1_301)
    let dot = try CompareTestImages.make(2_051, 1_301) {
      $0.setFillColor(self.gray(0))
      $0.fill(CGRect(x: 2_050, y: 1_300, width: 1, height: 1))
    }
    let result = try difference(plain, dot)
    XCTAssertGreaterThan(result.levels.count, 2)
    for (index, level) in result.levels.enumerated() {
      let x = 2_050 >> index
      let y = 1_300 >> index
      XCTAssertEqual(level.data[y * level.width + x], 255, "level \(index)")
      XCTAssertEqual((0 ..< level.width * level.height).filter { level.data[$0] > 0 }.count, 1)
    }
  }

  func testDefaultToleranceIgnoresJPEGNoiseButKeepsASubtleGray() throws {
    let interface = try CompareTestImages.make(400, 240, background: gray(245)) {
      $0.setFillColor(self.gray(255))
      $0.fill(CGRect(x: 40, y: 40, width: 320, height: 160))
      $0.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1))
      $0.fill(CGRect(x: 60, y: 60, width: 120, height: 32))
    }
    let png = directory.appendingPathComponent("a.png")
    let jpeg = directory.appendingPathComponent("b.jpg")
    try CompareTestImages.write(interface, to: png)
    try CompareTestImages.write(interface, to: jpeg, type: .jpeg)
    let result = try CompareDifference.compute(CompareImageLoader.load(older: png, newer: jpeg))
    let session = CompareSession(
      older: CompareSource(url: png, capturedAt: .distantPast, isScreenshot: true),
      newer: CompareSource(url: jpeg, capturedAt: Date(), isScreenshot: true)
    )
    XCTAssertFalse(result.isIdentical)
    // JPEG halves the color resolution, so a thin line around the saturated block remains.
    XCTAssertLessThan(result.changedFraction(threshold: session.threshold), 0.01)
    let block = CGRect(x: 60, y: 60, width: 120, height: 32).insetBy(dx: -16, dy: -16)
    let plane = result.levels[0]
    let elsewhere = (0 ..< plane.width * plane.height).filter {
      Int(plane.data[$0]) > session.threshold
        && !block.contains(CGPoint(x: $0 % plane.width, y: $0 / plane.width))
    }
    XCTAssertEqual(elsewhere.count, 0)

    let subtle = try difference(
      CompareTestImages.make(10, 10, background: gray(255)), CompareTestImages.make(10, 10, background: gray(240))
    )
    XCTAssertEqual(subtle.changedPixels(threshold: session.threshold), 100)
  }

  // MARK: - Loading

  func testLoaderReportsMissingAndUnreadableFiles() throws {
    let good = directory.appendingPathComponent("good.png")
    try CompareTestImages.write(CompareTestImages.make(4, 4), to: good)
    let broken = directory.appendingPathComponent("broken.png")
    try Data("not an image".utf8).write(to: broken)
    let missing = directory.appendingPathComponent("missing.png")

    XCTAssertThrowsError(try CompareImageLoader.load(older: good, newer: missing)) {
      XCTAssertEqual($0 as? CompareError, .missing(name: "missing.png"))
    }
    XCTAssertThrowsError(try CompareImageLoader.load(older: broken, newer: good)) {
      XCTAssertEqual($0 as? CompareError, .unreadable(name: "broken.png"))
    }
  }

  func testLoaderReadsPixelScaleAndKeepsTruePixels() throws {
    let retina = directory.appendingPathComponent("2x.png")
    let standard = directory.appendingPathComponent("1x.png")
    try CompareTestImages.write(CompareTestImages.make(40, 20), to: retina, dpi: 144)
    try CompareTestImages.write(CompareTestImages.make(20, 10), to: standard, dpi: 72)
    let pair = try CompareImageLoader.load(older: standard, newer: retina)
    XCTAssertEqual(pair.older.pixelScale, 1)
    XCTAssertEqual(pair.newer.pixelScale, 2)
    XCTAssertTrue(pair.hasDifferentScales)
    XCTAssertEqual([pair.older.width, pair.newer.width], [20, 40])
    XCTAssertEqual(pair.unionSize, CGSize(width: 40, height: 20))
  }

  func testCancelledComputationStops() async throws {
    let pair = try CompareTestImages.pair(
      CompareTestImages.make(600, 600), CompareTestImages.make(600, 600, background: gray(0))
    )
    let task = Task.detached { () -> Bool in
      while !Task.isCancelled {
        await Task.yield()
      }
      do {
        _ = try CompareDifference.compute(pair)
        return false
      } catch { return error is CancellationError }
    }
    task.cancel()
    let stopped = await task.value
    XCTAssertTrue(stopped)
  }

  func testClosingTheWindowFreesThePixels() async throws {
    let first = directory.appendingPathComponent("a.png")
    let second = directory.appendingPathComponent("b.png")
    try CompareTestImages.write(CompareTestImages.make(30, 30), to: first)
    try CompareTestImages.write(CompareTestImages.make(30, 30, background: gray(0)), to: second)
    let session = CompareSession(
      older: CompareSource(url: first, capturedAt: .distantPast, isScreenshot: true),
      newer: CompareSource(url: second, capturedAt: Date(), isScreenshot: true)
    )
    session.mode = .difference
    session.load()
    try await waitUntil { session.difference != nil }
    XCTAssertEqual(session.difference?.changedFraction(threshold: session.threshold), 1)
    session.swap()
    XCTAssertNotNil(session.difference, "Swapping must not recompute")
    XCTAssertEqual(session.beforeSource.url, second)

    weak var pixels = session.pair?.older.pixels
    session.close()
    try await waitUntil { pixels == nil }
  }

  func testPercentLabelNeverRoundsAChangeAway() {
    let locale = Locale(identifier: "en_US")
    func label(_ changed: Int, _ total: Int) -> String {
      CompareSession.percentLabel(changed: changed, total: total, locale: locale)
    }
    XCTAssertEqual(label(0, 100), "0%")
    XCTAssertEqual(label(1, 10_000_000), "<0.01%")
    XCTAssertEqual(label(321, 10_000), "3.21%")
    XCTAssertEqual(label(9_999_999, 10_000_000), ">99.9%")
    XCTAssertEqual(label(5, 5), "100%")
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !condition() {
      guard Date() < deadline else { return XCTFail("Timed out") }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
  }
}
