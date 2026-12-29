//
//  AnnotateState+Alignment.swift
//  Snapzy
//
//  Alignment guide targets and the align / distribute commands.
//

import CoreGraphics
import Foundation

extension AnnotationItem {
  /// What the item lines up by: its body as it looks on the canvas, turned if it
  /// is rotated. Callout tails, counter pointers and magnifier sources point at
  /// something else, so they do not count.
  var alignmentBounds: CGRect {
    if case .highlight = type { return selectionDecorationBounds }
    let box = resizeBounds
    guard let transform = rotationTransform else { return box }
    guard case .oval = type else { return box.applying(transform) }
    // The box around a rotated oval's corners is larger than the oval itself.
    let halfWidth = hypot(transform.a * box.width, transform.c * box.height) / 2
    let halfHeight = hypot(transform.b * box.width, transform.d * box.height) / 2
    return CGRect(x: box.midX - halfWidth, y: box.midY - halfHeight, width: halfWidth * 2, height: halfHeight * 2)
  }
}

extension AnnotateState {
  // MARK: - Guides

  /// Snap targets for a gesture that moves `movingIds`. Items cropped out of view
  /// are left out: lining up with something invisible looks like a glitch.
  func alignmentSnapTargets(excluding movingIds: Set<UUID>) -> AnnotateSnapTargets {
    let visible = (isCombineMode ? effectiveContentBounds : activeAnnotationBounds).standardized
    let items = annotations.compactMap { item -> CGRect? in
      guard !movingIds.contains(item.id) else { return nil }
      let bounds = item.alignmentBounds
      return bounds.intersects(visible) ? bounds : nil
    }
    // The user's own canvas, not the auto-expanded one: that follows the items, so
    // its edges would chase the drag.
    let canvas = isCombineMode ? sourceImageBounds : baseCanvasRect
    let image = canvas != sourceImageBounds && canvas.contains(sourceImageBounds) ? sourceImageBounds : nil
    return AnnotateSnapTargets(items: items, canvas: canvas, image: image)
  }

  // MARK: - Align & distribute

  /// Selected items the commands can move. Images tiled by Auto Stitch own their place.
  private var alignableSelection: [AnnotationItem] {
    guard editingTextAnnotationId == nil, selectedAnnotationIds.count > 1 else { return [] }
    return selectedAnnotations.filter { !isAutoStitchedLayer($0) }
  }

  /// Whether the selection is large enough to show the commands at all.
  var canShowAlignmentActions: Bool {
    alignableSelection.count >= AnnotateAlignmentAction.left.minimumItemCount
  }

  /// Commands that would move something right now.
  var availableAlignmentActions: Set<AnnotateAlignmentAction> {
    let bounds = alignableSelection.map(\.alignmentBounds)
    return Set(AnnotateAlignmentAction.allCases.filter { $0.offsets(for: bounds) != nil })
  }

  /// Aligns or distributes the selection as one undo step. Items move the way a drag
  /// moves them: tails and counter pointers follow, a magnifier keeps its source.
  @discardableResult
  func alignSelectedAnnotations(_ action: AnnotateAlignmentAction) -> Bool {
    let items = alignableSelection
    guard let offsets = action.offsets(for: items.map(\.alignmentBounds)) else { return false }
    saveState()
    for (item, offset) in zip(items, offsets) {
      // Items already in place are not rewritten: one cut by a crop counts toward the
      // canvas again once its geometry changes, even by a rounding error.
      guard abs(offset.dx) > AnnotateSnapTargets.coincidence
        || abs(offset.dy) > AnnotateSnapTargets.coincidence else { continue }
      updateAnnotationBounds(id: item.id, bounds: item.resizeBounds.offsetBy(dx: offset.dx, dy: offset.dy))
    }
    hasUnsavedChanges = true
    DiagnosticLogger.shared.log(
      .debug, .annotate, "Aligned annotations", context: ["action": action.rawValue, "count": "\(items.count)"]
    )
    return true
  }
}
