//
//  CompareViewport.swift
//  Snapzy
//
//  Zoom and pan of the compare canvas. One viewport drives every pane, which is what
//  keeps Side by Side linked.
//

import CoreGraphics

/// Geometry in top-left coordinates. `contentSize` is in image pixels, everything else in points.
nonisolated struct CompareViewport: Equatable, Sendable {
  private enum Placement: Equatable {
    /// Whole capture visible; follows window resizes.
    case fit
    /// Initial view of a long capture: full width, starting at the top.
    case fitWidth
    /// The user zoomed.
    case free
  }

  /// Same margin as the Annotate canvas. It also keeps the corner labels off a fitted capture.
  static let margin: CGFloat = 40
  /// Fitting a long scrolling capture leaves an unreadable sliver. When filling the width would
  /// show it this many times larger, the window opens that way instead.
  private static let longCaptureRatio: CGFloat = 2.5

  private(set) var paneSize: CGSize = .zero
  private(set) var contentSize: CGSize = .zero
  private(set) var backingScale: CGFloat = 2
  /// Points per image pixel.
  private(set) var scale: CGFloat = 1
  /// Offset of the content's center from the pane's center.
  private(set) var pan: CGSize = .zero
  private var placement: Placement = .fit
  private var isPlaced = false

  // MARK: - Derived

  /// One image pixel on one screen pixel.
  var actualPixelScale: CGFloat {
    1 / max(backingScale, 1)
  }

  /// Never enlarges, like Annotate.
  var fitScale: CGFloat {
    guard isMeasurable else { return actualPixelScale }
    let available = availableSize
    return min(available.width / contentSize.width, available.height / contentSize.height, actualPixelScale)
  }

  private var fitWidthScale: CGFloat {
    min(availableSize.width / max(contentSize.width, 1), actualPixelScale)
  }

  private var availableSize: CGSize {
    CGSize(
      width: max(paneSize.width - Self.margin * 2, 1),
      height: max(paneSize.height - Self.margin * 2, 1)
    )
  }

  private var isMeasurable: Bool {
    paneSize.width > 0 && paneSize.height > 0 && contentSize.width > 0 && contentSize.height > 0
  }

  /// Up to 1600 %, and always at least 4x the fitted size.
  var scaleRange: ClosedRange<CGFloat> {
    let fit = fitScale
    return (fit * 0.25) ... max(actualPixelScale * 16, fit * 4)
  }

  var isFit: Bool {
    placement == .fit
  }

  var displayedPercent: Int {
    Int((scale * backingScale * 100).rounded())
  }

  /// The content's frame inside the pane.
  var contentFrame: CGRect {
    let size = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
    return CGRect(
      x: (paneSize.width - size.width) / 2 + pan.width,
      y: (paneSize.height - size.height) / 2 + pan.height,
      width: size.width,
      height: size.height
    )
  }

  var canPan: Bool {
    overflow.width > 0.5 || overflow.height > 0.5
  }

  private var overflow: CGSize {
    CGSize(
      width: max((contentSize.width * scale - paneSize.width) / 2, 0),
      height: max((contentSize.height * scale - paneSize.height) / 2, 0)
    )
  }

  // MARK: - Changes

  mutating func setContent(size: CGSize) {
    contentSize = size
    isPlaced = false
    placeIfNeeded()
  }

  mutating func setPane(size: CGSize, backingScale newBackingScale: CGFloat) {
    guard size != paneSize || newBackingScale != backingScale else { return }
    // Keep the zoom percentage when the window moves between a Retina and a non-Retina display.
    if isPlaced, newBackingScale > 0 {
      scale *= backingScale / newBackingScale
    }
    backingScale = max(newBackingScale, 1)
    paneSize = size
    guard isPlaced else {
      placeIfNeeded()
      return
    }
    switch placement {
    case .fit: fit()
    case .fitWidth: applyFitWidth(keepingPosition: true)
    case .free: applyScale(scale, anchor: CGPoint(x: size.width / 2, y: size.height / 2))
    }
  }

  private mutating func placeIfNeeded() {
    guard !isPlaced, isMeasurable else { return }
    isPlaced = true
    if contentSize.height > contentSize.width, fitWidthScale > fitScale * Self.longCaptureRatio {
      applyFitWidth(keepingPosition: false)
    } else {
      fit()
    }
  }

  mutating func fit() {
    placement = .fit
    scale = fitScale
    pan = .zero
  }

  private mutating func applyFitWidth(keepingPosition: Bool) {
    placement = .fitWidth
    if keepingPosition {
      applyScale(fitWidthScale, anchor: CGPoint(x: paneSize.width / 2, y: Self.margin))
    } else {
      scale = fitWidthScale
      pan = CGSize(width: 0, height: Self.margin + (contentSize.height * scale - paneSize.height) / 2)
      clampPan()
    }
  }

  /// Zooms while keeping the image point under `anchor` (pane coordinates) in place.
  mutating func zoom(to newScale: CGFloat, anchor: CGPoint? = nil) {
    guard isMeasurable else { return }
    placement = .free
    applyScale(newScale, anchor: anchor ?? CGPoint(x: paneSize.width / 2, y: paneSize.height / 2))
  }

  mutating func zoom(by factor: CGFloat, anchor: CGPoint? = nil) {
    guard factor.isFinite, factor > 0 else { return }
    zoom(to: scale * factor, anchor: anchor)
  }

  mutating func zoom(toPercent percent: Int) {
    zoom(to: CGFloat(percent) / 100 / backingScale)
  }

  mutating func zoomToActualPixels() {
    zoom(to: actualPixelScale)
  }

  mutating func pan(by delta: CGSize) {
    pan.width += delta.width
    pan.height += delta.height
    clampPan()
  }

  private mutating func applyScale(_ newScale: CGFloat, anchor: CGPoint) {
    let clamped = min(max(newScale, scaleRange.lowerBound), scaleRange.upperBound)
    let frame = contentFrame
    let imagePoint = CGPoint(x: (anchor.x - frame.minX) / scale, y: (anchor.y - frame.minY) / scale)
    scale = clamped
    pan.width = anchor.x - imagePoint.x * scale + (contentSize.width * scale - paneSize.width) / 2
    pan.height = anchor.y - imagePoint.y * scale + (contentSize.height * scale - paneSize.height) / 2
    clampPan()
  }

  /// Same rule as Annotate: an axis pans only when it overflows, plus 10 % of the pane.
  private mutating func clampPan() {
    let overflow = overflow
    let maxX = overflow.width > 0 ? overflow.width + paneSize.width * 0.1 : 0
    let maxY = overflow.height > 0 ? overflow.height + paneSize.height * 0.1 : 0
    pan.width = min(max(pan.width, -maxX), maxX)
    pan.height = min(max(pan.height, -maxY), maxY)
  }
}
