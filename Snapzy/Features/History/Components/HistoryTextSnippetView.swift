//
//  HistoryTextSnippetView.swift
//  Snapzy
//
//  The recognized text that made a capture match a History search.
//

import SwiftUI

struct HistoryTextSnippetView: View {
  let snippet: HistoryTextSnippet

  var body: some View {
    Text(highlighted)
      .font(.system(size: 9.5))
      .foregroundColor(.secondary)
      .lineLimit(2)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityLabel(L10n.HistoryTextSearch.snippetAccessibilityLabel(snippet.text))
  }

  private var highlighted: AttributedString {
    var text = AttributedString(snippet.text)
    for highlight in snippet.highlights {
      guard let range = Range(highlight, in: text) else { continue }
      // Weight and ink as well as color, so the match does not depend on seeing the tint.
      text[range].font = .system(size: 9.5, weight: .bold)
      text[range].foregroundColor = .primary
      text[range].backgroundColor = Color.yellow.opacity(0.32)
    }
    return text
  }
}
