import CoreGraphics
import XCTest
@testable import Snapzy

final class AnnotationResizeGeometryTests: XCTestCase {
  private let original = CGRect(x: 100, y: 80, width: 80, height: 40)

  func testTopRightKeepsOppositeCornerFixed() {
    let result = resized(
      handle: .topRight,
      currentPoint: CGPoint(x: 220, y: 160)
    )

    XCTAssertEqual(result.minX, 100, accuracy: 0.0001)
    XCTAssertEqual(result.minY, 80, accuracy: 0.0001)
    XCTAssertEqual(result.width, 120, accuracy: 0.0001)
    XCTAssertEqual(result.height, 80, accuracy: 0.0001)
  }

  func testOptionResizeKeepsTheOriginalCenter() {
    let result = resized(
      handle: .topRight,
      currentPoint: CGPoint(x: 220, y: 160),
      fromCenter: true
    )

    XCTAssertEqual(result.midX, original.midX, accuracy: 0.0001)
    XCTAssertEqual(result.midY, original.midY, accuracy: 0.0001)
    XCTAssertEqual(result.width, 160, accuracy: 0.0001)
    XCTAssertEqual(result.height, 120, accuracy: 0.0001)
  }

  func testOptionBottomLeftGrowsTheOppositeCornerEqually() {
    let result = resized(
      handle: .bottomLeft,
      currentPoint: CGPoint(x: 60, y: 40),
      fromCenter: true
    )

    XCTAssertEqual(result.midX, original.midX, accuracy: 0.0001)
    XCTAssertEqual(result.midY, original.midY, accuracy: 0.0001)
    XCTAssertEqual(result.maxX, 220, accuracy: 0.0001)
    XCTAssertEqual(result.maxY, 160, accuracy: 0.0001)
  }

  func testOptionDoesNotFlipPastTheCenter() {
    let result = resized(
      handle: .topRight,
      currentPoint: CGPoint(x: 90, y: 70),
      fromCenter: true
    )

    XCTAssertEqual(result.width, AnnotationResizeGeometry.minimumSize, accuracy: 0.0001)
    XCTAssertEqual(result.height, AnnotationResizeGeometry.minimumSize, accuracy: 0.0001)
    XCTAssertEqual(result.midX, original.midX, accuracy: 0.0001)
    XCTAssertEqual(result.midY, original.midY, accuracy: 0.0001)
  }

  func testShiftPlusOptionKeepsAspectAndCenter() {
    let result = resized(
      handle: .topRight,
      currentPoint: CGPoint(x: 220, y: 200),
      proportional: true,
      fromCenter: true
    )

    XCTAssertEqual(result.midX, original.midX, accuracy: 0.0001)
    XCTAssertEqual(result.midY, original.midY, accuracy: 0.0001)
    XCTAssertEqual(result.width / result.height, original.width / original.height, accuracy: 0.0001)
  }

  func testShiftWithoutOptionStillAnchorsTheOppositeCorner() {
    let result = resized(
      handle: .topRight,
      currentPoint: CGPoint(x: 220, y: 200),
      proportional: true
    )

    XCTAssertEqual(result.minX, original.minX, accuracy: 0.0001)
    XCTAssertEqual(result.minY, original.minY, accuracy: 0.0001)
    XCTAssertEqual(result.width / result.height, original.width / original.height, accuracy: 0.0001)
  }

  func testScaledFontSizeFollowsBoxHeight() {
    let scaled = AnnotationResizeGeometry.scaledFontSize(
      originalFontSize: 18,
      originalHeight: 40,
      newHeight: 80
    )

    XCTAssertEqual(scaled, 36, accuracy: 0.0001)
  }

  func testScaledFontSizeClampsToTheAllowedRange() {
    XCTAssertEqual(
      AnnotationResizeGeometry.scaledFontSize(
        originalFontSize: 18,
        originalHeight: 40,
        newHeight: 4
      ),
      AnnotateTextSize.range.lowerBound
    )
    XCTAssertEqual(
      AnnotationResizeGeometry.scaledFontSize(
        originalFontSize: 144,
        originalHeight: 40,
        newHeight: 400
      ),
      AnnotateTextSize.range.upperBound
    )
  }

  private func resized(
    handle: ResizeHandle,
    currentPoint: CGPoint,
    proportional: Bool = false,
    fromCenter: Bool = false
  ) -> CGRect {
    AnnotationResizeGeometry.resizedBounds(
      original: original,
      handle: handle,
      currentPoint: currentPoint,
      proportional: proportional,
      fromCenter: fromCenter
    )
  }
}
