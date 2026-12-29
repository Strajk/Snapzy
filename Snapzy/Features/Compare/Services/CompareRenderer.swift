//
//  CompareRenderer.swift
//  Snapzy
//
//  Draws captures and their difference. The window and the exported image share this code,
//  so what is copied is what was on screen.
//

import Accelerate
import AppKit

nonisolated struct CompareStyle: Equatable, Sendable {
  var isDark: Bool

  private func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }

  var background: CGColor {
    isDark ? color(0.11, 0.11, 0.12) : color(0.91, 0.91, 0.93)
  }

  var label: CGColor {
    isDark ? color(1, 1, 1, 0.92) : color(0, 0, 0, 0.86)
  }

  /// Laid over the capture so the highlight stands out while the context stays readable.
  var dim: CGColor {
    isDark ? color(0.07, 0.07, 0.08, 0.74) : color(1, 1, 1, 0.76)
  }

  var highlight: CGColor {
    isDark ? color(1, 0.27, 0.52) : color(0.91, 0.05, 0.36)
  }

  /// The area only one capture covers. Translucent: it is one solid block, and what it holds
  /// is often the thing to look at.
  var uncovered: CGColor {
    isDark ? color(1, 0.27, 0.52, 0.42) : color(0.91, 0.05, 0.36, 0.34)
  }
}

