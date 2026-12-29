//
//  CompareExporterTests.swift
//  SnapzyTests
//

import AppKit
@testable import Snapzy
import XCTest

@MainActor
final class CompareExporterTests: XCTestCase {
  private let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
  private let green = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

  private func request(_ pair: ComparePair, difference: Bool, swapped: Bool = false) throws -> CompareExporter.Request {
    try CompareExporter.Request(
      pair: pair,
      before: swapped ? pair.newer : pair.older, after: swapped ? pair.older : pair.newer,
      difference: difference ? CompareDifference.compute(pair) : nil,
      threshold: 13, style: CompareStyle(isDark: false), beforeLabel: "Before", afterLabel: "After"
    )
  }

  private func render(_ request: CompareExporter.Request) throws -> CGImage {
    try XCTUnwrap(AnnotateExporter.bestCGImage(from: CompareExporter.render(request)))
  }

  func testSideBySideKeepsTruePixelsUnderEachLabel() throws {
    let pair = try CompareTestImages.pair(
      CompareTestImages.make(200, 100, background: blue), CompareTestImages.make(200, 160, background: green)
    )
    let image = try render(request(pair, difference: false))
    XCTAssertEqual([image.width, image.height], [200 * 2 + 24 * 3, 160 + 44 + 24])
    XCTAssertEqual(try CompareTestImages.pixel(image, 24, 44), [0, 0, 255, 255])
    XCTAssertEqual(try CompareTestImages.pixel(image, 24 + 200 + 24, 44 + 159), [0, 255, 0, 255])
    // Below the shorter capture there is only background.
    XCTAssertNotEqual(try CompareTestImages.pixel(image, 24, 44 + 120), [0, 0, 255, 255])
    // Text was drawn into the header.
    let background = try CompareTestImages.pixel(image, 2, 2)
    let header = try (24 ..< 80).contains { try CompareTestImages.pixel(image, $0, 22) != background }
    XCTAssertTrue(header)

    let swapped = try render(request(pair, difference: false, swapped: true))
    XCTAssertEqual(try CompareTestImages.pixel(swapped, 24, 44), [0, 255, 0, 255])
  }

  func testDifferenceHighlightsOnlyChanges() throws {
    let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    let pair = try CompareTestImages.pair(
      CompareTestImages.make(100, 60, background: white),
      CompareTestImages.make(100, 80, background: white) {
        $0.setFillColor(CGColor(gray: 0, alpha: 1))
        $0.fill(CGRect(x: 10, y: 20, width: 2, height: 5))
      }
    )
    let image = try render(request(pair, difference: true))
    XCTAssertEqual([image.width, image.height], [100, 80])
    func isHighlighted(_ x: Int, _ y: Int) throws -> Bool {
      let pixel = try CompareTestImages.pixel(image, x, y)
      return pixel[0] - pixel[1] > 40
    }
    XCTAssertTrue(try isHighlighted(10, 20))
    XCTAssertTrue(try isHighlighted(11, 24))
    XCTAssertFalse(try isHighlighted(12, 20))
    XCTAssertFalse(try isHighlighted(10, 19))
    XCTAssertFalse(try isHighlighted(10, 25))
    XCTAssertFalse(try isHighlighted(50, 59))
    XCTAssertTrue(try isHighlighted(50, 60), "Area only one capture covers")
  }

  func testLevelChoiceNeverUndersamplesOrDropsChanges() {
    func level(_ density: CGFloat, up: Bool) -> Int {
      CompareRenderer.levelIndex(for: density, count: 5, roundingUp: up)
    }
    for up in [false, true] {
      XCTAssertEqual(level(1, up: up), 0)
      XCTAssertEqual(level(8, up: up), 0)
      XCTAssertEqual(level(0.5, up: up), 1)
      XCTAssertEqual(level(0.0001, up: up), 4)
    }
    XCTAssertEqual(level(0.4, up: false), 1)
    XCTAssertEqual(level(0.4, up: true), 2)
  }

  func testZoomedOutHighlightStaysAtFullStrength() throws {
    let size = 2_048
    let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    let pair = try CompareTestImages.pair(
      CompareTestImages.make(size, size, background: white),
      CompareTestImages.make(size, size, background: white) {
        $0.setFillColor(CGColor(gray: 0, alpha: 1))
        $0.fill(CGRect(x: 1_001, y: 0, width: 1, height: size))
      }
    )
    let difference = try CompareDifference.compute(pair)
    let output = try CompareTestImages.make(205, 205) { context in
      CompareRenderer.drawDifference(
        of: pair, difference: difference, top: pair.newer, threshold: 13,
        at: .init(origin: .zero, scale: 0.1, deviceScale: 1),
        clip: CGRect(x: 0, y: 0, width: 205, height: 205), style: CompareStyle(isDark: false), in: context
      )
    }
    let strongest = try (90 ..< 110).map { x -> Int in
      let pixel = try CompareTestImages.pixel(output, x, 100)
      return pixel[0] - pixel[1]
    }.max()
    XCTAssertGreaterThan(try XCTUnwrap(strongest), 180)
  }

  func testClipboardFileFallsBackToPNG() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    // Taller than WebP allows.
    let pair = try CompareTestImages.pair(CompareTestImages.make(20, 17_000), CompareTestImages.make(20, 17_000))
    let url = try CompareExporter.writeForClipboard(
      request(pair, difference: false), preferredExtension: "webp", directory: directory
    )
    XCTAssertEqual(url.pathExtension, "png")
    XCTAssertNotNil(NSImage(contentsOf: url))
  }
}
