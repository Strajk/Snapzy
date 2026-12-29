//
//  AnnotateAlignmentGuideRenderer.swift
//  Snapzy
//
//  Draws alignment guides on the canvas' preview layer. Editor-only: never part
//  of an export.
//

import AppKit

enum AnnotateAlignmentGuideRenderer {
  private static let lineWidth: CGFloat = 1
  /// White edge that keeps the line readable on content of the same color.
  private static let haloWidth: CGFloat = 2.5
  private static let gapTickLength: CGFloat = 8

  /// `context` is in image coordinates; `metrics` keeps strokes constant on screen.
  static func draw(
    _ guides: AnnotateAlignmentGuides,
    canvas: CGRect,
    metrics: AnnotateSelectionChromeMetrics,
    in context: CGContext
  ) {
    guard !guides.isEmpty else { return }
    let path = CGMutablePath()
    for line in guides.lines {
      addSegment(line.axis.cross, from: line.crossMin, to: line.crossMax, at: line.position, to: path, within: canvas)
    }

    context.saveGState()
    defer { context.restoreGState() }
    let color = NSColor.systemPink
    let halfTick = metrics.imageLength(forScreenPoints: gapTickLength) / 2
    context.setFillColor(color.withAlphaComponent(0.16).cgColor)
    for gap in guides.gaps {
      let band = gap.axis == .x
        ? CGRect(x: gap.start, y: gap.crossMin, width: gap.length, height: gap.crossMax - gap.crossMin)
        : CGRect(x: gap.crossMin, y: gap.start, width: gap.crossMax - gap.crossMin, height: gap.length)
      context.fill(band)
      let middle = (gap.crossMin + gap.crossMax) / 2
      addSegment(gap.axis, from: gap.start, to: gap.end, at: middle, to: path, within: canvas)
      for end in [gap.start, gap.end] {
        addSegment(gap.axis.cross, from: middle - halfTick, to: middle + halfTick, at: end, to: path, within: canvas)
      }
    }

    context.setLineCap(.butt)
    context.setLineDash(phase: 0, lengths: [])
    for (width, stroke) in [
      (haloWidth, NSColor.white.withAlphaComponent(0.6)),
      (lineWidth, color),
    ] {
      context.addPath(path)
      context.setLineWidth(metrics.imageLength(forScreenPoints: width))
      context.setStrokeColor(stroke.cgColor)
      context.strokePath()
    }
  }

  /// A segment running along `axis` at `position` on the other axis, cut to the canvas.
  private static func addSegment(
    _ axis: AnnotateAlignmentAxis,
    from start: CGFloat,
    to end: CGFloat,
    at position: CGFloat,
    to path: CGMutablePath,
    within canvas: CGRect
  ) {
    switch axis {
    case .x:
      path.move(to: CGPoint(x: max(start, canvas.minX), y: position))
      path.addLine(to: CGPoint(x: min(end, canvas.maxX), y: position))
    case .y:
      path.move(to: CGPoint(x: position, y: max(start, canvas.minY)))
      path.addLine(to: CGPoint(x: position, y: min(end, canvas.maxY)))
    }
  }
}
