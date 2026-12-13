//
//  QuickAccessActionShortcutStoreTests.swift
//  SnapzyTests
//
//  Unit tests for Quick Access card action shortcut persistence and gating.
//

import Carbon.HIToolbox
import AppKit
import Combine
import XCTest
@testable import Snapzy

@MainActor
final class QuickAccessActionShortcutStoreTests: XCTestCase {
  func testCopyPathUsesPlainTextAndKeepsCopyDistinct() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let urls = ["test #1.png", "二.png"].map { dir.appendingPathComponent($0) }
    for url in urls { try Data().write(to: url) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    XCTAssertTrue(ClipboardHelper.copyPaths(urls, to: board))
    XCTAssertEqual(board.string(forType: .string), "\(dir.path)/test #1.png\n\(dir.path)/二.png")
    XCTAssertNil(board.data(forType: .fileURL))
    let defaults = QuickAccessActionShortcutStore.defaultShortcuts
    XCTAssertNotEqual(defaults[.copyPath], defaults[.copy])
    XCTAssertEqual(QuickAccessActionKind.copyPath.configKey, "copy_path")
  }

  // Keep MainActor ObservableObjects alive for the test process; XCTest scope
  // cleanup can crash while deinitializing app-level observable stores.
  private static var retainedStores: [QuickAccessActionShortcutStore] = []

  private func makeStore(suiteName: String = UUID().uuidString) -> QuickAccessActionShortcutStore {
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    let store = QuickAccessActionShortcutStore(defaults: defaults)
    Self.retainedStores.append(store)
    return store
  }

