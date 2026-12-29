//
//  ColorContrast.swift
//  Snapzy
//
//  WCAG 2 contrast between two picked colors, and the nearest text color that passes AA.
//  Pure math on the 8-bit sRGB samples, so a result describes exactly the colors shown.
//

import Foundation

/// A text color on a background color.
nonisolated struct ColorContrastPair: Equatable {
  var foreground: ColorPickerColor
  var background: ColorPickerColor

  var contrast: ColorContrast { ColorContrast(foreground, background) }

  var swapped: ColorContrastPair {
    ColorContrastPair(foreground: background, background: foreground)
  }
}

nonisolated enum ColorContrastRole {
  case foreground
  case background
}

nonisolated enum ColorContrastLevel {
  case aa
  case aaa
}

nonisolated enum ColorContrastUse: CaseIterable {
  case normalText
  case largeText
  case uiComponents

  /// The ratio WCAG 2 asks for (1.4.3, 1.4.6, 1.4.11), or nil where it defines no requirement:
  /// non-text contrast exists at AA only.
  func threshold(for level: ColorContrastLevel) -> Double? {
    switch (self, level) {
    case (.normalText, .aa): return 4.5
    case (.normalText, .aaa): return 7
    case (.largeText, .aa): return 3
    case (.largeText, .aaa): return 4.5
    case (.uiComponents, .aa): return 3
    case (.uiComponents, .aaa): return nil
    }
  }
}

/// A WCAG 2 contrast ratio, from 1 (identical luminance) to 21 (black on white).
nonisolated struct ColorContrast: Equatable {
  let ratio: Double

  init(_ first: ColorPickerColor, _ second: ColorPickerColor) {
    let a = first.relativeLuminance
    let b = second.relativeLuminance
    self.init(ratio: (max(a, b) + 0.05) / (min(a, b) + 0.05))
  }

  init(ratio: Double) {
    // Drops floating-point noise only: black on white can come out as 20.999999999999996, which
    // the truncation below would show as 20.99.
    self.ratio = (ratio * 1e9).rounded() / 1e9
  }

  /// Truncated, never rounded: 4.496 fails AA, and "4.50:1" beside a fail would read as a pass.
  /// Always two decimals with a dot, the notation WCAG tools share.
  var text: String {
    // The nudge undoes binary representation (1.15 * 100 is 114.99999999999999). It is far smaller
    // than the 1e-9 the ratio is kept to, so it cannot lift a failing ratio to its threshold.
    let hundredths = Int((ratio * 100 + 1e-8).rounded(.down))
    return String(format: "%d.%02d:1", hundredths / 100, hundredths % 100)
  }

  /// Nil where WCAG 2 defines no requirement.
  func passes(_ use: ColorContrastUse, _ level: ColorContrastLevel) -> Bool? {
    use.threshold(for: level).map { ratio >= $0 }
  }

  var passesAA: Bool { ratio >= 4.5 }
}

nonisolated extension ColorPickerColor {
  static let black = ColorPickerColor(red: 0, green: 0, blue: 0)
  static let white = ColorPickerColor(red: 255, green: 255, blue: 255)

  /// WCAG 2 relative luminance, 0 (black) to 1 (white).
  var relativeLuminance: Double {
    let (r, g, b) = unitComponents
    return 0.2126 * Self.linearize(r) + 0.7152 * Self.linearize(g) + 0.0722 * Self.linearize(b)
  }

  /// The sRGB color at this OKLCH position, or nil when it lies outside sRGB.
  init?(oklchLightness lightness: Double, chroma: Double, hue: Double) {
    let a = chroma * cos(hue * .pi / 180)
    let b = chroma * sin(hue * .pi / 180)
    let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
    let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
    let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
    let linear = [
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    ]
    // The tolerance keeps colors on the gamut edge (pure red, white) inside after a round trip.
    guard linear.allSatisfy({ $0 >= -1e-4 && $0 <= 1 + 1e-4 }) else { return nil }
    let bytes = linear.map { value -> UInt8 in
      let clamped = min(max(value, 0), 1)
      let encoded = clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1 / 2.4) - 0.055
      return UInt8((encoded * 255).rounded())
    }
    self.init(red: bytes[0], green: bytes[1], blue: bytes[2])
  }
}

