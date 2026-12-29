//
//  HistoryKeepActions.swift
//  Snapzy
//
//  Keep / Stop Keeping and the confirmations that involve kept captures.
//

import AppKit
import Combine

extension Notification.Name {
  static let historyToggleKeep = Notification.Name("historyToggleKeep")
}

@MainActor
enum HistoryKeepActions {
  /// Tests replace this so no modal alert blocks the run.
  static var runAlert: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }

  /// A mixed selection is kept first; only a fully kept one stops being kept.
  static func isEveryRecordKept(_ records: [CaptureHistoryRecord]) -> Bool {
    let keptIDs = HistoryKeepStore.shared.keptIDs
    return !records.isEmpty && records.allSatisfy { keptIDs.contains($0.id) }
  }

  static func title(for records: [CaptureHistoryRecord]) -> String {
    isEveryRecordKept(records) ? L10n.HistoryKeep.stopKeeping : L10n.HistoryKeep.keep
  }

  static func toggle(_ records: [CaptureHistoryRecord]) {
    guard !records.isEmpty else { return }
    let store = HistoryKeepStore.shared
    let shouldKeep = !isEveryRecordKept(records)
    if store.setKept(shouldKeep, for: records) { return }

    if !store.isListReadable {
      guard confirmStartingNewList() else { return }
      if store.startNewList(), store.setKept(true, for: records) { return }
    }
    AppToastManager.shared.show(message: L10n.HistoryKeep.saveFailed, style: .error, variant: .compact)
  }

  // MARK: - Deleting kept captures

  static func keptCount(in records: [CaptureHistoryRecord]) -> Int {
    let keptIDs = HistoryKeepStore.shared.keptIDs
    return records.count { keptIDs.contains($0.id) }
  }

  /// Adds how many kept captures a deletion includes to its confirmation text.
  static func confirmationText(_ message: String, deleting records: [CaptureHistoryRecord]) -> String {
    guard HistoryKeepStore.shared.isListReadable else {
      return "\(message)\n\n\(L10n.HistoryKeep.unreadableTitle)."
    }
    let count = keptCount(in: records)
    return count == 0 ? message : "\(message)\n\n\(L10n.HistoryKeep.keptIncluded(count))"
  }

  static func confirmationText(_ message: String, deletingFileAt url: URL) -> String {
    guard HistoryKeepStore.shared.keepsFile(atPath: url.path) == true else { return message }
    return "\(message)\n\n\(L10n.HistoryKeep.fileIsKept)"
  }

  /// Quick Access deletes without asking, which also removes the History entry. Asks first when
  /// that entry is kept.
  static func confirmQuickAccessDelete(_ item: QuickAccessItem) -> Bool {
    guard HistoryKeepStore.shared.keepsFile(atPath: item.url.path) == true else { return true }
    // The card must not expire, and take its actions with it, under the open dialog.
    QuickAccessManager.shared.pauseCountdownForActivity(item.id)
    defer { QuickAccessManager.shared.resumeCountdownForActivity(item.id) }

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = L10n.HistoryKeep.deleteTitle
    alert.informativeText = L10n.HistoryKeep.deleteMessage(item.url.lastPathComponent)
    alert.addButton(withTitle: L10n.Common.deleteAction)
    alert.addButton(withTitle: L10n.Common.cancel)
    NSApp.activate(ignoringOtherApps: true)
    return runAlert(alert) == .alertFirstButtonReturn
  }

  // MARK: - Private

  private static func confirmStartingNewList() -> Bool {
    HistoryFloatingManager.shared.performModalInteraction {
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = L10n.HistoryKeep.unreadableTitle
      alert.informativeText = L10n.HistoryKeep.newListMessage
      alert.addButton(withTitle: L10n.HistoryKeep.newListConfirm)
      alert.addButton(withTitle: L10n.Common.cancel)
      return runAlert(alert) == .alertFirstButtonReturn
    }
  }
}

extension HistoryKeepStore {
  /// `records` limited to kept ones while `keptOnly` is on. Runs before the type, time and
  /// search filters, so it combines with all of them.
  func filtering(
    _ records: some Publisher<[CaptureHistoryRecord], Never>,
    keptOnly: some Publisher<Bool, Never>
  ) -> AnyPublisher<[CaptureHistoryRecord], Never> {
    // Keeping something must not re-run the search pipeline while the filter is off.
    let visibleIDs = keptOnly
      .combineLatest($keptIDs) { keptOnly, keptIDs in keptOnly ? keptIDs : nil }
      .removeDuplicates()
    return records
      .combineLatest(visibleIDs) { records, visibleIDs in
        guard let visibleIDs else { return records }
        return records.filter { visibleIDs.contains($0.id) }
      }
      .eraseToAnyPublisher()
  }
}
