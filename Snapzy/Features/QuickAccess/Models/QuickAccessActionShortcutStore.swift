//
//  QuickAccessActionShortcutStore.swift
//  Snapzy
//
//  UserDefaults-backed keyboard shortcuts for Quick Access card actions.
//

import Carbon.HIToolbox
import Combine
import Foundation

/// Activation rules are evaluated for each event so an inactive binding passes
/// through to the foreground app even while other card shortcuts are available.
enum QuickAccessActivation: String, CaseIterable {
  case recommended, hover, visible, focus

  var title: String {
    switch self {
    case .recommended: L10n.PreferencesShortcuts.recommended
    case .visible: L10n.PreferencesShortcuts.whileVisible
    case .focus: L10n.PreferencesShortcuts.keyboardFocus
    case .hover: L10n.PreferencesShortcuts.hoverOrFocus
    }
  }

  func resolved(for action: QuickAccessActionKind) -> Self {
    guard self == .recommended else { return self }
    switch action {
    case .copyPath, .edit, .uploadToCloud: return .visible
    default: return .hover
    }
  }

  /// In a keyboard session all actions are available. Outside one, a focus-only
  /// action must never fire just because a card appeared under the pointer.
  func allows(_ action: QuickAccessActionKind, hovering: Bool, focused: Bool) -> Bool {
    if focused { return true }
    switch resolved(for: action) {
    case .visible: return true
    case .hover: return hovering
    case .focus, .recommended: return false
    }
  }
}

/// A shortcut is addressed to the card selected at key-down.
struct QuickAccessCardShortcutTrigger {
  let itemID: UUID
  let action: QuickAccessActionKind
}

@MainActor
final class QuickAccessActionShortcutStore: ObservableObject {
  static let shared = QuickAccessActionShortcutStore()