/// All functions expect a y-down context.
nonisolated enum CompareRenderer {
  /// Maps image pixels to the context: `origin` is the shared top-left corner, `scale` the
  /// context units per image pixel, `deviceScale` the output pixels per context unit.
  struct Placement: Sendable {
    var origin: CGPoint
    var scale: CGFloat
    var deviceScale: CGFloat

    var density: CGFloat {
      scale * deviceScale
    }

    func rect(width: Int, height: Int) -> CGRect {
      CGRect(x: origin.x, y: origin.y, width: CGFloat(width) * scale, height: CGFloat(height) * scale)
    }
  }

  // MARK: - Capture

  static func draw(_ image: CompareImage, at placement: Placement, clip: CGRect, in context: CGContext) {
    let frame = placement.rect(width: image.width, height: image.height)
    // The smallest copy that still has a pixel for every output pixel.
    let level = levelIndex(for: placement.density, count: image.levels.count, roundingUp: false)
    let pixels = image.levels[level]
    let cell = CGSize(width: frame.width / CGFloat(pixels.width), height: frame.height / CGFloat(pixels.height))
    guard
      let visible = visibleCells(frame: frame, cell: cell, width: pixels.width, height: pixels.height, clip: clip),
      let cropped = pixels.image.cropping(to: visible)
    else { return }

    context.saveGState()
    context.clip(to: clip)
    // Whole pixels at 1:1 and from 200 %, where the point is to see single pixels.
    let density = placement.density
    context.interpolationQuality = abs(density - 1) < 0.001 || density >= 2 ? .none : .medium
    drawUpright(cropped, in: rect(of: visible, cell: cell, origin: frame.origin), context: context)
    context.restoreGState()
  }

  // MARK: - Difference

  /// The newer capture, dimmed, with changes on top. `difference` is `nil` while it is computed.
  static func drawDifference(
    of pair: ComparePair,
    difference: CompareDifference?,
    top: CompareImage,
    threshold: Int,
    at placement: Placement,
    clip: CGRect,
    style: CompareStyle,
    in context: CGContext
  ) {
    // Both, so an area that only the other capture covers shows its content too.
    let isTopNewer = top.pixels === pair.newer.pixels
    let bottom = isTopNewer ? pair.older : pair.newer
    context.saveGState()
    context.clip(to: clip)
    let topFrame = placement.rect(width: top.width, height: top.height)
    let bottomFrame = placement.rect(width: bottom.width, height: bottom.height)

    // Not under the top capture, where it would shine through transparent pixels.
    context.saveGState()
    context.clip(to: [rightOf(topFrame, within: bottomFrame), below(topFrame, within: bottomFrame)])
    draw(bottom, at: placement, clip: clip, in: context)
    context.restoreGState()
    draw(top, at: placement, clip: clip, in: context)

    let union = topFrame.union(bottomFrame)
    context.setFillColor(style.dim)
    context.fill(union.intersection(clip))

    if let difference {
      context.setFillColor(style.uncovered)
      for (inner, outer) in [(topFrame, bottomFrame), (bottomFrame, topFrame)] {
        context.fill(rightOf(inner, within: outer))
        context.fill(below(inner, within: outer))
      }
      context.setFillColor(style.highlight)
      drawHighlight(difference, threshold: threshold, at: placement, clip: clip, in: context)
    }
    context.restoreGState()
  }

  /// The part of `outer` to the right of `inner`, down to the bottom of `inner`.
  private static func rightOf(_ inner: CGRect, within outer: CGRect) -> CGRect {
    guard outer.maxX > inner.maxX else { return .zero }
    return CGRect(
      x: inner.maxX, y: outer.minY,
      width: outer.maxX - inner.maxX, height: min(inner.height, outer.height)
    )
  }

  /// The part of `outer` below `inner`, across its full width. Does not overlap `rightOf`,
  /// so a translucent fill never doubles up in the corner.
  private static func below(_ inner: CGRect, within outer: CGRect) -> CGRect {
    guard outer.maxY > inner.maxY else { return .zero }
    return CGRect(x: outer.minX, y: inner.maxY, width: outer.width, height: outer.maxY - inner.maxY)
  }

  private static func drawHighlight(
    _ difference: CompareDifference,
    threshold: Int,
    at placement: Placement,
    clip: CGRect,
    in context: CGContext
  ) {
    // Rounded up to cells of at least one output pixel: a smaller cell would be averaged or
    // skipped, and a one-pixel change would vanish when zoomed out.
    let level = levelIndex(for: placement.density, count: difference.levels.count, roundingUp: true)
    let plane = difference.levels[level]
    let side = placement.scale * CGFloat(1 << level)
    let cell = CGSize(width: side, height: side)
    let base = difference.levels[0]
    let covered = placement.rect(width: base.width, height: base.height)
    guard
      let visible = visibleCells(
        frame: covered, cell: cell, width: plane.width, height: plane.height, clip: clip
      ),
      let mask = highlightMask(plane, cells: visible, threshold: threshold)
    else { return }

    context.saveGState()
    // The last cell of an odd-sized plane is only partly covered.
    context.clip(to: covered)
    context.interpolationQuality = .none
    drawUpright(mask, in: rect(of: visible, cell: cell, origin: covered.origin), context: context)
    context.restoreGState()
  }

  /// An image mask that paints where the difference exceeds `threshold`.
  private static func highlightMask(_ plane: CompareDifference.Plane, cells: CGRect, threshold: Int) -> CGImage? {
    let width = Int(cells.width)
    let height = Int(cells.height)
    guard let output = NSMutableData(length: width * height) else { return nil }
    // Image masks paint where the sample is 0.
    let table = (0 ..< 256).map { UInt8($0 > threshold ? 0 : 255) }
    var source = vImage_Buffer(
      data: plane.data + Int(cells.minY) * plane.width + Int(cells.minX),
      height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: plane.width
    )
    var destination = vImage_Buffer(
      data: output.mutableBytes,
      height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width
    )
    guard
      vImageTableLookUp_Planar8(&source, &destination, table, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
      let provider = CGDataProvider(data: output)
    else { return nil }
    return CGImage(
      maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
      provider: provider, decode: nil, shouldInterpolate: false
    )
  }

  // MARK: - Geometry

  /// Level `n` has 2ⁿ image pixels per cell.
  static func levelIndex(for density: CGFloat, count: Int, roundingUp: Bool) -> Int {
    guard density > 0, density < 1 else { return 0 }
    let exact = -log2(density)
    // The epsilon keeps an exact half or quarter from rounding to the next level.
    let index = roundingUp ? (exact - 0.0001).rounded(.up) : (exact + 0.0001).rounded(.down)
    return min(max(Int(index), 0), count - 1)
  }

  private static func visibleCells(
    frame: CGRect, cell: CGSize, width: Int, height: Int, clip: CGRect
  ) -> CGRect? {
    let visible = frame.intersection(clip)
    guard !visible.isNull, visible.width > 0, visible.height > 0 else { return nil }
    let cells = CGRect(
      x: (visible.minX - frame.minX) / cell.width,
      y: (visible.minY - frame.minY) / cell.height,
      width: visible.width / cell.width,
      height: visible.height / cell.height
    )
    // One extra cell on each side: interpolation at the edge needs its neighbour.
    .integral.insetBy(dx: -1, dy: -1)
    .intersection(CGRect(x: 0, y: 0, width: width, height: height))
    return cells.isNull || cells.isEmpty ? nil : cells
  }

  private static func rect(of cells: CGRect, cell: CGSize, origin: CGPoint) -> CGRect {
    CGRect(
      x: origin.x + cells.minX * cell.width,
      y: origin.y + cells.minY * cell.height,
      width: cells.width * cell.width,
      height: cells.height * cell.height
    )
  }

  /// Core Graphics draws images bottom-up; the contexts here are y-down.
  private static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
  }
}