  func testDefaults_bindEveryActionWithARequiredModifier() {
    let store = makeStore()

    for action in QuickAccessActionKind.allCases {
      let shortcut = try? XCTUnwrap(store.shortcut(for: action))
      XCTAssertNotNil(shortcut, "\(action.rawValue) should ship with a default binding")
      guard let shortcut else { continue }
      XCTAssertTrue(
        QuickAccessActionShortcutStore.hasRequiredModifier(shortcut),
        "\(action.rawValue) default must carry ⌘/⌥/⌃ — it consumes the key while hovering"
      )
      XCTAssertFalse(QuickAccessActionShortcutStore.containsFunctionModifier(shortcut))
    }

    XCTAssertEqual(
      store.shortcut(for: .copy),
      ShortcutConfig(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey))
    )
    XCTAssertEqual(store.activeBindings.count, QuickAccessActionKind.allCases.count)
  }

  func testDefaults_haveNoDuplicateBindings() {
    let store = makeStore()
    let bindings = store.activeBindings.map(\.shortcut)
    XCTAssertEqual(Set(bindings.map { "\($0.keyCode)-\($0.modifiers)" }).count, bindings.count)
  }

  func testClearedShortcut_persistsAsClearedRatherThanFallingBackToDefault() {
    let suiteName = UUID().uuidString
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)

    let store = QuickAccessActionShortcutStore(defaults: defaults)
    Self.retainedStores.append(store)
    store.setShortcut(nil, for: .copy)

    let reloaded = QuickAccessActionShortcutStore(defaults: defaults)
    Self.retainedStores.append(reloaded)
    XCTAssertNil(reloaded.shortcut(for: .copy))
    XCTAssertNotNil(reloaded.shortcut(for: .delete))
  }

  func testActiveBindings_excludeDisabledActionsAndRespectMasterToggle() {
    let store = makeStore()

    store.setEnabled(false, for: .delete)
    XCTAssertFalse(store.activeBindings.contains { $0.action == .delete })
    XCTAssertTrue(store.activeBindings.contains { $0.action == .copy })

    store.isEnabled = false
    XCTAssertTrue(store.activeBindings.isEmpty)
  }

  func testActiveBindings_dropFnCombosQuickAccessDoesNotRoute() {
    let store = makeStore()
    store.setShortcut(
      ShortcutConfig(
        keyCode: UInt32(kVK_ANSI_C),
        modifiers: UInt32(cmdKey) | ShortcutConfig.functionCarbonModifier
      ),
      for: .copy
    )

    XCTAssertFalse(store.activeBindings.contains { $0.action == .copy })
  }

  func testActionMatching_resolvesConfigBackToAction() {
    let store = makeStore()
    let saveShortcut = ShortcutConfig(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey))

    XCTAssertEqual(store.action(matching: saveShortcut), .saveOrOpen)
    XCTAssertNil(
      store.action(matching: ShortcutConfig(keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(cmdKey)))
    )
  }

  func testEventMatching_requiresExactModifiersForEveryRegisteredBinding() throws {
    let store = makeStore()

    for binding in store.activeBindings {
      let exactEvent = try XCTUnwrap(makeKeyEvent(for: binding.shortcut))
      XCTAssertEqual(
        QuickAccessHoverShortcutRegistry.matchingAction(
          for: exactEvent,
          bindings: store.activeBindings
        ),
        binding.action,
        "Exact (binding.shortcut.displayString) should trigger \(binding.action.rawValue)"
      )

      let extraShiftEvent = try XCTUnwrap(
        makeKeyEvent(for: binding.shortcut, adding: .shift)
      )
      XCTAssertNil(
        QuickAccessHoverShortcutRegistry.matchingAction(
          for: extraShiftEvent,
          bindings: store.activeBindings
        ),
        "An extra Shift must not trigger \(binding.action.rawValue)"
      )
    }
  }

  func testCmdShiftP_doesNotMatchQuickAccessCmdPBinding() throws {
    let store = makeStore()
    let cmdShiftP = try XCTUnwrap(
      makeKeyEvent(
        for: ShortcutConfig(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey)),
        adding: .shift
      )
    )

    XCTAssertNil(
      QuickAccessHoverShortcutRegistry.matchingAction(
        for: cmdShiftP,
        bindings: store.activeBindings
      )
    )
  }

  func testExactBindingRepeatsStillResolveSoTheTapCanConsumeThem() throws {
    let store = makeStore()
    let exactRepeat = try XCTUnwrap(
      makeKeyEvent(for: store.activeBindings[0].shortcut, isARepeat: true)
    )

    XCTAssertEqual(
      QuickAccessHoverShortcutRegistry.matchingAction(
        for: exactRepeat,
        bindings: store.activeBindings
      ),
      store.activeBindings[0].action
    )
  }

  func testActiveBindings_dropShortcutsWithoutRequiredModifier() {
    let store = makeStore()
    store.setShortcut(
      ShortcutConfig(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(shiftKey)),
      for: .pinToScreen
    )

    XCTAssertFalse(store.activeBindings.contains { $0.action == .pinToScreen })
  }

  func testResetToDefaults_restoresClearedAndDisabledEntries() {
    let store = makeStore()
    store.setShortcut(nil, for: .copy)
    store.setEnabled(false, for: .edit)
    store.isEnabled = false

    store.resetToDefaults()

    XCTAssertTrue(store.isEnabled)
    XCTAssertTrue(store.isEnabled(for: .edit))
    XCTAssertEqual(
      store.shortcut(for: .copy),
      QuickAccessActionShortcutStore.defaultShortcuts[.copy]
    )
  }

  func testRequiredModifier_rejectsShiftOnlyCombos() {
    let shiftOnly = ShortcutConfig(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(shiftKey))
    let bare = ShortcutConfig(keyCode: UInt32(kVK_ANSI_C), modifiers: 0)
    let control = ShortcutConfig(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey))

    XCTAssertFalse(QuickAccessActionShortcutStore.hasRequiredModifier(shiftOnly))
    XCTAssertFalse(QuickAccessActionShortcutStore.hasRequiredModifier(bare))
    XCTAssertTrue(QuickAccessActionShortcutStore.hasRequiredModifier(control))
  }

  func testRecommendedDefaultsAndPerActionOverrides() throws {
    let store = makeStore()
    let newest = UUID()
    let older = UUID()
    let stack = QuickAccessShortcutContext(ids: [newest, older], hovered: nil, focused: nil)
    let hovered = QuickAccessShortcutContext(ids: stack.ids, hovered: older, focused: nil)
    let focused = QuickAccessShortcutContext(ids: stack.ids, hovered: nil, focused: older)

    func command(
      _ context: QuickAccessShortcutContext, _ action: QuickAccessActionKind,
      consume: Bool = true, automatic: Bool = true, available: Bool = true
    ) throws -> QuickAccessShortcutContext.Command? {
      let shortcut = try XCTUnwrap(store.shortcut(for: action))
      let key = try XCTUnwrap(makeKeyEvent(for: shortcut))
      return context.command(for: key, store: store, canConsume: consume, allowAutomatic: automatic) { _, _ in available }
    }

    for action in QuickAccessActionKind.allCases {
      let automatic = [QuickAccessActionKind.copyPath, .edit, .uploadToCloud].contains(action)
      XCTAssertEqual(try command(stack, action), automatic ? .action(newest, action) : nil)
      XCTAssertEqual(try command(hovered, action), .action(older, action))
      XCTAssertEqual(try command(focused, action), .action(older, action))
      XCTAssertNil(try command(stack, action, consume: false))
      XCTAssertNil(try command(stack, action, automatic: false))
      XCTAssertNil(try command(hovered, action, available: false))
    }

    let missing = QuickAccessShortcutContext(ids: [newest], hovered: nil, focused: older)
    XCTAssertNil(try command(missing, .copyPath))
    store.activation = .visible
    XCTAssertEqual(try command(stack, .copy), .action(newest, .copy))
    store.setActivation(.focus, for: .copy)
    XCTAssertNil(try command(hovered, .copy))
    XCTAssertEqual(try command(focused, .copy), .action(older, .copy))
    store.activation = .hover
    XCTAssertNil(try command(stack, .copyPath))
    store.setActivation(.visible, for: .copyPath)
    XCTAssertEqual(try command(stack, .copyPath), .action(newest, .copyPath))
    store.activation = .focus
    XCTAssertNil(try command(hovered, .edit))
    store.setActivation(nil, for: .copyPath)
    XCTAssertNil(try command(stack, .copyPath))
    store.setEnabled(false, for: .copy)
    XCTAssertNil(try command(focused, .copy))
    store.isEnabled = false
    XCTAssertNil(try command(focused, .edit))
  }

  func testNavigationIsScopedToFocusAndWraps() throws {
    let store = makeStore()
    let a = UUID(), b = UUID(), c = UUID()
    let stack = QuickAccessShortcutContext(ids: [a, b, c], hovered: nil, focused: nil)
    let focused = QuickAccessShortcutContext(ids: stack.ids, hovered: nil, focused: a)
    let empty = QuickAccessShortcutContext(ids: [], hovered: a, focused: a)
    func command(
      _ context: QuickAccessShortcutContext, _ code: Int, _ modifiers: NSEvent.ModifierFlags = []
    ) throws -> QuickAccessShortcutContext.Command? {
      let config = ShortcutConfig(keyCode: UInt32(code), modifiers: 0)
      let event = try XCTUnwrap(makeKeyEvent(for: config, adding: modifiers))
      return context.command(for: event, store: store, canConsume: true, allowAutomatic: true) { _, _ in true }
    }
    XCTAssertEqual(try command(stack, kVK_ANSI_K, [.option, .control]), .focus(a))
    XCTAssertNil(try command(empty, kVK_ANSI_K, [.option, .control]))
    XCTAssertNil(try command(stack, kVK_ANSI_K, [.shift, .control, .option]))
    XCTAssertNil(try command(stack, kVK_LeftArrow))
    XCTAssertNil(try command(stack, kVK_Escape))
    XCTAssertNil(try command(focused, kVK_LeftArrow, [.command]))
    XCTAssertEqual(try command(focused, kVK_LeftArrow, [.function, .numericPad]), .focus(c))
    XCTAssertEqual(try command(focused, kVK_RightArrow), .focus(b))
    XCTAssertEqual(try command(focused, kVK_Escape), .focus(nil))
    XCTAssertEqual(try command(focused, kVK_ANSI_K, [.option, .control]), .focus(nil))
    store.isEnabled = false
    XCTAssertNil(try command(stack, kVK_ANSI_K, [.option, .control]))
  }

  func testActivationPersistsResetsAndRejectsDuplicateFocusShortcut() throws {
    let name = UUID().uuidString
    let store = makeStore(suiteName: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    store.activation = .focus
    store.setActivation(.visible, for: .copy)
    store.focusShortcut = nil
    let loaded = QuickAccessActionShortcutStore(defaults: defaults)
    Self.retainedStores.append(loaded)
    XCTAssertNil(loaded.focusShortcut)
    XCTAssertEqual(loaded.activation(for: .copy), .visible)
    XCTAssertEqual(loaded.activation(for: .edit), .focus)
    loaded.resetToDefaults()
    XCTAssertEqual(loaded.activation, .recommended)
    XCTAssertEqual(loaded.validFocusShortcut, QuickAccessActionShortcutStore.defaultFocusShortcut)
    XCTAssertEqual(loaded.activation(for: .copy), .hover)
    let validator = ShortcutValidationService.shared
    guard case .reject = validator.validateQuickAccessActionShortcut(loaded.focusShortcut, for: .copy),
          case .reject = validator.validateQuickAccessActionShortcut(loaded.shortcut(for: .copy), for: nil)
    else { return XCTFail("Focus and card actions must not share a chord") }
  }

  func testExistingCardShortcutTakesPrecedenceOverNewFocusDefault() throws {
    let name = UUID().uuidString
    let store = makeStore(suiteName: name)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let shortcut = QuickAccessActionShortcutStore.defaultFocusShortcut
    store.setShortcut(shortcut, for: .copy)
    let loaded = QuickAccessActionShortcutStore(defaults: defaults)
    Self.retainedStores.append(loaded)
    XCTAssertNil(loaded.focusShortcut)
    XCTAssertEqual(loaded.action(matching: shortcut), .copy)
  }

  func testKeyboardFocusHoldsRealCardTimersAndEndsOnCaptureOrHide() async throws {
    try skipIfRunningInCI("Presents a Quick Access panel")
    let manager = QuickAccessManager.shared
    let store = QuickAccessActionShortcutStore.shared
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer {
      manager.resumeAfterCapture()
      manager.dismissAll()
      try? FileManager.default.removeItem(at: folder)
    }
    let bitmap = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    var ids: [UUID] = []
    for i in 1...2 {
      let file = folder.appendingPathComponent("keyboard-\(i).png")
      try png.write(to: file)
      let item = await manager.addScreenshot(url: file)
      ids.append(try XCTUnwrap(item).id)
    }
    let timers = try XCTUnwrap(Mirror(reflecting: manager).children.first { $0.label == "dismissTimers" }?
      .value as? [UUID: QuickAccessCountdownTimer])
    let focus = try XCTUnwrap(makeKeyEvent(for: try XCTUnwrap(store.validFocusShortcut)))
    let right = try XCTUnwrap(makeKeyEvent(for: ShortcutConfig(keyCode: UInt32(kVK_RightArrow), modifiers: 0)))
    let escape = try XCTUnwrap(makeKeyEvent(for: ShortcutConfig(keyCode: UInt32(kVK_Escape), modifiers: 0)))
    manager.clearHoveredItem()
    XCTAssertFalse(manager.handleCardKey(right, canConsume: true))
    XCTAssertTrue(manager.handleCardKey(focus, canConsume: true))
    XCTAssertEqual(manager.keyboardTargetID, ids[1])
    XCTAssertTrue(try XCTUnwrap(timers[ids[0]]).isPaused)
    XCTAssertTrue(try XCTUnwrap(timers[ids[1]]).isPaused)
    XCTAssertTrue(manager.handleCardKey(right, canConsume: true))
    XCTAssertEqual(manager.keyboardTargetID, ids[0])
    manager.setHoveredItem(id: ids[1], hovering: true)
    XCTAssertEqual(manager.keyboardTargetID, ids[1])
    manager.clearHoveredItem()
    XCTAssertTrue(manager.handleCardKey(escape, canConsume: true))
    XCTAssertNil(manager.keyboardTargetID)
    XCTAssertEqual(manager.items.count, 2)
    XCTAssertTrue(timers.values.allSatisfy { !$0.isPaused })
    XCTAssertTrue(manager.handleCardKey(focus, canConsume: true))
    manager.suspendForCapture()
    XCTAssertNil(manager.keyboardTargetID)
    XCTAssertFalse(manager.handleCardKey(focus, canConsume: true))
    manager.resumeAfterCapture()
    manager.setWindowOpen(id: ids[1], isOpen: true)
    XCTAssertTrue(manager.handleCardKey(focus, canConsume: true))
    XCTAssertEqual(manager.keyboardTargetID, ids[0])
    manager.setWindowOpen(id: ids[1], isOpen: false)
    let dismiss = try XCTUnwrap(makeKeyEvent(for: try XCTUnwrap(store.shortcut(for: .dismiss))))
    let fired = expectation(description: "Dismiss targets the focused older card")
    let observation = manager.cardShortcutTrigger.sink { trigger in
      XCTAssertEqual(trigger.itemID, ids[0])
      XCTAssertEqual(trigger.action, .dismiss)
      fired.fulfill()
    }
    defer { observation.cancel() }
    XCTAssertTrue(manager.handleCardKey(dismiss, canConsume: true))
    await fulfillment(of: [fired], timeout: 1)
    XCTAssertNil(manager.keyboardTargetID)
    manager.setWindowOpen(id: ids[1], isOpen: true)
    manager.collapseItem(id: ids[0])
    XCTAssertNil(manager.keyboardTargetID)
    XCTAssertFalse(manager.handleCardKey(focus, canConsume: true))
    manager.dismissAll()
    XCTAssertFalse(manager.handleCardKey(focus, canConsume: true))
  }

  private func makeKeyEvent(
    for shortcut: ShortcutConfig,
    adding extraModifiers: NSEvent.ModifierFlags = [],
    isARepeat: Bool = false
  ) -> NSEvent? {
    var flags = extraModifiers
    if shortcut.modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
    if shortcut.modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
    if shortcut.modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
    if shortcut.modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
    if shortcut.modifiers & ShortcutConfig.functionCarbonModifier != 0 { flags.insert(.function) }

    return NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: flags,
      timestamp: 0,
      windowNumber: 0,
      context: nil,
      characters: "",
      charactersIgnoringModifiers: "",
      isARepeat: isARepeat,
      keyCode: UInt16(shortcut.keyCode)
    )
  }
}
