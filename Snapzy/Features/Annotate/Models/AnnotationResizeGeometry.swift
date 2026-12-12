import CoreGraphics
import Foundation

/// Pure resize math for annotation corner handles.
///
/// Option keeps the original center fixed (standard design-tool "resize from
/// middle"). Command is handled by the canvas: it scales text font size with
/// the box instead of only changing the wrap area.
nonisolated enum AnnotationResizeGeometry {
  static let minimumSize: CGFloat = 20

  static func resizedBounds(
    original: CGRect,
    handle: ResizeHandle,
    currentPoint: CGPoint,
    proportional: Bool,
    fromCenter: Bool
  ) -> CGRect {
    var newBounds = fromCenter
      ? centeredBounds(original: original, handle: handle, currentPoint: currentPoint)
      : anchoredBounds(original: original, handle: handle, currentPoint: currentPoint)

    guard proportional, original.width > 0, original.height > 0 else {
      return newBounds.standardized
    }

    let aspectRatio = original.width / original.height
    if newBounds.width / max(newBounds.height, 1) > aspectRatio {
      newBounds.size.width = newBounds.height * aspectRatio
    } else {
      newBounds.size.height = newBounds.width / aspectRatio
    }

    if fromCenter {
      newBounds.origin.x = original.midX - newBounds.width / 2
      newBounds.origin.y = original.midY - newBounds.height / 2
    } else {
      switch handle {
      case .topLeft:
        newBounds.origin.x = original.maxX - newBounds.width
        newBounds.origin.y = original.minY
      case .topRight:
        newBounds.origin.x = original.minX
        newBounds.origin.y = original.minY
      case .bottomLeft:
        newBounds.origin.x = original.maxX - newBounds.width
        newBounds.origin.y = original.maxY - newBounds.height
      case .bottomRight:
        newBounds.origin.x = original.minX
        newBounds.origin.y = original.maxY - newBounds.height
      default:
        break
      }
    }
    return newBounds.standardized
  }

  /// Font size that keeps glyphs in proportion to a box height change.
  /// Width-only drags leave the point size alone — that is wrap, not scale.
  static func scaledFontSize(
    originalFontSize: CGFloat,
    originalHeight: CGFloat,
    newHeight: CGFloat
  ) -> CGFloat {
    let safeOriginalHeight = max(originalHeight, 0.0001)
    return AnnotateTextSize.clamped(originalFontSize * (newHeight / safeOriginalHeight))
  }

  private static func anchoredBounds(
    original: CGRect,
    handle: ResizeHandle,
    currentPoint: CGPoint
  ) -> CGRect {
    var newBounds = original

    switch handle {
    case .topLeft:
      let clampedX = min(currentPoint.x, original.maxX - minimumSize)
      let clampedY = max(currentPoint.y, original.minY + minimumSize)
      newBounds.origin.x = clampedX
      newBounds.size.width = original.maxX - clampedX
      newBounds.size.height = clampedY - original.minY
    case .topRight:
      let clampedX = max(currentPoint.x, original.minX + minimumSize)
      let clampedY = max(currentPoint.y, original.minY + minimumSize)
      newBounds.size.width = clampedX - original.minX
      newBounds.size.height = clampedY - original.minY
    case .bottomLeft:
      let clampedX = min(currentPoint.x, original.maxX - minimumSize)
      let clampedY = min(currentPoint.y, original.maxY - minimumSize)
      newBounds.origin.x = clampedX
      newBounds.origin.y = clampedY
      newBounds.size.width = original.maxX - clampedX
      newBounds.size.height = original.maxY - clampedY
    case .bottomRight:
      let clampedX = max(currentPoint.x, original.minX + minimumSize)
      let clampedY = min(currentPoint.y, original.maxY - minimumSize)
      newBounds.origin.y = clampedY
      newBounds.size.width = clampedX - original.minX
      newBounds.size.height = original.maxY - clampedY
    default:
      break
    }

    return newBounds
  }

  /// Mirror the dragged corner around the original center so the opposite
  /// corner travels the same distance. The handle stays on its original side
  /// of the center — boxes do not flip.
  private static func centeredBounds(
    original: CGRect,
    handle: ResizeHandle,
    currentPoint: CGPoint
  ) -> CGRect {
    let halfMin = minimumSize / 2
    let halfWidth: CGFloat
    let halfHeight: CGFloat

    switch handle {
    case .topLeft:
      halfWidth = max(original.midX - currentPoint.x, halfMin)
      halfHeight = max(currentPoint.y - original.midY, halfMin)
    case .topRight:
      halfWidth = max(currentPoint.x - original.midX, halfMin)
      halfHeight = max(currentPoint.y - original.midY, halfMin)
    case .bottomLeft:
      halfWidth = max(original.midX - currentPoint.x, halfMin)
      halfHeight = max(original.midY - currentPoint.y, halfMin)
    case .bottomRight:
      halfWidth = max(currentPoint.x - original.midX, halfMin)
      halfHeight = max(original.midY - currentPoint.y, halfMin)
    default:
      return original
    }

    return CGRect(
      x: original.midX - halfWidth,
      y: original.midY - halfHeight,
      width: halfWidth * 2,
      height: halfHeight * 2
    )
  }
}
