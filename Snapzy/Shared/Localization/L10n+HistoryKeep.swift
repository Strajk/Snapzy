//
//  L10n+HistoryKeep.swift
//  Snapzy
//
//  Localized strings for keeping captures in History.
//

import Foundation

extension L10n {
  enum HistoryKeep {
    nonisolated static let keep = L10n.string(
      "history-keep.keep",
      defaultValue: "Keep",
      comment: "Menu item and button that protects a capture from automatic History cleanup"
    )

    nonisolated static let stopKeeping = L10n.string(
      "history-keep.stop-keeping",
      defaultValue: "Stop Keeping",
      comment: "Menu item and button that lets automatic History cleanup remove a capture again"
    )

    nonisolated static let badge = L10n.string(
      "history-keep.badge",
      defaultValue: "Kept",
      comment: "Tooltip and accessibility label of the badge on a kept History card"
    )

    nonisolated static let filterShowKept = L10n.string(
      "history-keep.filter-show-kept",
      defaultValue: "Show Kept Only",
      comment: "Tooltip of the History filter button that shows only kept captures"
    )

    nonisolated static let filterShowAll = L10n.string(
      "history-keep.filter-show-all",
      defaultValue: "Show All Captures",
      comment: "Tooltip of the active kept filter button in History, which turns the filter off"
    )

    nonisolated static let emptyTitle = L10n.string(
      "history-keep.empty-title",
      defaultValue: "No kept captures",
      comment: "Title of the History empty state when nothing is kept"
    )

    nonisolated static let emptyHint = L10n.string(
      "history-keep.empty-hint",
      defaultValue: "Right-click a capture and choose Keep. Automatic cleanup never removes kept captures.",
      comment: "Hint of the History empty state when nothing is kept. Keep is the menu item name."
    )

    nonisolated static let emptyFilteredHint = L10n.string(
      "history-keep.empty-filtered-hint",
      defaultValue: "You have kept captures, but none match the other filters.",
      comment: "Hint of the History empty state when kept captures exist but the type, time or search filter hides them"
    )

    nonisolated static let unreadableTitle = L10n.string(
      "history-keep.unreadable-title",
      defaultValue: "Snapzy can’t read the list of kept captures",
      comment: "Title when the saved list of kept captures cannot be read"
    )

    nonisolated static let unreadableHint = L10n.string(
      "history-keep.unreadable-hint",
      defaultValue: "Automatic cleanup is paused so that nothing you kept is removed.",
      comment: "Explanation when the saved list of kept captures cannot be read"
    )

    nonisolated static let newListMessage = L10n.string(
      "history-keep.new-list-message",
      defaultValue: "Automatic cleanup is paused until the list can be read. You can start a new list instead, but captures you kept earlier will no longer be protected.",
      comment: "Alert message offering to replace the unreadable list of kept captures"
    )

    nonisolated static let newListConfirm = L10n.string(
      "history-keep.new-list-confirm",
      defaultValue: "Start New List",
      comment: "Button that replaces the unreadable list of kept captures with an empty one"
    )

    nonisolated static let saveFailed = L10n.string(
      "history-keep.save-failed",
      defaultValue: "Couldn’t update kept captures",
      comment: "Error toast when keeping or no longer keeping a capture could not be saved"
    )

    nonisolated static func keptIncluded(_ count: Int) -> String {
      L10n.format(
        "history-keep.kept-included",
        defaultValue: "Kept captures included: %d",
        comment: "Line added to a delete confirmation. %d is the number of kept captures that will be deleted.",
        count
      )
    }

    nonisolated static let fileIsKept = L10n.string(
      "history-keep.file-is-kept",
      defaultValue: "This capture is kept in History.",
      comment: "Line added to the Annotate delete confirmation when the capture is kept in History"
    )

    nonisolated static let deleteTitle = L10n.string(
      "history-keep.delete-title",
      defaultValue: "Delete Kept Capture?",
      comment: "Alert title when deleting a kept capture from Quick Access"
    )

    nonisolated static func deleteMessage(_ fileName: String) -> String {
      L10n.format(
        "history-keep.delete-message",
        defaultValue: "“%@” is kept in History. Deleting it here removes it from History too.",
        comment: "Alert message when deleting a kept capture from Quick Access. %@ is the file name.",
        fileName
      )
    }
  }
}
