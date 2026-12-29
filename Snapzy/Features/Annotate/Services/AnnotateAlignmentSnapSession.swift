//
//  AnnotateAlignmentSnapSession.swift
//  Snapzy
//
//  Alignment guides for one drag or resize gesture on the canvas. Lives next to
//  the canvas' gesture-local copies and publishes nothing, so a drag does not
//  invalidate SwiftUI.
//

import CoreGraphics
import Foundation

struct AnnotateAlignmentSnapSession {
  /// Snap distance in screen points, at any zoom.
  static let screenTolerance: CGFloat = 6
  /// Pointer travel in screen points before anything snaps. Without it a jittery
  /// click on an item that sits a few points off a line would make it jump.
  static let screenActivationDistance: CGFloat = 3

  /// Pointer state shared by every kind of gesture.
  struct Input {
    /// Pointer movement since the press, in image points.
    var travel: CGVector
    /// Image points per screen point (undoes fit scale and zoom).
    var imagePointsPerScreenPoint: CGFloat
    /// ⌘ held: no snapping, whatever else ⌘ does to the gesture.
    var bypass: Bool
  }

  /// What to draw right now; empty while nothing is snapped.
  private(set) var guides = AnnotateAlignmentGuides()

  private var isEnabled: Bool?
  private var isActivated = false
  private var movingBounds: CGRect?
  private var targets: AnnotateSnapTargets?
  private var targetsIncludeOriginals = false

  // MARK: Move

  /// Pointer offset adjusted so the dragged group lines up. `isDuplicating` keeps the
  /// originals as targets: they stay in place and the copy usually belongs beside them.
  mutating func snappedMove(
    _ offset: CGVector,
    originals: [UUID: AnnotationItem],
    isDuplicating: Bool,
    input: Input,
    state: AnnotateState
  ) -> CGVector {
    guides = AnnotateAlignmentGuides()
    guard canSnap(originals, input: input, state: state) else { return offset }

    let group = movingBounds ?? originals.values.reduce(CGRect.null) { $0.union($1.alignmentBounds) }
    movingBounds = group
    guard !group.isNull else { return offset }

    let result = targets(moving: originals, includeOriginals: isDuplicating, state: state).move(
      group.offsetBy(dx: offset.dx, dy: offset.dy),
      tolerance: Self.screenTolerance * input.imagePointsPerScreenPoint
    )
    let snapped = CGVector(dx: offset.dx + result.offset.dx, dy: offset.dy + result.offset.dy)
    if isDuplicating, hypot(snapped.dx, snapped.dy) < AnnotateSnapTargets.coincidence {
      // Exactly on top of the original a copy is invisible, and easy to leave behind.
      return offset
    }
    guides = result.guides
    return snapped
  }

  // MARK: Resize

  /// Bounds for a corner drag with the moving edges snapped. `proposed` is in the item's
  /// unrotated frame, like the canvas' resize math.
  mutating func snappedResize(
    _ proposed: CGRect,
    of original: AnnotationItem,
    handle: ResizeHandle,
    keepsAspect: Bool,
    fromCenter: Bool,
    input: Input,
    state: AnnotateState
  ) -> CGRect {
    guides = AnnotateAlignmentGuides()
    guard let corner = handle.alignmentCorner,
          canSnap([original.id: original], input: input, state: state) else { return proposed }

    var local = proposed
    var keepsAspect = keepsAspect
    switch original.type {
    case .counter:
      // A badge grows in steps around its own center, so its edge cannot land on a line.
      return proposed
    case .stamp:
      // The box follows the content's shape; snap the box that will really be drawn.
      local = original.applyingResizeBounds(proposed).bounds
      keepsAspect = true
    default:
      break
    }

    // Turned by 90° steps the edges are still straight, just on other sides. At any
    // other angle no edge is horizontal or vertical, so there is nothing to line up.
    let degrees = original.type.supportsRotation ? original.properties.rotationDegrees : 0
    let turns = (degrees / 90).rounded()
    guard abs(degrees - turns * 90) < 0.01 else { return proposed }
    let quarterTurns = Int(turns)
    let swapsSides = !quarterTurns.isMultiple(of: 2)

    let result = targets(moving: [original.id: original], includeOriginals: false, state: state).resize(
      swapsSides ? local.turnedOnItsSide : local,
      corner: corner.rotated(quarterTurns: quarterTurns),
      fromCenter: fromCenter,
      keepsAspect: keepsAspect,
      minimumSize: AnnotationResizeGeometry.minimumSize,
      tolerance: Self.screenTolerance * input.imagePointsPerScreenPoint
    )
    guides = result.guides
    return swapsSides ? result.rect.turnedOnItsSide : result.rect
  }

  /// Position for a dragged line or arrow end; `anchor` is the end that stays.
  mutating func snappedEndpoint(
    _ point: CGPoint,
    anchor: CGPoint,
    of original: AnnotationItem,
    input: Input,
    state: AnnotateState
  ) -> CGPoint {
    guides = AnnotateAlignmentGuides()
    guard canSnap([original.id: original], input: input, state: state) else { return point }
    let result = targets(moving: [original.id: original], includeOriginals: false, state: state).point(
      point,
      anchor: anchor,
      tolerance: Self.screenTolerance * input.imagePointsPerScreenPoint
    )
    guides = result.guides
    return result.point
  }

  // MARK: Setup

  private mutating func canSnap(
    _ items: [UUID: AnnotationItem], input: Input, state: AnnotateState
  ) -> Bool {
    guard !input.bypass else { return false }
    if !isActivated {
      let screenTravel = hypot(input.travel.dx, input.travel.dy) / max(input.imagePointsPerScreenPoint, 0.0001)
      guard screenTravel >= Self.screenActivationDistance else { return false }
      isActivated = true
    }
    if let isEnabled { return isEnabled }
    // Combined images are the layout itself and keep their gap snapping (`CombineSnapping`).
    let movesCombinedImage = state.isCombineMode && items.values.contains {
      if case .embeddedImage = $0.type { true } else { false }
    }
    let enabled = state.isAlignmentGuidesEnabled && !movesCombinedImage
    isEnabled = enabled
    return enabled
  }

  /// Built on first use and kept for the gesture; only pressing or releasing Option
  /// mid-drag (originals join or leave the targets) builds them again.
  private mutating func targets(
    moving items: [UUID: AnnotationItem], includeOriginals: Bool, state: AnnotateState
  ) -> AnnotateSnapTargets {
    if let targets, targetsIncludeOriginals == includeOriginals { return targets }
    let built = state.alignmentSnapTargets(excluding: includeOriginals ? [] : Set(items.keys))
    targets = built
    targetsIncludeOriginals = includeOriginals
    return built
  }
}

private extension ResizeHandle {
  var alignmentCorner: AnnotateSnapTargets.Corner? {
    switch self {
    case .topLeft: .init(x: -1, y: 1)
    case .topRight: .init(x: 1, y: 1)
    case .bottomLeft: .init(x: -1, y: -1)
    case .bottomRight: .init(x: 1, y: -1)
    default: nil
    }
  }
}

private extension CGRect {
  /// Width and height swapped around the same center.
  var turnedOnItsSide: CGRect {
    CGRect(x: midX - height / 2, y: midY - width / 2, width: height, height: width)
  }
}
