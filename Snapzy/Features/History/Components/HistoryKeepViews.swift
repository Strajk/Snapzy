//
//  HistoryKeepViews.swift
//  Snapzy
//
//  Badge, menu item and empty state for kept History captures.
//

import SwiftUI

/// Bottom-leading badge on a kept card. Observes the store itself, so the equatable cards need
/// no extra input to stay current.
struct HistoryKeptBadge: View {
  let recordID: UUID
  let size: CGFloat
  @ObservedObject private var store = HistoryKeepStore.shared

  var body: some View {
    if store.keptIDs.contains(recordID) {
      Image(systemName: "bookmark.fill")
        .font(.system(size: size * 0.42, weight: .semibold))
        .foregroundColor(.white)
        .frame(width: size, height: size)
        // Solid, unlike the glass around it: this is a state, not a button, and it has to stay
        // readable over any screenshot.
        .background(Color.accentColor, in: Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        .help(L10n.HistoryKeep.badge)
        .accessibilityElement()
        .accessibilityLabel(L10n.HistoryKeep.badge)
    }
  }
}

struct HistoryKeepMenuItem: View {
  let record: CaptureHistoryRecord
  @ObservedObject private var store = HistoryKeepStore.shared

  var body: some View {
    Button(HistoryKeepActions.title(for: [record])) {
      // After the menu closes: an unreadable list opens a dialog.
      DispatchQueue.main.async { HistoryKeepActions.toggle([record]) }
    }
    .keyboardShortcut("k", modifiers: .command)
  }
}

struct HistoryKeptEmptyStateView: View {
  @ObservedObject private var store = HistoryKeepStore.shared
  /// Whether any kept capture exists that the other filters hide.
  let hidesKeptRecords: Bool
  var isCompact = false

  var body: some View {
    VStack(spacing: isCompact ? 6 : 10) {
      Image(systemName: store.isListReadable ? "bookmark" : "exclamationmark.triangle")
        .font(.system(size: isCompact ? 26 : 36, weight: .light))
        .foregroundColor(.secondary.opacity(0.6))
        .padding(.bottom, 4)
        .accessibilityHidden(true)

      Text(title)
        .font(.system(size: 15, weight: .semibold))
        .foregroundColor(.primary.opacity(0.85))

      Text(hint)
        .font(.system(size: 13))
        .foregroundColor(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: isCompact ? 480 : 320)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var title: String {
    if !store.isListReadable { return L10n.HistoryKeep.unreadableTitle }
    return hidesKeptRecords ? L10n.PreferencesHistory.emptyNoMatches : L10n.HistoryKeep.emptyTitle
  }

  private var hint: String {
    if !store.isListReadable { return L10n.HistoryKeep.unreadableHint }
    return hidesKeptRecords ? L10n.HistoryKeep.emptyFilteredHint : L10n.HistoryKeep.emptyHint
  }
}
