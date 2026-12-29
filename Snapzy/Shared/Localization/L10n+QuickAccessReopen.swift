//
//  L10n+QuickAccessReopen.swift
//  Snapzy
//
//  Localized strings for reopening closed Quick Access cards.
//

import Foundation

extension L10n {
  nonisolated enum QuickAccessReopen {
    static let title = string(
      "quick-access-reopen.title",
      defaultValue: "Reopen Last Closed Card",
      comment: "Menu item and shortcut title for bringing back the last closed Quick Access card"
    )
    static let shortcutDescription = string(
      "quick-access-reopen.shortcut-description",
      defaultValue: "Bring back the Quick Access card that just closed. Press again for earlier ones.",
      comment: "Description for the reopen last closed card shortcut"
    )
    static let nothingToReopen = string(
      "quick-access-reopen.nothing-to-reopen",
      defaultValue: "No closed card to reopen",
      comment: "Toast shown when there is no closed Quick Access card to bring back"
    )
  }
}
