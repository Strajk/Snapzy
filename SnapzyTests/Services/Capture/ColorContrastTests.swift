//
//  ColorContrastTests.swift
//  SnapzyTests
//
//  WCAG 2 contrast and AA suggestion math for the contrast check in Pick Color.
//

import XCTest
@testable import Snapzy

final class ColorContrastTests: XCTestCase {

  // MARK: - Ratio

  func testRatio_matchesReferenceValues() throws {
    XCTAssertEqual(try contrast("#000000", "#FFFFFF").ratio, 21)
    XCTAssertEqual(try contrast("#000000", "#FFFFFF").text, "21.00:1")
    XCTAssertEqual(try contrast("#777777", "#FFFFFF").text, "4.47:1")
    XCTAssertEqual(try contrast("#767676", "#FFFFFF").text, "4.54:1")
    XCTAssertEqual(try contrast("#FF0000", "#FFFFFF").text, "3.99:1")
  }

  func testRatio_isSymmetricAndOneForIdenticalColors() throws {
    XCTAssertEqual(try contrast("#3B82F6", "#1E1B4B"), try contrast("#1E1B4B", "#3B82F6"))
    for hex in ["#000000", "#FFFFFF", "#757575", "#FF8800"] {
      XCTAssertEqual(try contrast(hex, hex).ratio, 1)
      XCTAssertEqual(try contrast(hex, hex).text, "1.00:1")
    }
  }

  func testText_neverRoundsAFailUpToAPass() throws {
    let justShort = ColorContrast(ratio: 4.496)
    XCTAssertEqual(justShort.text, "4.49:1")
    XCTAssertEqual(justShort.passes(.normalText, .aa), false)

    // A real pair: 4.49986… would round to 4.50, the threshold it misses.
    let real = try contrast("#6E54D4", "#EDF090")
    XCTAssertEqual(real.ratio, 4.49986, accuracy: 0.00001)
    XCTAssertEqual(real.text, "4.49:1")
    XCTAssertFalse(real.passesAA)

    XCTAssertEqual(ColorContrast(ratio: 6.99999).text, "6.99:1")
    XCTAssertEqual(ColorContrast(ratio: 2.99999).text, "2.99:1")
  }

  func testText_everyHundredthReadsAsItself() {
    // Hundredths have no exact binary form; truncating must not turn 4.50 into 4.49.
    for hundredths in 100...2100 {
      let text = ColorContrast(ratio: Double(hundredths) / 100).text
      XCTAssertEqual(text, String(format: "%d.%02d:1", hundredths / 100, hundredths % 100))
    }
  }

  func testPasses_atAndJustBelowEveryThreshold() {
    for use in ColorContrastUse.allCases {
      for level in [ColorContrastLevel.aa, .aaa] {
        guard let threshold = use.threshold(for: level) else { continue }
        XCTAssertEqual(ColorContrast(ratio: threshold).passes(use, level), true)
        XCTAssertEqual(ColorContrast(ratio: threshold - 0.0001).passes(use, level), false)
      }
    }
    XCTAssertEqual(ColorContrastUse.normalText.threshold(for: .aa), 4.5)
    XCTAssertEqual(ColorContrastUse.normalText.threshold(for: .aaa), 7)
    XCTAssertEqual(ColorContrastUse.largeText.threshold(for: .aa), 3)
    XCTAssertEqual(ColorContrastUse.largeText.threshold(for: .aaa), 4.5)
    XCTAssertEqual(ColorContrastUse.uiComponents.threshold(for: .aa), 3)
    XCTAssertNil(ColorContrast(ratio: 21).passes(.uiComponents, .aaa))
  }

  // MARK: - OKLCH

  func testOKLCH_roundTripsThroughSRGB() throws {
    for hex in ["#000000", "#FFFFFF", "#FF0000", "#00FF00", "#0000FF", "#FFFF00", "#3B82F6", "#777777", "#123456"] {
      let (lightness, chroma, hue) = try color(hex).oklch
      XCTAssertEqual(ColorPickerColor(oklchLightness: lightness, chroma: chroma, hue: hue)?.hex, hex)
    }
    XCTAssertNil(ColorPickerColor(oklchLightness: 0.5, chroma: 0.4, hue: 150))
  }

  // MARK: - Suggestion

  func testSuggestion_isNilWhenThePairPasses() throws {
    XCTAssertNil(ColorContrastSuggestion.nearestPassingAA(for: try pair("#000000", "#FFFFFF")))
    XCTAssertNil(ColorContrastSuggestion.nearestPassingAA(for: try pair("#767676", "#FFFFFF")))
  }

  func testSuggestion_isTheNearestPassingGray() throws {
    // #767676 is the well-known lightest gray that passes AA on white.
    XCTAssertEqual(try suggestion("#777777", "#FFFFFF").color.hex, "#767676")
    XCTAssertEqual(try suggestion("#FFFFFF", "#FFFFFF").color.hex, "#767676")
    XCTAssertEqual(try suggestion("#000000", "#000000").color.hex, "#757575")
  }

