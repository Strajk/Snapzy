//
//  AnnotateTextSizeTests.swift
//  SnapzyTests
//

import XCTest
@testable import Snapzy

final class AnnotateTextSizeTests: XCTestCase {
  func testPresetsMatchTheRequestedTypeScale() {
    XCTAssertEqual(
      AnnotateTextSize.presets,
      [10, 13, 16, 20, 24, 30, 36, 48, 72, 96, 144, 216, 288]
    )
  }

  func testClampKeepsEverydayAndDisplaySizes() {
    XCTAssertEqual(AnnotateTextSize.clamped(10), 10)
    XCTAssertEqual(AnnotateTextSize.clamped(24), 24)
    XCTAssertEqual(AnnotateTextSize.clamped(144), 144)
    XCTAssertEqual(AnnotateTextSize.clamped(288), 288)
  }

  func testClampRejectsValuesOutsideTheScale() {
    XCTAssertEqual(AnnotateTextSize.clamped(9), 10)
    XCTAssertEqual(AnnotateTextSize.clamped(400), 288)
  }

  func testSliderValueCapsDisplaySizesSoTheEverydaySliderStaysUsable() {
    XCTAssertEqual(AnnotateTextSize.sliderValue(for: 16), 16)
    XCTAssertEqual(AnnotateTextSize.sliderValue(for: 72), 72)
    XCTAssertEqual(AnnotateTextSize.sliderValue(for: 144), 72)
  }

  func testCatalogRendersDisplayPresetSizes() {
    let font = AnnotateFontCatalog.font(named: "SF Pro", size: 216)
    XCTAssertEqual(font.pointSize, 216)
  }
}
