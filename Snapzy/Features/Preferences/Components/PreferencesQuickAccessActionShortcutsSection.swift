//
//  PreferencesQuickAccessActionShortcutsSection.swift
//  Snapzy
//
//  Shortcuts tab rows for Quick Access card actions.
//

import SwiftUI

/// Rows for Quick Access card actions, placed inside the Quick Access card
/// on the Shortcuts page. The card's Reset bumps `resetCount` to clear stale highlights.
struct QuickAccessActionShortcutRows: View {
  let resetCount: Int

  @ObservedObject private var store = QuickAccessActionShortcutStore.shared
  @ObservedObject private var actionConfiguration = QuickAccessActionConfigurationStore.shared
  @State private var focusIssue: ShortcutValidationIssue?
  @State private var validationIssues: [QuickAccessActionKind: ShortcutValidationIssue] = [:]

  private let validator = ShortcutValidationService.shared

  var body: some View {
    Group {
      SettingRow(
        title: L10n.PreferencesShortcuts.cardActionsEnableTitle,
        description: L10n.PreferencesShortcuts.cardActionsEnableDescription
      ) {
        Toggle("", isOn: $store.isEnabled)
          .labelsHidden()
      }

      if store.isEnabled {
        SettingRow(
          title: L10n.PreferencesShortcuts.activation,
          description: L10n.PreferencesShortcuts.activationHelp
        ) {
          Picker(L10n.PreferencesShortcuts.activation, selection: $store.activation) {
            ForEach(QuickAccessActivation.allCases, id: \.self) { mode in
              Text(mode.title).tag(mode)
            }
          }
          .labelsHidden()
          .fixedSize()
        }

        ShortcutRecorderView(
          label: L10n.PreferencesShortcuts.focusCard,
          description: L10n.PreferencesShortcuts.focusHelp,
          shortcut: $store.focusShortcut,
          defaultShortcut: QuickAccessActionShortcutStore.defaultFocusShortcut,
          validationIssue: focusIssue,
          onShortcutChanged: changeFocusShortcut
        )

        ForEach(QuickAccessActionKind.defaultOrder) { action in
          HStack(spacing: 10) {
            ShortcutRecorderView(
              label: action.settingsTitle,
              footnote: footnote(for: action),
              shortcut: shortcutBinding(for: action),
              defaultShortcut: QuickAccessActionShortcutStore.defaultShortcuts[action],
              isEnabled: enabledBinding(for: action),
              validationIssue: validationIssues[action],
              onSwap: swapAction(for: action),
              onShortcutChanged: { handleChange($0, for: action) }
            )
            activationPicker(for: action)
          }
        }
      }
    }
    .onChange(of: resetCount) { _ in
      validationIssues.removeAll()
      focusIssue = nil
    }
  }

  /// An action removed from the card in Quick Access settings has no button to
  /// drive, so the row says so instead of silently doing nothing.
  private func footnote(for action: QuickAccessActionKind) -> String {
    guard actionConfiguration.isEnabled(action) else {
      return L10n.PreferencesQuickAccess.actionDisabledFootnote
    }
    return store.activation(for: action).title
  }

  private func changeFocusShortcut(_ config: ShortcutConfig?) -> Bool {
    switch validator.validateQuickAccessActionShortcut(config, for: nil) {
    case .accept(let issue):
      focusIssue = issue
      store.focusShortcut = config
      return true
    case .reject(let issue):
      focusIssue = issue
      return false
    }
  }

  private func activationPicker(for action: QuickAccessActionKind) -> some View {
    let selection = Binding<QuickAccessActivation?>(
      get: { store.overrides[action] },
      set: { store.setActivation($0, for: action) }
    )
    return Picker(action.settingsTitle + " · " + L10n.PreferencesShortcuts.activation, selection: selection) {
      Text(L10n.PreferencesShortcuts.inherit + " · " + store.activation.resolved(for: action).title)
        .tag(nil as QuickAccessActivation?)
      ForEach(QuickAccessActivation.allCases.filter { $0 != .recommended }, id: \.self) { mode in
        Text(mode.title).tag(Optional(mode))
      }
    }
    .labelsHidden()
    .controlSize(.small)
    .frame(width: 178)
    .disabled(!store.isEnabled(for: action))
  }

  private func shortcutBinding(for action: QuickAccessActionKind) -> Binding<ShortcutConfig?> {
    Binding(
      get: { store.shortcut(for: action) },
      set: { store.setShortcut($0, for: action) }
    )
  }

  private func enabledBinding(for action: QuickAccessActionKind) -> Binding<Bool> {
    Binding(
      get: { store.isEnabled(for: action) },
      set: { newValue in
        if newValue {
          switch validator.validateQuickAccessActionShortcut(store.shortcut(for: action), for: action) {
          case .accept(let issue):
            validationIssues[action] = issue
          case .reject(let issue):
            validationIssues[action] = issue
            return
          }
        }

        store.setEnabled(newValue, for: action)
        if !newValue {
          validationIssues.removeValue(forKey: action)
        }
      }
    )
  }

  /// Swap with the card action that already owns the rejected combo.
  private func swapAction(for action: QuickAccessActionKind) -> (() -> Void)? {
    guard let proposal = validationIssues[action]?.swapProposal,
          case .quickAccessAction(let owner) = proposal.owner,
          case .combo(let requested) = proposal.value else { return nil }
    return {
      guard store.shortcut(for: owner) == requested else { return }
      let editingOriginal = store.shortcut(for: action)
      _ = handleChange(nil, for: owner)
      guard handleChange(requested, for: action) else {
        _ = handleChange(requested, for: owner)
        return
      }
      _ = handleChange(editingOriginal, for: owner)
    }
  }

  private func handleChange(_ config: ShortcutConfig?, for action: QuickAccessActionKind) -> Bool {
    switch validator.validateQuickAccessActionShortcut(config, for: action) {
    case .accept(let issue):
      validationIssues[action] = issue
      store.setShortcut(config, for: action)
      return true
    case .reject(let issue):
      validationIssues[action] = issue
      return false
    }
  }
}
