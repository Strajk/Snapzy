//
//  AnnotateAlignmentGeometryTests.swift
//  SnapzyTests
//
//  Pure math of the alignment guides: line-ups, equal spacing, corner and endpoint
//  snapping, and the align / distribute commands.
//

import CoreGraphics
import XCTest
@testable import Snapzy

final class AnnotateAlignmentGeometryTests: XCTestCase {
  private let canvas = CGRect(x: 0, y: 0, width: 1000, height: 800)

  private func targets(_ items: [CGRect], image: CGRect? = nil) -> AnnotateSnapTargets {
    AnnotateSnapTargets(items: items, canvas: canvas, image: image)
  }

  // MARK: - Move

  func testMoveSnapsEdgesAndSpansGuideOverBothItems() {
    let result = targets([CGRect(x: 100, y: 100, width: 80, height: 40)])
      .move(CGRect(x: 104, y: 300, width: 50, height: 30), tolerance: 6)
    XCTAssertEqual(result.offset, CGVector(dx: -4, dy: 0))
    XCTAssertEqual(result.guides.lines, [.init(axis: .x, position: 100, crossMin: 100, crossMax: 330)])
  }

  func testMoveSnapsCenters() {
    let result = targets([CGRect(x: 100, y: 100, width: 80, height: 40)])
      .move(CGRect(x: 113, y: 300, width: 50, height: 30), tolerance: 6)
    XCTAssertEqual(result.offset.dx, 2, accuracy: 0.001)
    XCTAssertEqual(result.guides.lines.map(\.position), [140])
  }

  func testSameSizeItemsShowEdgesWithoutCenterLine() {
    let result = targets([CGRect(x: 100, y: 100, width: 80, height: 40)])
      .move(CGRect(x: 102, y: 300, width: 80, height: 30), tolerance: 6)
    XCTAssertEqual(result.guides.lines.map(\.position), [100, 180])
  }

  func testCenterLineOfAnotherItemStaysNextToAnEdgeLine() {
    let result = targets([
      CGRect(x: 100, y: 100, width: 50, height: 40),
      CGRect(x: 130, y: 200, width: 20, height: 40),
    ]).move(CGRect(x: 102, y: 300, width: 80, height: 30), tolerance: 6)
    XCTAssertEqual(result.guides.lines.map(\.position), [100, 140])
  }

  func testMoveIgnoresAnythingPastTolerance() {
    let result = targets([CGRect(x: 100, y: 100, width: 80, height: 40)])
      .move(CGRect(x: 107, y: 303, width: 211, height: 33), tolerance: 6)
    XCTAssertEqual(result.offset, .zero)
    XCTAssertTrue(result.guides.isEmpty)
  }

  func testEdgesDoNotSnapToCenters() {
    // The left edge sits exactly on the other item's center line; that is not a line-up.
    let result = targets([CGRect(x: 100, y: 100, width: 80, height: 40)])
      .move(CGRect(x: 141, y: 300, width: 230, height: 30), tolerance: 6)
    XCTAssertEqual(result.offset.dx, 0)
  }

  func testMoveSnapsToCanvasCenterAndEdge() {
    let result = targets([]).move(CGRect(x: 448, y: 3, width: 100, height: 50), tolerance: 6)
    XCTAssertEqual(result.offset, CGVector(dx: 2, dy: -3))
    XCTAssertEqual(result.guides.lines, [
      .init(axis: .x, position: 500, crossMin: 0, crossMax: 800),
      .init(axis: .y, position: 0, crossMin: 0, crossMax: 1000),
    ])
  }

  func testImageInsideExpandedCropAttractsItsEdges() {
    let image = CGRect(x: 200, y: 200, width: 400, height: 300)
    let result = targets([], image: image).move(CGRect(x: 203, y: 40, width: 111, height: 37), tolerance: 6)
    XCTAssertEqual(result.offset.dx, -3)
  }

  func testNearestLineWins() {
    let result = targets([
      CGRect(x: 95, y: 100, width: 300, height: 10),
      CGRect(x: 102, y: 200, width: 500, height: 10),
    ]).move(CGRect(x: 100, y: 400, width: 37, height: 23), tolerance: 6)
    XCTAssertEqual(result.offset.dx, 2)
  }