  static let defaultFocusShortcut = ShortcutConfig(
    keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | optionKey)
  )

  @Published var activation: QuickAccessActivation {
    didSet { defaults.set(activation.rawValue, forKey: Keys.activation) }
  }
  @Published private(set) var overrides: [QuickAccessActionKind: QuickAccessActivation]
  @Published var focusShortcut: ShortcutConfig? {
    didSet {
      let data = focusShortcut.flatMap { try? JSONEncoder().encode($0) }
      defaults.set(data ?? Self.explicitEmptyShortcutData, forKey: Keys.focus)
    }
  }

  var validFocusShortcut: ShortcutConfig? {
    guard isEnabled, let focusShortcut, Self.hasRequiredModifier(focusShortcut),
          !Self.containsFunctionModifier(focusShortcut) else { return nil }
    return focusShortcut
  }

  func activation(for action: QuickAccessActionKind) -> QuickAccessActivation {
    (overrides[action] ?? activation).resolved(for: action)
  }

  func setActivation(_ value: QuickAccessActivation?, for action: QuickAccessActionKind) {
    overrides[action] = value
    defaults.set(Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value.rawValue) }),
                 forKey: Keys.overrides)
  }

  /// Shipping defaults. Every entry carries at least one of ⌘/⌥/⌃ because the
  /// router can consume the keystroke while a card is visible.
  static let defaultShortcuts: [QuickAccessActionKind: ShortcutConfig] = [
    .copy: ShortcutConfig(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey)),
    .copyPath: ShortcutConfig(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey | optionKey)),
    .saveOrOpen: ShortcutConfig(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey)),
    .edit: ShortcutConfig(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(cmdKey)),
    .uploadToCloud: ShortcutConfig(keyCode: UInt32(kVK_ANSI_U), modifiers: UInt32(cmdKey)),
    .pinToScreen: ShortcutConfig(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey)),
    .optimize: ShortcutConfig(keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(cmdKey)),
    .delete: ShortcutConfig(keyCode: UInt32(kVK_Delete), modifiers: UInt32(cmdKey)),
    .dismiss: ShortcutConfig(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(cmdKey)),
    // ⌥H ("hide"): free among Snapzy's defaults; ⌘H would shadow the system Hide.
    .collapseToEdge: ShortcutConfig(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(optionKey)),
  ]

  @Published private(set) var shortcuts: [QuickAccessActionKind: ShortcutConfig]
  @Published private(set) var disabledActions: Set<QuickAccessActionKind>

  @Published var isEnabled: Bool {
    didSet {
      guard isEnabled != oldValue else { return }
      defaults.set(isEnabled, forKey: Keys.masterEnabled)
    }
  }

  private let defaults: UserDefaults

  private enum Keys {
    static let shortcutPrefix = "quickAccess.action.shortcut."
    static let disabledActions = "quickAccess.action.shortcuts.disabled"
    static let activation = "quickAccess.action.shortcuts.activation"
    static let overrides = "quickAccess.action.shortcuts.activationOverrides"
    static let focus = "quickAccess.action.shortcuts.focus"
    static let masterEnabled = "quickAccess.action.shortcuts.enabled"
  }

  /// Distinguishes "user cleared this binding" from "never touched" — a missing
  /// key falls back to the default, this sentinel resolves to nil.
  private static let explicitEmptyShortcutData = Data("null".utf8)

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    activation = defaults.string(forKey: Keys.activation).flatMap(QuickAccessActivation.init) ?? .recommended
    let stored = defaults.dictionary(forKey: Keys.overrides) as? [String: String] ?? [:]
    overrides = stored.reduce(into: [:]) { result, pair in
      if let action = QuickAccessActionKind(rawValue: pair.key) {
        result[action] = QuickAccessActivation(rawValue: pair.value)
      }
    }
    if let data = defaults.data(forKey: Keys.focus) {
      focusShortcut = try? JSONDecoder().decode(ShortcutConfig.self, from: data)
    } else {
      focusShortcut = Self.defaultFocusShortcut
    }
    isEnabled = defaults.object(forKey: Keys.masterEnabled) as? Bool ?? true
    disabledActions = Set(
      (defaults.stringArray(forKey: Keys.disabledActions) ?? [])
        .compactMap(QuickAccessActionKind.init(rawValue:))
    )

    var loaded: [QuickAccessActionKind: ShortcutConfig] = [:]
    for action in QuickAccessActionKind.allCases {
      guard let data = defaults.data(forKey: Keys.shortcutPrefix + action.rawValue) else {
        loaded[action] = Self.defaultShortcuts[action]
        continue
      }
      guard data != Self.explicitEmptyShortcutData else { continue }
      loaded[action] = (try? JSONDecoder().decode(ShortcutConfig.self, from: data))
        ?? Self.defaultShortcuts[action]
    }
    shortcuts = loaded
    // A pre-existing custom card binding wins over the new focus default.
    if let focusShortcut, loaded.values.contains(focusShortcut) {
      self.focusShortcut = nil
    }
  }

  // MARK: - Reads

  func shortcut(for action: QuickAccessActionKind) -> ShortcutConfig? {
    shortcuts[action]
  }

  func isEnabled(for action: QuickAccessActionKind) -> Bool {
    !disabledActions.contains(action)
  }

  /// Eligible bindings, before activation and target checks.
  ///
  /// Fn combos and bindings without ⌘/⌥/⌃ are dropped because Quick Access
  /// action shortcuts are validated as regular modifier+key bindings;
  /// unsupported bindings must never create a broad global key observer.
  var activeBindings: [(action: QuickAccessActionKind, shortcut: ShortcutConfig)] {
    guard isEnabled else { return [] }
    return QuickAccessActionKind.defaultOrder.compactMap { action in
      guard isEnabled(for: action),
            let shortcut = shortcuts[action],
            Self.hasRequiredModifier(shortcut),
            !Self.containsFunctionModifier(shortcut) else { return nil }
      return (action, shortcut)
    }
  }

  func action(matching config: ShortcutConfig) -> QuickAccessActionKind? {
    activeBindings.first { $0.shortcut == config }?.action
  }

  static func containsFunctionModifier(_ config: ShortcutConfig) -> Bool {
    config.modifiers & ShortcutConfig.functionCarbonModifier != 0
  }

  /// A hover router without a command/option/control modifier could consume
  /// ordinary typing while the pointer is over a card.
  static func hasRequiredModifier(_ config: ShortcutConfig) -> Bool {
    config.modifiers & UInt32(cmdKey | optionKey | controlKey) != 0
  }

  // MARK: - Writes

  func setShortcut(_ config: ShortcutConfig?, for action: QuickAccessActionKind) {
    var updated = shortcuts
    updated[action] = config
    shortcuts = updated

    if let config, let data = try? JSONEncoder().encode(config) {
      defaults.set(data, forKey: Keys.shortcutPrefix + action.rawValue)
    } else {
      defaults.set(Self.explicitEmptyShortcutData, forKey: Keys.shortcutPrefix + action.rawValue)
    }
  }

  func setEnabled(_ enabled: Bool, for action: QuickAccessActionKind) {
    var updated = disabledActions
    if enabled {
      updated.remove(action)
    } else {
      updated.insert(action)
    }
    guard updated != disabledActions else { return }
    disabledActions = updated
    persistDisabledActions()
  }

  func resetToDefaults() {
    isEnabled = true
    activation = .recommended
    overrides = [:]
    defaults.removeObject(forKey: Keys.overrides)
    focusShortcut = Self.defaultFocusShortcut
    disabledActions = []
    persistDisabledActions()
    for action in QuickAccessActionKind.allCases {
      setShortcut(Self.defaultShortcuts[action], for: action)
    }
  }

  private func persistDisabledActions() {
    defaults.set(disabledActions.map(\.rawValue).sorted(), forKey: Keys.disabledActions)
  }
}