// MARK: - Suggestion

/// A text color that passes AA on the same background as a pair that does not.
nonisolated struct ColorContrastSuggestion: Equatable {
  let color: ColorPickerColor
  /// False when no lightness of the original hue passes. `color` is then black or white, and one
  /// of the two always passes: even on the least favorable gray the better one reaches 4.58:1.
  let keepsHue: Bool

  /// Below this OKLCH chroma a color reads as gray, so there is no hue to keep.
  private static let neutralChroma = 0.04
  /// What still counts as the same hue once rounded to 8 bits: very dark and very light shades
  /// have few representable colors, and drift to another hue or to plain gray.
  private static let minimumChroma = 0.01
  private static let hueTolerance = 12.0
  /// Finer than one 8-bit step, so no representable shade is skipped.
  private static let lightnessStep = 0.001

  /// Nil when `pair` already passes AA for normal text.
  static func nearestPassingAA(for pair: ColorContrastPair) -> ColorContrastSuggestion? {
    guard !pair.contrast.passesAA else { return nil }
    let original = pair.foreground.oklch

    func firstPassing(step: Double) -> ColorPickerColor? {
      var lightness = original.lightness + step
      while lightness > -lightnessStep, lightness < 1 + lightnessStep {
        let color = shade(lightness: min(max(lightness, 0), 1), of: original)
        if ColorContrast(color, pair.background).passesAA, keepsHue(color, of: original) {
          return color
        }
        lightness += step
      }
      return nil
    }

    // Lighter and darker can both pass on a mid-tone background: take the smaller visible change.
    let shades = [firstPassing(step: -lightnessStep), firstPassing(step: lightnessStep)].compactMap { $0 }
    if let nearest = shades.min(by: { distance($0, pair.foreground) < distance($1, pair.foreground) }) {
      return ColorContrastSuggestion(color: nearest, keepsHue: true)
    }
    let fallback = [ColorPickerColor.black, .white]
      .filter { ColorContrast($0, pair.background).passesAA }
      .min { distance($0, pair.foreground) < distance($1, pair.foreground) }
    return fallback.map { ColorContrastSuggestion(color: $0, keepsHue: false) }
  }

  /// The original hue at another lightness, with as much of the original chroma as sRGB has there.
  private static func shade(
    lightness: Double,
    of original: (lightness: Double, chroma: Double, hue: Double)
  ) -> ColorPickerColor {
    if let color = ColorPickerColor(oklchLightness: lightness, chroma: original.chroma, hue: original.hue) {
      return color
    }
    var low = 0.0
    var high = original.chroma
    for _ in 0..<16 {
      let middle = (low + high) / 2
      if ColorPickerColor(oklchLightness: lightness, chroma: middle, hue: original.hue) == nil {
        high = middle
      } else {
        low = middle
      }
    }
    return ColorPickerColor(oklchLightness: lightness, chroma: low, hue: original.hue)
      ?? (lightness < 0.5 ? .black : .white)
  }

  private static func keepsHue(
    _ color: ColorPickerColor,
    of original: (lightness: Double, chroma: Double, hue: Double)
  ) -> Bool {
    guard original.chroma >= neutralChroma else { return true }
    let candidate = color.oklch
    let difference = abs(candidate.hue - original.hue)
    return candidate.chroma >= minimumChroma && min(difference, 360 - difference) <= hueTolerance
  }

  /// Distance in OKLab, where equal steps look about equally different.
  private static func distance(_ first: ColorPickerColor, _ second: ColorPickerColor) -> Double {
    let (l1, c1, h1) = first.oklch
    let (l2, c2, h2) = second.oklch
    let a = c1 * cos(h1 * .pi / 180) - c2 * cos(h2 * .pi / 180)
    let b = c1 * sin(h1 * .pi / 180) - c2 * sin(h2 * .pi / 180)
    return ((l1 - l2) * (l1 - l2) + a * a + b * b).squareRoot()
  }
}
