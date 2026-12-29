//
//  PreferencesHistoryTextSearchSection.swift
//  Snapzy
//
//  Settings → History: search by the text inside screenshots.
//

import SwiftUI

struct HistoryTextSearchSettingsSection: View {
  @AppStorage(PreferencesKeys.historyTextSearchEnabled) private var isEnabled = true
  @ObservedObject var indexer: HistoryTextIndexer = .shared

  var body: some View {
    Section(L10n.HistoryTextSearch.section) {
      SettingRow(
        title: L10n.HistoryTextSearch.toggleTitle,
        description: description,
        descriptionStyle: .subtitle,
        tooltip: L10n.HistoryTextSearch.toggleHint
      ) {
        Toggle("", isOn: $isEnabled)
          .labelsHidden()
          .accessibilityLabel(L10n.HistoryTextSearch.toggleTitle)
      }
    }
  }

  private var description: String {
    [L10n.HistoryTextSearch.privacy, statusText].compactMap { $0 }.joined(separator: "\n")
  }

  private var statusText: String? {
    guard isEnabled else { return nil }
    switch indexer.status {
    case .off, .upToDate(count: 0):
      return nil
    case .indexing(let done, let total):
      return L10n.HistoryTextSearch.indexing(done: done, total: total)
    case .upToDate(let count):
      return L10n.HistoryTextSearch.upToDate(count)
    }
  }
}
