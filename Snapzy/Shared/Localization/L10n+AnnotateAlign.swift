//
//  L10n+AnnotateAlign.swift
//  Snapzy
//
//  Strings for the Annotate alignment guides and the align / distribute commands.
//

import Foundation

extension L10n {
  enum AnnotateAlign {
    static let title = L10n.string(
      "annotate-align.title",
      defaultValue: "Align",
      comment: "Label of the align and distribute buttons for several selected annotations"
    )
    static let left = L10n.string(
      "annotate-align.left",
      defaultValue: "Align Left",
      comment: "Align command: line up the left edges of the selected annotations"
    )
    static let center = L10n.string(
      "annotate-align.center",
      defaultValue: "Align Center",
      comment: "Align command: line up the horizontal centers of the selected annotations"
    )
    static let right = L10n.string(
      "annotate-align.right",
      defaultValue: "Align Right",
      comment: "Align command: line up the right edges of the selected annotations"
    )
    static let top = L10n.string(
      "annotate-align.top",
      defaultValue: "Align Top",
      comment: "Align command: line up the top edges of the selected annotations"
    )
    static let middle = L10n.string(
      "annotate-align.middle",
      defaultValue: "Align Middle",
      comment: "Align command: line up the vertical centers of the selected annotations"
    )
    static let bottom = L10n.string(
      "annotate-align.bottom",
      defaultValue: "Align Bottom",
      comment: "Align command: line up the bottom edges of the selected annotations"
    )
    static let distributeHorizontally = L10n.string(
      "annotate-align.distribute-horizontally",
      defaultValue: "Distribute Horizontally",
      comment: "Distribute command: equal horizontal gaps between the selected annotations"
    )
    static let distributeVertically = L10n.string(
      "annotate-align.distribute-vertically",
      defaultValue: "Distribute Vertically",
      comment: "Distribute command: equal vertical gaps between the selected annotations"
    )
    static let guides = L10n.string(
      "annotate-align.guides",
      defaultValue: "Alignment Guides",
      comment: "Setting: annotations snap to each other and show guide lines"
    )
    static let guidesDescription = L10n.string(
      "annotate-align.guides-description",
      defaultValue: "Snap annotations to each other, to the image edges, and to equal spacing while you move or resize them. Hold ⌘ to turn snapping off.",
      comment: "Description of the Alignment Guides setting"
    )
    static let moveWithoutSnapping = L10n.string(
      "annotate-align.move-without-snapping",
      defaultValue: "Move Without Snapping",
      comment: "Shortcut reference row: hold Command while dragging an annotation"
    )
  }
}
