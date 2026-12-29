//
//  CompareMode.swift
//  Snapzy
//
//  The three ways the compare window shows a pair of captures.
//

import Foundation

nonisolated enum CompareMode: Int, CaseIterable, Identifiable, Sendable {
  case slider
  case sideBySide
  case difference

  var id: Int {
    rawValue
  }

  var title: String {
    switch self {
    case .slider: L10n.Compare.modeSlider
    case .sideBySide: L10n.Compare.modeSideBySide
    case .difference: L10n.Compare.modeDifference
    }
  }

  var systemImage: String {
    switch self {
    case .slider: "slider.horizontal.below.rectangle"
    case .sideBySide: "rectangle.split.2x1"
    case .difference: "plus.forwardslash.minus"
    }
  }

  /// Shown in the tooltip; the window handles the key by position, see `CompareCanvasNSView`.
  var shortcut: String {
    String(rawValue + 1)
  }
}