  func testSuggestion_keepsTheHueAndIsTheFirstShadeThatPasses() throws {
    for (text, background) in [("#FF0000", "#FFFFFF"), ("#3B82F6", "#FFFFFF"), ("#F59E0B", "#FFFFFF"), ("#8B5CF6", "#1E1B4B")] {
      let original = try color(text).oklch
      let result = try suggestion(text, background)
      XCTAssertTrue(result.keepsHue)
      XCTAssertTrue(ColorContrast(result.color, try color(background)).passesAA)
      // Barely passing: any further from the original would be a bigger change than needed.
      XCTAssertLessThan(ColorContrast(result.color, try color(background)).ratio, 4.62)
      XCTAssertEqual(result.color.oklch.hue, original.hue, accuracy: 12)
    }
    XCTAssertLessThan(try suggestion("#3B82F6", "#FFFFFF").color.oklch.lightness, try color("#3B82F6").oklch.lightness)
    XCTAssertGreaterThan(try suggestion("#8B5CF6", "#1E1B4B").color.oklch.lightness, try color("#8B5CF6").oklch.lightness)
  }

  func testSuggestion_saysWhenNoShadeOfTheHuePasses() throws {
    let result = try suggestion("#E36520", "#8D6F55")
    XCTAssertFalse(result.keepsHue)
    XCTAssertEqual(result.color, .white)
    XCTAssertTrue(ColorContrast(result.color, try color("#8D6F55")).passesAA)
  }

  func testSuggestion_alwaysPassesForFailingPairs() {
    let steps = stride(from: 0, through: 255, by: 85).map { UInt8($0) }
    let colors = steps.flatMap { r in steps.flatMap { g in steps.map { b in ColorPickerColor(red: r, green: g, blue: b) } } }
    for foreground in colors {
      for background in colors.enumerated().filter({ $0.offset % 5 == 0 }).map(\.element) {
        let pair = ColorContrastPair(foreground: foreground, background: background)
        let result = ColorContrastSuggestion.nearestPassingAA(for: pair)
        XCTAssertEqual(result == nil, pair.contrast.passesAA)
        if let result {
          XCTAssertTrue(ColorContrast(result.color, background).passesAA, "\(foreground.hex) on \(background.hex)")
        }
      }
    }
  }

  // MARK: - Picking and summary

  func testPick_buildsThePairForTheSideBeingPicked() throws {
    let red = try color("#FF0000")
    let white = ColorPickerColor.white
    XCTAssertEqual(
      ColorPickerContrastPick(role: .background, otherColor: red).pair(picking: white),
      ColorContrastPair(foreground: red, background: white)
    )
    XCTAssertEqual(
      ColorPickerContrastPick(role: .foreground, otherColor: red).pair(picking: white),
      ColorContrastPair(foreground: white, background: red)
    )
  }

  func testPick_liveTextNamesTheLevelReached() throws {
    let onWhite = ColorPickerContrastPick(role: .foreground, otherColor: .white)
    XCTAssertEqual(onWhite.liveText(for: .black), "21.00:1  ✓ AAA")
    XCTAssertEqual(onWhite.liveText(for: try color("#767676")), "4.54:1  ✓ AA")
    XCTAssertEqual(onWhite.liveText(for: try color("#777777")), "4.47:1  ✓ \(L10n.ColorContrast.aaLarge)")
    XCTAssertEqual(onWhite.liveText(for: .white), "1.00:1  ✕ \(L10n.ColorContrast.fail)")
  }

  func testSummary_listsColorsRatioAndEveryRequirement() throws {
    let lines = ColorPickerContrastState(pair: try pair("#777777", "#FFFFFF")).summary.components(separatedBy: "\n")
    let pass = L10n.ColorContrast.pass
    let fail = L10n.ColorContrast.fail
    XCTAssertEqual(lines, [
      L10n.ColorContrast.summaryColors(text: "#777777", background: "#FFFFFF"),
      L10n.ColorContrast.summaryRatio("4.47:1"),
      "\(L10n.ColorContrast.normalText): AA \(fail), AAA \(fail)",
      "\(L10n.ColorContrast.largeText): AA \(pass), AAA \(fail)",
      "\(L10n.ColorContrast.uiComponents): AA \(pass)",
    ])
  }

  // MARK: - Helpers

  private func color(_ hex: String) throws -> ColorPickerColor {
    try XCTUnwrap(ColorPickerColor(hex: hex))
  }

  private func pair(_ foreground: String, _ background: String) throws -> ColorContrastPair {
    ColorContrastPair(foreground: try color(foreground), background: try color(background))
  }

  private func contrast(_ first: String, _ second: String) throws -> ColorContrast {
    ColorContrast(try color(first), try color(second))
  }

  private func suggestion(_ foreground: String, _ background: String) throws -> ColorContrastSuggestion {
    try XCTUnwrap(ColorContrastSuggestion.nearestPassingAA(for: try pair(foreground, background)))
  }
}
