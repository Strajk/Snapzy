//
//  SnapzyConfigurationCardActionShortcutsTests.swift
//  SnapzyTests
//
//  TOML round-trip coverage for Quick Access card action shortcuts. The exported
//  key token must be one the importer accepts — ⌘⌫ (delete) exports as "⌫", which
//  the parser previously rejected.
//

import Carbon.HIToolbox
import XCTest
@testable import Snapzy

@MainActor
final class SnapzyConfigurationCardActionShortcutsTests: XCTestCase {

  func testActivationAndFocusKeyRoundTripAndInvalidModesFail() throws {
    let store = QuickAccessActionShortcutStore.shared
    let original = (store.activation, store.focusShortcut, store.overrides[.copy])
    defer {
      store.activation = original.0
      store.focusShortcut = original.1
      store.setActivation(original.2, for: .copy)
    }
    let defaults = UserDefaultsFactory.make()
    let source = """
    schema_version = 1
    [shortcuts.quick_access.focus_card]
    key = "J"
    modifiers = ["control", "option"]
    [shortcuts.quick_access.card_actions]
    activation = "focus"
    [shortcuts.quick_access.card_actions.copy]
    activation = "visible"
    """
    let result = SnapzyConfigurationImporter.importTOML(source, defaults: defaults)
    XCTAssertFalse(result.hasErrors)
    XCTAssertEqual(store.activation(for: .copy), .visible)
    XCTAssertEqual(store.activation, .focus)
    let doc = try SimpleTOMLParser.parse(SnapzyConfigurationExporter.exportTOML(defaults: defaults))
    let root = ["shortcuts", "quick_access"]
    XCTAssertEqual(doc.value(at: root + ["focus_card", "key"])?.stringValue, "J")
    XCTAssertEqual(doc.value(at: root + ["card_actions", "activation"])?.stringValue, "focus")
    XCTAssertEqual(doc.value(at: root + ["card_actions", "copy", "activation"])?.stringValue, "visible")

    let invalid = source.replacingOccurrences(of: "visible", with: "never")
    XCTAssertTrue(SnapzyConfigurationImporter.importTOML(invalid, defaults: defaults).hasErrors)
    let duplicate = source.replacingOccurrences(of: "J", with: "C")
      .replacingOccurrences(of: "control", with: "command")
    XCTAssertTrue(SnapzyConfigurationImporter.importTOML(duplicate, defaults: defaults).hasErrors)
    let reset = source.replacingOccurrences(of: "visible", with: "inherit")
    XCTAssertFalse(SnapzyConfigurationImporter.importTOML(reset, defaults: defaults).hasErrors)
    XCTAssertNil(store.overrides[.copy])
    XCTAssertEqual(store.activation(for: .copy), .focus)
  }

  func testExport_writesEveryCardActionUnderItsConfigKey() throws {
    let source = SnapzyConfigurationExporter.exportTOML(defaults: UserDefaultsFactory.make())
    let document = try SimpleTOMLParser.parse(source)

    XCTAssertNotNil(
      document.value(at: "shortcuts", "quick_access", "card_actions", "enabled")?.boolValue
    )

    for action in QuickAccessActionKind.defaultOrder {
      XCTAssertNotNil(
        document.value(at: "shortcuts", "quick_access", "card_actions", action.configKey, "key"),
        "\(action.configKey) missing from export"
      )
    }
  }

  func testExport_defaultDeleteBindingRoundTripsThroughTheImporter() throws {
    let store = QuickAccessActionShortcutStore.shared
    let original = store.shortcut(for: .delete)
    defer { store.setShortcut(original, for: .delete) }

    let deleteShortcut = ShortcutConfig(keyCode: UInt32(kVK_Delete), modifiers: UInt32(cmdKey))
    store.setShortcut(deleteShortcut, for: .delete)

    let source = SnapzyConfigurationExporter.exportTOML(defaults: UserDefaultsFactory.make())
    let document = try SimpleTOMLParser.parse(source)
    let path = ["shortcuts", "quick_access", "card_actions", "delete"]

    let key = try XCTUnwrap(document.value(at: path + ["key"])?.stringValue)
    let modifiers = try XCTUnwrap(document.value(at: path + ["modifiers"])?.stringArrayValue)

    XCTAssertEqual(
      SnapzyConfigurationShortcutCodec.shortcut(key: key, modifiers: modifiers, requireModifier: true),
      deleteShortcut
    )
  }

  func testExport_everyDefaultBindingSurvivesTheImportParser() throws {
    let source = SnapzyConfigurationExporter.exportTOML(defaults: UserDefaultsFactory.make())
    let document = try SimpleTOMLParser.parse(source)

    for action in QuickAccessActionKind.defaultOrder {
      let path = ["shortcuts", "quick_access", "card_actions", action.configKey]
      let key = try XCTUnwrap(document.value(at: path + ["key"])?.stringValue)
      let modifiers = try XCTUnwrap(document.value(at: path + ["modifiers"])?.stringArrayValue)
      guard !key.isEmpty else { continue }

      XCTAssertNotNil(
        SnapzyConfigurationShortcutCodec.shortcut(
          key: key,
          modifiers: modifiers,
          requireModifier: true
        ),
        "\(action.configKey) exported key \"\(key)\" is not importable"
      )
    }
  }
}
