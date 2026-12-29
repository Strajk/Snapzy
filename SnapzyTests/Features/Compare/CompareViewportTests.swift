//
//  CompareViewportTests.swift
//  SnapzyTests
//

@testable import Snapzy
import XCTest

final class CompareViewportTests: XCTestCase {
  private func viewport(
    content: CGSize, pane: CGSize = CGSize(width: 1_000, height: 700), backing: CGFloat = 2
  ) -> CompareViewport {
    var viewport = CompareViewport()
    viewport.setPane(size: pane, backingScale: backing)
    viewport.setContent(size: content)
    return viewport
  }

  func testFitShowsEverythingAndNeverEnlarges() {
    let large = viewport(content: CGSize(width: 3_000, height: 2_000))
    XCTAssertTrue(large.isFit)
    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1_000, height: 700).contains(large.contentFrame))
    XCTAssertFalse(large.canPan)

    let small = viewport(content: CGSize(width: 200, height: 100))
    XCTAssertEqual(small.displayedPercent, 100)
  }

  func testActualPixelsMapsOneImagePixelToOneScreenPixel() {
    for backing in [1, 2] as [CGFloat] {
      var viewport = viewport(content: CGSize(width: 4_000, height: 3_000), backing: backing)
      viewport.zoomToActualPixels()
      XCTAssertEqual(viewport.scale * backing, 1, accuracy: 0.0001)
      XCTAssertEqual(viewport.displayedPercent, 100)
    }
  }

  func testZoomKeepsThePointUnderThePointer() {
    var viewport = viewport(content: CGSize(width: 3_000, height: 2_000))
    let anchor = CGPoint(x: 420, y: 310)
    func imagePoint(_ v: CompareViewport) -> CGPoint {
      CGPoint(x: (anchor.x - v.contentFrame.minX) / v.scale, y: (anchor.y - v.contentFrame.minY) / v.scale)
    }
    let before = imagePoint(viewport)
    viewport.zoom(by: 6, anchor: anchor)
    XCTAssertEqual(imagePoint(viewport).x, before.x, accuracy: 0.01)
    XCTAssertEqual(imagePoint(viewport).y, before.y, accuracy: 0.01)
    XCTAssertFalse(viewport.isFit)
  }

  func testZoomIsClampedAndIgnoresInvalidFactors() {
    var viewport = viewport(content: CGSize(width: 3_000, height: 2_000))
    let start = viewport
    viewport.zoom(by: 0)
    viewport.zoom(by: .nan)
    XCTAssertEqual(viewport, start)
    viewport.zoom(by: 1_000_000)
    XCTAssertEqual(viewport.displayedPercent, 1_600)
    viewport.zoom(by: 0.000_001)
    XCTAssertEqual(viewport.scale, viewport.fitScale * 0.25, accuracy: 0.0001)
  }

  func testPanStopsNearTheEdgeAndOnlyOnOverflowingAxes() {
    var viewport = viewport(content: CGSize(width: 4_000, height: 400))
    viewport.zoomToActualPixels()
    viewport.pan(by: CGSize(width: 1_000_000, height: 1_000_000))
    XCTAssertEqual(viewport.contentFrame.minX, 100, accuracy: 0.01) // 10 % of the pane
    XCTAssertEqual(viewport.pan.height, 0)
  }

  func testLongCaptureOpensReadableAtTheTopAndStillFits() {
    var viewport = viewport(content: CGSize(width: 2_880, height: 32_768))
    XCTAssertFalse(viewport.isFit)
    XCTAssertEqual(viewport.contentFrame.minY, CompareViewport.margin, accuracy: 0.01)
    XCTAssertEqual(viewport.contentFrame.width, 920, accuracy: 0.01)
    // Side by Side halves the pane: still full width, still at the top.
    viewport.setPane(size: CGSize(width: 500, height: 700), backingScale: 2)
    XCTAssertEqual(viewport.contentFrame.width, 420, accuracy: 0.01)
    XCTAssertEqual(viewport.contentFrame.minY, CompareViewport.margin, accuracy: 0.01)
    viewport.fit()
    XCTAssertLessThanOrEqual(viewport.contentFrame.height, 620.01)
    viewport.zoomToActualPixels()
    XCTAssertEqual(viewport.displayedPercent, 100)
  }

  func testResizeRefitsOnlyAFittedView() {
    var fitted = viewport(content: CGSize(width: 3_000, height: 2_000))
    fitted.setPane(size: CGSize(width: 500, height: 700), backingScale: 2)
    XCTAssertEqual(fitted.scale, fitted.fitScale)

    var zoomed = viewport(content: CGSize(width: 3_000, height: 2_000))
    zoomed.zoom(toPercent: 200)
    zoomed.setPane(size: CGSize(width: 500, height: 700), backingScale: 2)
    XCTAssertEqual(zoomed.displayedPercent, 200)
    // Moving to a 1x display keeps the percentage as well.
    zoomed.setPane(size: CGSize(width: 500, height: 700), backingScale: 1)
    XCTAssertEqual(zoomed.displayedPercent, 200)
  }
}
