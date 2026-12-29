//
//  AnnotateAlignmentCanvasTests.swift
//  SnapzyTests
//
//  Alignment guides through real canvas gestures, and the align / distribute commands
//  on editor state: modifiers, zoom, duplicates, rotation, crop baselines, combine, undo.
//

import AppKit
import Combine
import XCTest
@testable import Snapzy

@MainActor
final class AnnotateAlignmentCanvasTests: XCTestCase {
  // See AnnotateAutoExpandCanvasTests: deinitializing AnnotateState in XCTest scope can crash.
  private static var retainedStates: [AnnotateState] = []

  private func makeCanvas(
    scale: CGFloat = 1, guides: Bool? = nil
  ) throws -> (state: AnnotateState, canvas: DrawingCanvasNSView) {
    let defaults = UserDefaultsFactory.make()
    if let guides { defaults.set(guides, forKey: PreferencesKeys.annotateAlignmentGuidesEnabled) }
    let state = AnnotateState(defaults: defaults, appliesDefaultCanvasPresetOnNewImages: false)
    Self.retainedStates.append(state)
    let cgImage = try XCTUnwrap(TestImageFactory.solidColor(width: 1000, height: 800))
    state.loadImage(NSImage(cgImage: cgImage, size: CGSize(width: 1000, height: 800)))
    state.selectedTool = .selection
    let canvas = DrawingCanvasNSView(state: state)
    canvas.frame = CGRect(x: 0, y: 0, width: 1000 * scale, height: 800 * scale)
    canvas.displayScale = scale
    canvas.canvasBounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    return (state, canvas)
  }

