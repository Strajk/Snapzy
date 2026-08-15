//
//  AnnotateTextSize.swift
//  Snapzy
//
//  Allowed text/watermark point sizes and the everyday slider range.
//  Large display sizes live on the preset menu — a 10–288 slider
//  cannot resolve 13 vs 16.
//

import CoreGraphics

enum AnnotateTextSize {
  static let presets: [CGFloat] = [
    10, 13, 16, 20, 24, 30, 36, 48, 72, 96, 144, 216, 288,
  ]

  static let range: ClosedRange<CGFloat> = 10 ... 288

  /// Fine-tune range for the slider. Values above this come from presets.
  static let sliderRange: ClosedRange<CGFloat> = 10 ... 72

  static let displayBreakpoint: CGFloat = 72

  static func clamped(_ size: CGFloat) -> CGFloat {
    min(max(size.rounded(), range.lowerBound), range.upperBound)
  }

  static func sliderValue(for size: CGFloat) -> CGFloat {
    min(max(size, sliderRange.lowerBound), sliderRange.upperBound)
  }
}
