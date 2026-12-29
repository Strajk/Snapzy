//
//  L10n+ColorContrast.swift
//  Snapzy
//
//  Localized strings for the contrast check in Pick Color.
//

import Foundation

nonisolated extension L10n {
  enum ColorContrast {
    static let check = L10n.string(
      "color-contrast.check",
      defaultValue: "Check Contrast",
      comment: "Button on the Pick Color result window: picks a second color and compares the two"
    )

    static let back = L10n.string(
      "color-contrast.back",
      defaultValue: "Back",
      comment: "Button on the contrast result that returns to the single picked color"
    )

    static let text = L10n.string(
      "color-contrast.text",
      defaultValue: "Text",
      comment: "Contrast result: label of the text (foreground) color"
    )

    static let background = L10n.string(
      "color-contrast.background",
      defaultValue: "Background",
      comment: "Contrast result: label of the background color"
    )

    static let ratio = L10n.string(
      "color-contrast.ratio",
      defaultValue: "Contrast ratio",
      comment: "Contrast result: caption of the WCAG 2 contrast ratio"
    )

    static let normalText = L10n.string(
      "color-contrast.normal-text",
      defaultValue: "Normal text",
      comment: "Contrast result row: text of normal size"
    )

    static let largeText = L10n.string(
      "color-contrast.large-text",
      defaultValue: "Large text",
      comment: "Contrast result row: large text as WCAG defines it"
    )

    static let largeTextHelp = L10n.string(
      "color-contrast.large-text-help",
      defaultValue: "24 px and larger, or bold from 18.66 px",
      comment: "Tooltip explaining what WCAG counts as large text"
    )

    static let uiComponents = L10n.string(
      "color-contrast.ui-components",
      defaultValue: "UI components",
      comment: "Contrast result row: icons, borders and controls"
    )

    static let pass = L10n.string(
      "color-contrast.pass",
      defaultValue: "Pass",
      comment: "Contrast result: the pair meets the requirement"
    )

    static let fail = L10n.string(
      "color-contrast.fail",
      defaultValue: "Fail",
      comment: "Contrast result: the pair does not meet the requirement"
    )

    static let notDefined = L10n.string(
      "color-contrast.not-defined",
      defaultValue: "No requirement",
      comment: "VoiceOver text where WCAG has no AAA requirement for UI components"
    )

    static let aaLarge = L10n.string(
      "color-contrast.aa-large",
      defaultValue: "AA large text",
      comment: "Pick Color loupe: the ratio passes AA for large text only"
    )

    static let sampleNormal = L10n.string(
      "color-contrast.sample-normal",
      defaultValue: "Normal text, the size most people read.",
      comment: "Sample sentence shown in the two picked colors at reading size"
    )

    static let swap = L10n.string(
      "color-contrast.swap",
      defaultValue: "Swap Text and Background",
      comment: "Button that swaps the text and background colors"
    )

    static let pickText = L10n.string(
      "color-contrast.pick-text",
      defaultValue: "Pick Text Color",
      comment: "Button that picks the text color again from the screen"
    )

    static let pickBackground = L10n.string(
      "color-contrast.pick-background",
      defaultValue: "Pick Background Color",
      comment: "Button that picks the background color again from the screen"
    )

    static let copySummary = L10n.string(
      "color-contrast.copy-summary",
      defaultValue: "Copy Summary",
      comment: "Button that copies the contrast result as plain text"
    )

    static let suggestion = L10n.string(
      "color-contrast.suggestion",
      defaultValue: "Nearest text color that passes AA",
      comment: "Label above a suggested text color of the same hue that passes WCAG AA"
    )

    static let suggestionNone = L10n.string(
      "color-contrast.suggestion-none",
      defaultValue: "No shade of this text color passes AA on this background. This does:",
      comment: "Shown when no lightness of the text color's hue passes WCAG AA; a black or white swatch that does pass follows"
    )

    static let hintText = L10n.string(
      "color-contrast.hint-text",
      defaultValue: "Click to set the text color · Esc to go back",
      comment: "Hint under the loupe while picking the text color for a contrast check"
    )

    static let hintBackground = L10n.string(
      "color-contrast.hint-background",
      defaultValue: "Click to set the background · Esc to go back",
      comment: "Hint under the loupe while picking the background color for a contrast check"
    )

    static func summaryColors(text: String, background: String) -> String {
      L10n.format(
        "color-contrast.summary-colors",
        defaultValue: "Text %1$@ on background %2$@",
        comment: "First line of the copied contrast summary. %1$@ is the text color, %2$@ the background color, both hex",
        text, background
      )
    }

    static func summaryRatio(_ ratio: String) -> String {
      L10n.format(
        "color-contrast.summary-ratio",
        defaultValue: "Contrast ratio %@ (WCAG 2)",
        comment: "Second line of the copied contrast summary. %@ is the ratio, for example 4.62:1",
        ratio
      )
    }
  }
}
