//
//  L10n+HistoryTextSearch.swift
//  Snapzy
//
//  Localized strings for searching History by the text inside screenshots.
//

import Foundation

extension L10n {
  nonisolated enum HistoryTextSearch {
    static var section: String {
      L10n.string("history-text-search.section", defaultValue: "Search", comment: "Settings › History section title for search options")
    }

    static var toggleTitle: String {
      L10n.string(
        "history-text-search.toggle-title",
        defaultValue: "Search Text in Screenshots",
        comment: "Settings › History toggle: find screenshots by the text visible in them"
      )
    }

    static var toggleHint: String {
      L10n.string(
        "history-text-search.toggle-hint",
        defaultValue: "Find a screenshot in History by the words in it, not only by its filename. Turning this off deletes the recognized text.",
        comment: "Settings › History info hint for the text search toggle"
      )
    }

    static var privacy: String {
      L10n.string(
        "history-text-search.privacy",
        defaultValue: "Text is recognized on this Mac and never leaves it.",
        comment: "Settings › History privacy line under the text search toggle"
      )
    }

    static func indexing(done: Int, total: Int) -> String {
      L10n.format(
        "history-text-search.indexing",
        defaultValue: "Reading screenshots: %1$d of %2$d",
        comment: "Settings › History progress. %1$d screenshots are searchable by text, %2$d is the total.",
        done, total
      )
    }

    static func upToDate(_ count: Int) -> String {
      L10n.format(
        "history-text-search.up-to-date",
        defaultValue: "Searchable screenshots: %d",
        comment: "Settings › History state when all screenshots are searchable by text. %d is their number.",
        count
      )
    }

    static var emptyStillIndexing: String {
      L10n.string(
        "history-text-search.empty-still-indexing",
        defaultValue: "Snapzy is still reading older screenshots. More results may appear.",
        comment: "History search found nothing, but not all screenshots are searchable by text yet"
      )
    }

    static func snippetAccessibilityLabel(_ text: String) -> String {
      L10n.format(
        "history-text-search.snippet-accessibility",
        defaultValue: "Text in screenshot: %@",
        comment: "VoiceOver label for the text excerpt on a History search result. %@ is the excerpt.",
        text
      )
    }
  }
}
