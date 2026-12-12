//
//  AnnotateFontCatalogTests.swift
//  SnapzyTests
//
//  Curated font catalog resolution, matching, and weight toggling.
//

import AppKit
import XCTest
@testable import Snapzy

final class AnnotateFontCatalogTests: XCTestCase {
  func testDefaultStoredNameResolvesToSystemFont() {
    let font = AnnotateFontCatalog.font(named: AnnotateFontCatalog.defaultStoredName, size: 18)
    let system = NSFont.systemFont(ofSize: 18)

    XCTAssertEqual(font.pointSize, 18)
    XCTAssertEqual(font.fontName, system.fontName)
  }

  func testUnknownPostScriptNameStillLoadsWhenInstalled() {
    let font = AnnotateFontCatalog.font(named: "Helvetica", size: 20)

    XCTAssertEqual(font.fontName, "Helvetica")
    XCTAssertEqual(font.pointSize, 20)
  }

  func testMissingNameFallsBackToSystemFont() {
    let font = AnnotateFontCatalog.font(named: "DefinitelyNotARealFont-Regular", size: 16)
    XCTAssertEqual(font.fontName, NSFont.systemFont(ofSize: 16).fontName)
  }

  func testNilNameFallsBackToSystemFont() {
    let font = AnnotateFontCatalog.font(named: nil, size: 14)
    XCTAssertEqual(font.fontName, NSFont.systemFont(ofSize: 14).fontName)
  }

  func testMatchMapsSFProAliases() throws {
    let regular = try XCTUnwrap(AnnotateFontCatalog.match("SF Pro"))
    XCTAssertEqual(regular.family.id, "sf-pro")
    XCTAssertFalse(regular.isBold)

    let bold = try XCTUnwrap(AnnotateFontCatalog.match("SFPro-Bold"))
    XCTAssertEqual(bold.family.id, "sf-pro")
    XCTAssertTrue(bold.isBold)
  }

  func testMatchMapsHelveticaNeueFaces() throws {
    let regular = try XCTUnwrap(AnnotateFontCatalog.match("HelveticaNeue"))
    XCTAssertEqual(regular.family.displayName, "Helvetica Neue")
    XCTAssertFalse(regular.isBold)

    let bold = try XCTUnwrap(AnnotateFontCatalog.match("HelveticaNeue-Bold"))
    XCTAssertEqual(bold.family.id, regular.family.id)
    XCTAssertTrue(bold.isBold)
  }

  func testToggleBoldSwitchesStoredCatalogName() {
    XCTAssertEqual(AnnotateFontCatalog.togglingBold(of: "SF Pro"), "SFPro-Bold")
    XCTAssertEqual(AnnotateFontCatalog.togglingBold(of: "SFPro-Bold"), "SF Pro")
    XCTAssertEqual(AnnotateFontCatalog.togglingBold(of: "HelveticaNeue"), "HelveticaNeue-Bold")
  }

  func testImpactDoesNotOfferBold() throws {
    let impact = try XCTUnwrap(AnnotateFontCatalog.families.first { $0.id == "impact" })
    XCTAssertTrue(impact.isAvailable)
    XCTAssertFalse(impact.supportsBold)
    XCTAssertNil(AnnotateFontCatalog.togglingBold(of: "Impact"))
  }

  func testSelectingFamilyPreservesBoldWhenPossible() throws {
    let helvetica = try XCTUnwrap(AnnotateFontCatalog.families.first { $0.id == "helvetica-neue" })
    XCTAssertTrue(helvetica.supportsBold)

    XCTAssertEqual(
      AnnotateFontCatalog.selecting(helvetica, preservingWeightOf: "SFPro-Bold"),
      "HelveticaNeue-Bold"
    )
    XCTAssertEqual(
      AnnotateFontCatalog.selecting(helvetica, preservingWeightOf: "SF Pro"),
      "HelveticaNeue"
    )
  }

  func testAvailableFamiliesExcludeMissingNamedFaces() {
    XCTAssertFalse(AnnotateFontCatalog.availableFamilies.isEmpty)
    XCTAssertTrue(AnnotateFontCatalog.availableFamilies.allSatisfy(\.isAvailable))
    XCTAssertTrue(AnnotateFontCatalog.availableFamilies.contains { $0.id == "sf-pro" })
  }

  func testGroupedFamiliesKeepCategoryOrder() {
    let groups = AnnotateFontCatalog.groupedAvailableFamilies()
    XCTAssertEqual(groups.map(\.category), groups.map(\.category).filter { category in
      AnnotateFontCatalog.Category.allCases.contains(category)
    })
    XCTAssertEqual(Set(groups.map(\.category)).count, groups.count)
    XCTAssertTrue(groups.contains { $0.category == .sans })
  }

  func testNewYorkAndSFMonoResolveThroughSystemDesigns() {
    let serif = AnnotateFontCatalog.font(named: "New York", size: 18)
    let mono = AnnotateFontCatalog.font(named: "SF Mono", size: 18)
    let system = NSFont.systemFont(ofSize: 18)

    XCTAssertNotEqual(serif.fontName, system.fontName)
    XCTAssertNotEqual(mono.fontName, system.fontName)
    XCTAssertEqual(serif.pointSize, 18)
    XCTAssertEqual(mono.pointSize, 18)
  }

  func testDisplayNamePrefersFamilyLabel() {
    XCTAssertEqual(AnnotateFontCatalog.displayName(for: "SF Pro"), "SF Pro")
    XCTAssertEqual(AnnotateFontCatalog.displayName(for: "HelveticaNeue-Bold"), "Helvetica Neue")
    XCTAssertEqual(AnnotateFontCatalog.displayName(for: "MarkerFelt-Thin"), "Marker Felt")
  }

  func testAllowlistIncludesInstalledPersonalFontsAndSkipsMissingFamilies() {
    XCTAssertTrue(AnnotateFontCatalog.availableFamilies.allSatisfy(\.isAvailable))
    XCTAssertFalse(AnnotateFontCatalog.families.contains { $0.sourceFamilyName == "DefinitelyNotAFont" })

    if NSFont(name: "Graphik-Regular", size: 16) != nil {
      XCTAssertTrue(AnnotateFontCatalog.availableFamilies.contains { $0.id == "graphik" })
    } else {
      XCTAssertFalse(AnnotateFontCatalog.families.contains { $0.id == "graphik" })
    }

    if NSFont(name: "Hack-Regular", size: 16) != nil {
      XCTAssertTrue(AnnotateFontCatalog.availableFamilies.contains { $0.id == "hack" })
    } else {
      XCTAssertFalse(AnnotateFontCatalog.families.contains { $0.id == "hack" })
    }
  }

  func testInstalledFamilyResolvesRegularAndBoldFromThisMac() throws {
    let helvetica = try XCTUnwrap(AnnotateFontCatalog.families.first { $0.id == "helvetica-neue" })
    XCTAssertEqual(helvetica.regular.storedName, "HelveticaNeue")
    XCTAssertEqual(helvetica.bold?.storedName, "HelveticaNeue-Bold")
    XCTAssertEqual(helvetica.sourceFamilyName, "Helvetica Neue")
  }
}