  private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, degrees: CGFloat = 0) -> AnnotationItem {
    AnnotationItem(
      type: .filledRectangle,
      bounds: CGRect(x: x, y: y, width: width, height: height),
      properties: AnnotationProperties(rotationDegrees: degrees)
    )
  }

  private func event(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: flags, timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
    )!
  }

  private func flagsEvent(_ flags: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(
      with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55
    )!
  }

  private func drag(
    _ canvas: DrawingCanvasNSView, from start: CGPoint, by offset: CGVector, flags: NSEvent.ModifierFlags = []
  ) {
    let end = CGPoint(x: start.x + offset.dx, y: start.y + offset.dy)
    canvas.mouseDown(with: event(.leftMouseDown, at: start))
    canvas.mouseDragged(with: event(.leftMouseDragged, at: end, flags: flags))
    canvas.mouseUp(with: event(.leftMouseUp, at: end, flags: flags))
  }

  // MARK: - Move

  func testDragSnapsAndUndoIsOneStep() throws {
    let (state, canvas) = try makeCanvas()
    let anchor = box(100, 100, 80, 40)
    let moving = box(300, 500, 53, 31)
    state.annotations = [anchor, moving]
    drag(canvas, from: CGPoint(x: 320, y: 510), by: CGVector(dx: -196, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 100, accuracy: 0.001)
    state.undo()
    XCTAssertEqual(state.annotations[1].bounds.minX, 300)
  }

  func testCommandDisablesSnappingAndCanChangeMidDrag() throws {
    let (state, canvas) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 53, 31)]
    canvas.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 320, y: 510)))
    canvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 124, y: 510)))
    canvas.flagsChanged(with: flagsEvent(.command))
    canvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 124, y: 510), flags: .command))
    XCTAssertEqual(state.annotations[1].bounds.minX, 104, accuracy: 0.001)
  }

  func testSettingOffDisablesSnapping() throws {
    let (state, canvas) = try makeCanvas(guides: false)
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 53, 31)]
    drag(canvas, from: CGPoint(x: 320, y: 510), by: CGVector(dx: -196, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 104, accuracy: 0.001)
  }

  func testSnapDistanceIsConstantOnScreen() throws {
    // At 4 screen points per image point, 4 image points are 16 on screen: too far.
    for (scale, expected) in [(CGFloat(4), CGFloat(104)), (0.5, 100)] {
      let (state, canvas) = try makeCanvas(scale: scale)
      state.annotations = [box(100, 100, 80, 40), box(300, 500, 53, 31)]
      drag(canvas, from: CGPoint(x: 320 * scale, y: 510 * scale), by: CGVector(dx: -196 * scale, dy: 0))
      XCTAssertEqual(state.annotations[1].bounds.minX, expected, accuracy: 0.001, "scale \(scale)")
    }
  }

  func testZoomCountsTowardSnapDistance() throws {
    let (state, canvas) = try makeCanvas()
    state.zoomLevel = 3
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 53, 31)]
    drag(canvas, from: CGPoint(x: 320, y: 510), by: CGVector(dx: -196, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 104, accuracy: 0.001)
  }

  func testJitteryClickDoesNotJumpToALine() throws {
    let (state, canvas) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(104, 500, 53, 31)]
    drag(canvas, from: CGPoint(x: 120, y: 510), by: CGVector(dx: 1, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 105, accuracy: 0.001)
  }

  func testMultiSelectionSnapsAsOneGroup() throws {
    let (state, canvas) = try makeCanvas()
    let first = box(300, 500, 53, 31)
    let second = box(420, 560, 47, 23)
    state.annotations = [box(100, 100, 80, 40), first, second]
    state.setSelectedAnnotationIds([first.id, second.id])
    drag(canvas, from: CGPoint(x: 320, y: 510), by: CGVector(dx: -196, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 100, accuracy: 0.001)
    XCTAssertEqual(state.annotations[2].bounds.minX, 220, accuracy: 0.001)
    XCTAssertEqual(state.annotations.count, 3)
  }

  func testDragPublishesNothingUntilRelease() throws {
    let (state, canvas) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 53, 31)]
    canvas.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 320, y: 510)))
    var changes = 0
    let observer = state.$annotations.dropFirst().sink { _ in changes += 1 }
    for x in stride(from: CGFloat(300), through: 120, by: -4) {
      canvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: x, y: 510)))
    }
    XCTAssertEqual(changes, 0)
    canvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 120, y: 510)))
    XCTAssertEqual(changes, 1)
    observer.cancel()
  }

  // MARK: - Option-drag

  func testDuplicateLinesUpWithItsOriginal() throws {
    let (state, canvas) = try makeCanvas()
    state.annotations = [box(300, 500, 53, 31)]
    drag(canvas, from: CGPoint(x: 320, y: 510), by: CGVector(dx: 120, dy: 4), flags: .option)
    XCTAssertEqual(state.annotations.count, 2)
    XCTAssertEqual(state.annotations[0].bounds, CGRect(x: 300, y: 500, width: 53, height: 31))
    XCTAssertEqual(state.annotations[1].bounds.minY, 500, accuracy: 0.001)
    XCTAssertEqual(state.annotations[1].bounds.minX, 420, accuracy: 0.001)
  }

  func testDuplicateNeverSnapsExactlyOntoItsOriginal() throws {
    let (state, canvas) = try makeCanvas()
    state.annotations = [box(300, 500, 53, 31)]
    drag(canvas, from: CGPoint(x: 320, y: 510), by: CGVector(dx: 4, dy: 4), flags: .option)
    XCTAssertEqual(state.annotations.count, 2)
    XCTAssertEqual(state.annotations[1].bounds.minX, 304, accuracy: 0.001)
  }

  // MARK: - Resize

  func testResizeSnapsMovingEdgeOnly() throws {
    let (state, canvas) = try makeCanvas()
    let moving = box(103, 500, 53, 31)
    state.annotations = [box(100, 100, 180, 40), moving]
    state.setSelectedAnnotationIds([moving.id])
    // Top-right corner to x 277: the right edge takes 280, the left edge stays at 103.
    drag(canvas, from: CGPoint(x: 156, y: 531), by: CGVector(dx: 121, dy: 40))
    XCTAssertEqual(state.annotations[1].bounds.maxX, 280, accuracy: 0.001)
    XCTAssertEqual(state.annotations[1].bounds.minX, 103, accuracy: 0.001)
    XCTAssertEqual(state.annotations[1].bounds.maxY, 571, accuracy: 0.001)
  }

  func testOptionResizeSnapsAroundCenter() throws {
    let (state, canvas) = try makeCanvas()
    let moving = box(200, 500, 60, 31)
    state.annotations = [box(100, 100, 180, 40), moving]
    state.setSelectedAnnotationIds([moving.id])
    drag(canvas, from: CGPoint(x: 260, y: 531), by: CGVector(dx: 17, dy: 40), flags: .option)
    XCTAssertEqual(state.annotations[1].bounds.maxX, 280, accuracy: 0.001)
    XCTAssertEqual(state.annotations[1].bounds.midX, 230, accuracy: 0.001)
  }

  func testCommandOnTextCornerScalesFontWithoutSnapping() throws {
    let (state, canvas) = try makeCanvas()
    let text = AnnotationItem(
      type: .text("Label"), bounds: CGRect(x: 103, y: 500, width: 100, height: 40),
      properties: AnnotationProperties(fontSize: 20)
    )
    state.annotations = [box(100, 100, 180, 40), text]
    state.setSelectedAnnotationIds([text.id])
    drag(canvas, from: CGPoint(x: 203, y: 540), by: CGVector(dx: 74, dy: 40), flags: .command)
    XCTAssertEqual(state.annotations[1].bounds.maxX, 277, accuracy: 0.001)
    XCTAssertEqual(state.annotations[1].properties.fontSize, 40, accuracy: 0.001)
  }

  func testQuarterTurnedItemSnapsItsVisibleEdge() throws {
    let (state, canvas) = try makeCanvas()
    // 100×40 turned 90° looks like 40×100 around (300, 500): x 280…320, y 450…550.
    let moving = box(250, 480, 100, 40, degrees: 90)
    state.annotations = [box(100, 100, 260, 40), moving]
    state.setSelectedAnnotationIds([moving.id])
    // Its visual top-right corner; the right edge at 357 takes 360.
    drag(canvas, from: CGPoint(x: 320, y: 550), by: CGVector(dx: 37, dy: 30))
    let visible = state.annotations[1].alignmentBounds
    XCTAssertEqual(visible.maxX, 360, accuracy: 0.001)
    XCTAssertEqual(visible.minX, 280, accuracy: 0.001)
    XCTAssertEqual(visible.minY, 450, accuracy: 0.001)
    XCTAssertEqual(visible.maxY, 580, accuracy: 0.001)
  }

  func testLineEndSnapsLevelAndCommitsTheSnappedPoint() throws {
    let (state, canvas) = try makeCanvas()
    let start = CGPoint(x: 200, y: 300)
    let end = CGPoint(x: 400, y: 360)
    let line = AnnotationItem(
      type: .line(start: start, end: end), bounds: CGRect(x: 200, y: 300, width: 200, height: 60),
      properties: AnnotationProperties()
    )
    state.annotations = [line]
    state.setSelectedAnnotationIds([line.id])
    drag(canvas, from: end, by: CGVector(dx: 30, dy: -56))
    XCTAssertEqual(state.annotations[0].type, .line(start: start, end: CGPoint(x: 430, y: 300)))
  }

  // MARK: - Combine

  func testCombinedImageKeepsGapSnappingAndIgnoresGuides() throws {
    let (state, canvas) = try makeCanvas()
    let png = try XCTUnwrap(TestImageFactory.solidColor(width: 100, height: 100))
    XCTAssertTrue(state.importImage(NSImage(cgImage: png, size: CGSize(width: 100, height: 100))))
    state.activateCombineMode()
    let index = try XCTUnwrap(state.annotations.firstIndex {
      if case .embeddedImage = $0.type { true } else { false }
    })
    var image = state.annotations[index]
    image.bounds = CGRect(x: 1200, y: 303, width: 100, height: 100)
    state.annotations = [box(1500, 300, 50, 50), image]
    canvas.canvasBounds = state.effectiveContentBounds
    canvas.frame.size = state.effectiveContentBounds.size
    // 3 points from the rectangle's bottom edge, but images only snap to images.
    drag(canvas, from: CGPoint(x: 1250, y: 350), by: CGVector(dx: 60, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minY, 303, accuracy: 0.001)
    // And the gap snap still works: 8 points from the base image's right edge.
    drag(canvas, from: CGPoint(x: 1310, y: 350), by: CGVector(dx: -252, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 1000 + state.combineGap, accuracy: 0.001)
  }

  // MARK: - Commands

  func testAlignIsOneUndoStep() throws {
    let (state, _) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 50, 30), box(500, 200, 20, 20)]
    let before = state.annotations.map(\.bounds)
    state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
    XCTAssertTrue(state.alignSelectedAnnotations(.left))
    XCTAssertEqual(state.annotations.map(\.bounds.minX), [100, 100, 100])
    XCTAssertFalse(state.availableAlignmentActions.contains(.left))
    XCTAssertFalse(state.alignSelectedAnnotations(.left))
    state.undo()
    XCTAssertEqual(state.annotations.map(\.bounds), before)
    XCTAssertFalse(state.canUndo)
  }

  func testDistributeNeedsThreeItems() throws {
    let (state, _) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 50, 30), box(200, 200, 20, 20)]
    state.setSelectedAnnotationIds(Set(state.annotations.prefix(2).map(\.id)))
    XCTAssertTrue(state.canShowAlignmentActions)
    XCTAssertFalse(state.availableAlignmentActions.contains(.distributeHorizontally))
    state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
    XCTAssertTrue(state.availableAlignmentActions.contains(.distributeHorizontally))
    state.setSelectedAnnotationIds([state.annotations[0].id])
    XCTAssertFalse(state.canShowAlignmentActions)
  }

  func testRotatedItemsAlignByVisibleBounds() throws {
    let (state, _) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(250, 480, 100, 40, degrees: 90), box(400, 600, 90, 30, degrees: 30)]
    state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
    XCTAssertTrue(state.alignSelectedAnnotations(.left))
    for item in state.annotations {
      XCTAssertEqual(item.alignmentBounds.minX, 100, accuracy: 0.001)
    }
    XCTAssertEqual(state.annotations.map(\.properties.rotationDegrees), [0, 90, 30])
  }

  func testRotatedOvalUsesItsCurveNotItsCorners() {
    let circle = AnnotationItem(
      type: .oval, bounds: CGRect(x: 0, y: 0, width: 100, height: 100),
      properties: AnnotationProperties(rotationDegrees: 45)
    )
    XCTAssertEqual(circle.alignmentBounds.width, 100, accuracy: 0.001)
  }

  func testAlignMovesCalloutTailButNotMagnifierSource() throws {
    let (state, _) = try makeCanvas()
    var callout = AnnotationItem(
      type: .text("Note"), bounds: CGRect(x: 300, y: 300, width: 100, height: 40), properties: AnnotationProperties()
    )
    callout.properties.textPresentation = .callout
    callout.properties.calloutTailTarget = CGPoint(x: 480, y: 200)
    let source = CGPoint(x: 700, y: 700)
    let magnifier = AnnotationItem(
      type: .magnifier(MagnifierGeometry(sourceCenter: source, zoom: 2)),
      bounds: CGRect(x: 500, y: 500, width: 90, height: 90), properties: AnnotationProperties()
    )
    state.annotations = [box(100, 100, 80, 40), callout, magnifier]
    state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
    state.alignSelectedAnnotations(.left)
    XCTAssertEqual(state.annotations[1].properties.calloutTailTarget?.x ?? 0, 280, accuracy: 0.001)
    XCTAssertEqual(state.annotations[2].type.magnifierGeometry?.sourceCenter, source)
  }

  func testItemsAlreadyInPlaceStayCutByCrop() throws {
    let (state, _) = try makeCanvas()
    // The first item sticks out of the crop on the right and is already leftmost.
    let cut = box(300, 100, 400, 40)
    let inside = box(350, 300, 60, 30)
    state.annotations = [cut, inside]
    state.beginCropInteraction()
    state.updateCropRect(CGRect(x: 200, y: 0, width: 300, height: 800))
    state.applyCrop()
    XCTAssertNil(state.autoExpandedCanvasRect)
    state.setSelectedAnnotationIds([cut.id, inside.id])
    XCTAssertTrue(state.alignSelectedAnnotations(.left))
    XCTAssertEqual(state.annotations[1].bounds.minX, 300)
    XCTAssertNil(state.autoExpandedCanvasRect, "an untouched item must not grow the canvas back")
  }

  func testCroppedOutItemsAreNotTargetsButCropEdgeIs() throws {
    let (state, canvas) = try makeCanvas()
    let crop = CGRect(x: 200, y: 0, width: 300, height: 800)
    state.annotations = [box(600, 100, 100, 40), box(300, 500, 53, 31)]
    state.beginCropInteraction()
    state.updateCropRect(crop)
    state.applyCrop()
    state.selectedTool = .selection
    canvas.canvasBounds = crop
    canvas.frame.size = crop.size
    // Canvas-local x is image x - 200. The left edge lands 4 points inside the crop.
    drag(canvas, from: CGPoint(x: 120, y: 510), by: CGVector(dx: -96, dy: 0))
    XCTAssertEqual(state.annotations[1].bounds.minX, 200, accuracy: 0.001)
    // 3 points off the hidden item's bottom edge.
    drag(canvas, from: CGPoint(x: 20, y: 510), by: CGVector(dx: 60, dy: -397))
    XCTAssertEqual(state.annotations[1].bounds.minY, 103, accuracy: 0.001)
  }

  // MARK: - Context menu

  func testContextMenuListsCommandsForMultiSelection() throws {
    let (state, canvas) = try makeCanvas()
    state.annotations = [box(100, 100, 80, 40), box(300, 500, 50, 30)]
    state.setSelectedAnnotationIds(Set(state.annotations.map(\.id)))
    let menu = NSMenu()
    canvas.appendArrangeItems(to: menu)
    let items = try XCTUnwrap(menu.items.last?.submenu?.items)
    let align = try XCTUnwrap(items.first { $0.title == L10n.AnnotateAlign.left })
    XCTAssertTrue(align.isEnabled)
    XCTAssertEqual(items.first { $0.title == L10n.AnnotateAlign.distributeVertically }?.isEnabled, false)
    XCTAssertTrue(AnnotateAlignmentAction.allCases.allSatisfy {
      NSImage(systemSymbolName: $0.symbolName, accessibilityDescription: nil) != nil
    })
  }

  // MARK: - Configuration

  func testSettingRoundTripsThroughConfig() throws {
    let defaults = UserDefaultsFactory.make()
    func exported() throws -> Bool? {
      try SimpleTOMLParser.parse(SnapzyConfigurationExporter.exportTOML(defaults: defaults))
        .value(at: "annotate", "alignment_guides")?.boolValue
    }
    XCTAssertEqual(try exported(), true)
    let result = SnapzyConfigurationImporter.importTOML(
      "schema_version = 1\n[annotate]\nalignment_guides = false\n", defaults: defaults
    )
    XCTAssertFalse(result.hasErrors)
    XCTAssertEqual(try exported(), false)
    XCTAssertEqual(
      try SimpleTOMLParser.parse(SnapzyConfigurationDefaultDocument.toml())
        .value(at: "annotate", "alignment_guides")?.boolValue,
      true
    )
  }
}