  func testNonFiniteItemsAreIgnored() {
    let result = targets([CGRect.null, CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)])
      .move(CGRect(x: 300, y: 300, width: 37, height: 23), tolerance: 6)
    XCTAssertTrue(result.guides.isEmpty)
  }

  // MARK: - Equal spacing

  func testSnapsBetweenTwoNeighbors() {
    // Gap room is 300 - 60 = 240, so 120 on each side puts the item at 220.
    let result = targets([
      CGRect(x: 20, y: 300, width: 80, height: 41),
      CGRect(x: 400, y: 300, width: 87, height: 41),
    ]).move(CGRect(x: 223, y: 309, width: 60, height: 30), tolerance: 6)
    XCTAssertEqual(result.offset.dx, -3, accuracy: 0.001)
    XCTAssertEqual(result.guides.gaps.map(\.length), [120, 120])
  }

  func testContinuesAnExistingRowForwardAndBackward() {
    let row = [
      CGRect(x: 200, y: 300, width: 53, height: 41),
      CGRect(x: 293, y: 300, width: 71, height: 41),
    ] // 40 apart
    let after = targets(row).move(CGRect(x: 401, y: 309, width: 90, height: 30), tolerance: 6)
    XCTAssertEqual(after.offset.dx, 3, accuracy: 0.001)
    XCTAssertEqual(after.guides.gaps.map(\.length), [40, 40])

    let before = targets(row).move(CGRect(x: 73, y: 309, width: 90, height: 30), tolerance: 6)
    XCTAssertEqual(before.offset.dx, -3, accuracy: 0.001)
    XCTAssertEqual(before.guides.gaps.map(\.length), [40, 40])
  }

  func testVerticalSpacing() {
    let result = targets([
      CGRect(x: 300, y: 200, width: 41, height: 53),
      CGRect(x: 300, y: 293, width: 41, height: 71),
    ]).move(CGRect(x: 309, y: 402, width: 30, height: 90), tolerance: 6)
    XCTAssertEqual(result.offset.dy, 2, accuracy: 0.001)
    XCTAssertEqual(result.guides.gaps.map(\.axis), [.y, .y])
  }

  func testItemsInAnotherRowDoNotCreateSpacing() {
    let result = targets([
      CGRect(x: 20, y: 600, width: 80, height: 41),
      CGRect(x: 400, y: 600, width: 87, height: 41),
    ]).move(CGRect(x: 223, y: 309, width: 60, height: 30), tolerance: 6)
    XCTAssertTrue(result.guides.gaps.isEmpty)
    XCTAssertEqual(result.offset.dx, 0)
  }

  func testUnequalGapsAreNotMarked() {
    let result = targets([
      CGRect(x: 20, y: 300, width: 80, height: 41),
      CGRect(x: 400, y: 300, width: 87, height: 41),
    ]).move(CGRect(x: 180, y: 309, width: 60, height: 30), tolerance: 6)
    XCTAssertTrue(result.guides.gaps.isEmpty)
  }

  // MARK: - Resize

  func testResizeSnapsOnlyMovingEdges() {
    let other = CGRect(x: 300, y: 300, width: 100, height: 100)
    // The fixed left edge is 3 points off a line and has to stay there.
    let result = targets([other]).resize(
      CGRect(x: 303, y: 100, width: 94, height: 197),
      corner: .init(x: 1, y: 1), fromCenter: false, keepsAspect: false, minimumSize: 20, tolerance: 6
    )
    XCTAssertEqual(result.rect, CGRect(x: 303, y: 100, width: 97, height: 200))
    XCTAssertEqual(result.guides.lines.map(\.position), [400, 300])
  }

  func testResizeFromCenterMirrorsTheSnap() {
    let result = targets([CGRect(x: 100, y: 500, width: 50, height: 50)]).resize(
      CGRect(x: 103, y: 200, width: 194, height: 61),
      corner: .init(x: 1, y: 1), fromCenter: true, keepsAspect: false, minimumSize: 20, tolerance: 6
    )
    // The left edge was the close one; the right edge moves out by the same 3 points.
    XCTAssertEqual(result.rect.minX, 100, accuracy: 0.001)
    XCTAssertEqual(result.rect.maxX, 300, accuracy: 0.001)
  }

  func testResizeKeepsAspectWhenSnapping() {
    let result = targets([CGRect(x: 300, y: 600, width: 100, height: 50)]).resize(
      CGRect(x: 100, y: 100, width: 196, height: 98),
      corner: .init(x: 1, y: 1), fromCenter: false, keepsAspect: true, minimumSize: 20, tolerance: 6
    )
    XCTAssertEqual(result.rect, CGRect(x: 100, y: 100, width: 200, height: 100))
  }

  func testAspectSnapNeverJumpsFartherThanTolerance() {
    // 5 points on the short side would be 50 on the long side.
    let proposed = CGRect(x: 103, y: 100, width: 500, height: 50)
    let result = targets([CGRect(x: 700, y: 155, width: 33, height: 211)]).resize(
      proposed, corner: .init(x: 1, y: 1), fromCenter: false, keepsAspect: true, minimumSize: 20, tolerance: 6
    )
    XCTAssertEqual(result.rect, proposed)
  }

  func testResizeNeverSnapsBelowMinimumSize() {
    let proposed = CGRect(x: 100, y: 100, width: 21, height: 200)
    let result = targets([CGRect(x: 0, y: 500, width: 117, height: 33)]).resize(
      proposed, corner: .init(x: 1, y: 1), fromCenter: false, keepsAspect: false, minimumSize: 20, tolerance: 6
    )
    XCTAssertEqual(result.rect.width, 21)
  }

  func testCornerTurnsWithItem() {
    let topRight = AnnotateSnapTargets.Corner(x: 1, y: 1)
    XCTAssertEqual(topRight.rotated(quarterTurns: 1), .init(x: -1, y: 1))
    XCTAssertEqual(topRight.rotated(quarterTurns: 2), .init(x: -1, y: -1))
    XCTAssertEqual(topRight.rotated(quarterTurns: -1), .init(x: 1, y: -1))
    XCTAssertEqual(topRight.rotated(quarterTurns: 4), topRight)
  }

  // MARK: - Endpoint

  func testEndpointLevelsWithOtherEnd() {
    let result = targets([]).point(CGPoint(x: 300, y: 204), anchor: CGPoint(x: 100, y: 200), tolerance: 6)
    XCTAssertEqual(result.point, CGPoint(x: 300, y: 200))
    XCTAssertEqual(result.guides.lines, [.init(axis: .y, position: 200, crossMin: 100, crossMax: 300)])
  }

  func testEndpointSnapsToCenterOfItem() {
    let result = targets([CGRect(x: 300, y: 300, width: 100, height: 60)])
      .point(CGPoint(x: 280, y: 333), anchor: CGPoint(x: 100, y: 200), tolerance: 6)
    XCTAssertEqual(result.point, CGPoint(x: 280, y: 330))
  }

  // MARK: - Align & distribute

  private let trio = [
    CGRect(x: 10, y: 10, width: 40, height: 20),
    CGRect(x: 100, y: 50, width: 60, height: 40),
    CGRect(x: 300, y: 30, width: 20, height: 60),
  ]

  private func applied(_ action: AnnotateAlignmentAction, to rects: [CGRect]) throws -> [CGRect] {
    let offsets = try XCTUnwrap(action.offsets(for: rects))
    return zip(rects, offsets).map { $0.offsetBy(dx: $1.dx, dy: $1.dy) }
  }

  func testAlignCommands() throws {
    XCTAssertEqual(try applied(.left, to: trio).map(\.minX), [10, 10, 10])
    XCTAssertEqual(try applied(.center, to: trio).map(\.midX), [165, 165, 165])
    XCTAssertEqual(try applied(.right, to: trio).map(\.maxX), [320, 320, 320])
    // Image space is y-up: the visual top is maxY.
    XCTAssertEqual(try applied(.top, to: trio).map(\.maxY), [90, 90, 90])
    XCTAssertEqual(try applied(.middle, to: trio).map(\.midY), [50, 50, 50])
    XCTAssertEqual(try applied(.bottom, to: trio).map(\.minY), [10, 10, 10])
  }

  func testDistributeEvensGapsAndKeepsEnds() throws {
    let result = try applied(.distributeHorizontally, to: trio)
    XCTAssertEqual(result[0], trio[0])
    XCTAssertEqual(result[2], trio[2])
    XCTAssertEqual(result[1].minX - result[0].maxX, result[2].minX - result[1].maxX, accuracy: 0.001)
  }

  func testDistributeDoesNotDependOnSelectionOrder() throws {
    let result = try applied(.distributeHorizontally, to: [trio[2], trio[0], trio[1]])
    XCTAssertEqual(result[2].minX, try applied(.distributeHorizontally, to: trio)[1].minX)
  }

  func testDistributeOverlappingItemsSpacesCenters() throws {
    let rects = [
      CGRect(x: 0, y: 0, width: 100, height: 10),
      CGRect(x: 10, y: 0, width: 100, height: 10),
      CGRect(x: 80, y: 0, width: 100, height: 10),
    ]
    XCTAssertEqual(try applied(.distributeHorizontally, to: rects).map(\.midX), [50, 90, 130])
  }

  func testCommandsAreUnavailableWhenNothingWouldMove() throws {
    XCTAssertNil(AnnotateAlignmentAction.left.offsets(for: []))
    XCTAssertNil(AnnotateAlignmentAction.left.offsets(for: [trio[0]]))
    XCTAssertNil(AnnotateAlignmentAction.distributeVertically.offsets(for: Array(trio.prefix(2))))
    for action in AnnotateAlignmentAction.allCases {
      XCTAssertNil(action.offsets(for: try applied(action, to: trio)), "\(action) should be idempotent")
    }
  }

  // MARK: - Cost

  func testMoveStaysCheapWithTwoHundredItems() {
    let items = (0 ..< 200).map {
      CGRect(x: CGFloat($0 % 20) * 50, y: CGFloat($0 / 20) * 80, width: 37, height: 41)
    }
    let targets = targets(items)
    let start = CFAbsoluteTimeGetCurrent()
    for step in 0 ..< 500 {
      _ = targets.move(CGRect(x: CGFloat(step), y: 211, width: 63, height: 29), tolerance: 6)
    }
    let perMove = (CFAbsoluteTimeGetCurrent() - start) / 500
    print("alignment move cost: \(perMove * 1_000_000) µs")
    // Unoptimized build; a 120 Hz frame is 8.3 ms.
    XCTAssertLessThan(perMove, 0.002)
  }
}
