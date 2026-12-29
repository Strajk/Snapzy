//
//  L10n+Compare.swift
//  Snapzy
//
//  Localized strings for the compare window and its entry points.
//

import Foundation

extension L10n {
  enum Compare {
    nonisolated static let menuItem = L10n.string(
      "compare.menu-item",
      defaultValue: "Compare",
      comment: "Action that opens two selected screenshots side by side in the compare window"
    )

    nonisolated static let menuHelp = L10n.string(
      "compare.menu-help",
      defaultValue: "Compare the two selected screenshots",
      comment: "Tooltip of the Compare action in the History selection bar"
    )

    nonisolated static let windowTitle = L10n.string(
      "compare.window-title",
      defaultValue: "Compare Screenshots",
      comment: "Title of the compare window"
    )

    nonisolated static let before = L10n.string(
      "compare.before",
      defaultValue: "Before",
      comment: "Label of the first capture in a comparison"
    )

    nonisolated static let after = L10n.string(
      "compare.after",
      defaultValue: "After",
      comment: "Label of the second capture in a comparison"
    )

    nonisolated static let modeSlider = L10n.string(
      "compare.mode-slider",
      defaultValue: "Slider",
      comment: "Compare mode with a draggable divider"
    )

    nonisolated static let modeSideBySide = L10n.string(
      "compare.mode-side-by-side",
      defaultValue: "Side by Side",
      comment: "Compare mode that shows both captures next to each other"
    )

    nonisolated static let modeDifference = L10n.string(
      "compare.mode-difference",
      defaultValue: "Difference",
      comment: "Compare mode that highlights what changed"
    )

    nonisolated static let modeAccessibility = L10n.string(
      "compare.mode-accessibility",
      defaultValue: "Compare mode",
      comment: "VoiceOver label of the compare mode picker"
    )

    nonisolated static let swap = L10n.string(
      "compare.swap",
      defaultValue: "Swap",
      comment: "Button that exchanges Before and After"
    )

    nonisolated static let swapHelp = L10n.string(
      "compare.swap-help",
      defaultValue: "Swap Before and After",
      comment: "Tooltip of the Swap button"
    )

    nonisolated static let copySideBySideHelp = L10n.string(
      "compare.copy-side-by-side-help",
      defaultValue: "Copy as one side-by-side image",
      comment: "Tooltip of Copy when it copies a labelled side-by-side image"
    )

    nonisolated static let copyDifferenceHelp = L10n.string(
      "compare.copy-difference-help",
      defaultValue: "Copy the difference image",
      comment: "Tooltip of Copy when it copies the difference view"
    )

    nonisolated static let saveSideBySideHelp = L10n.string(
      "compare.save-side-by-side-help",
      defaultValue: "Save as one side-by-side image",
      comment: "Tooltip of Save As when it saves a labelled side-by-side image"
    )

    nonisolated static let saveDifferenceHelp = L10n.string(
      "compare.save-difference-help",
      defaultValue: "Save the difference image",
      comment: "Tooltip of Save As when it saves the difference view"
    )

    nonisolated static let fileSuffixComparison = L10n.string(
      "compare.file-suffix-comparison",
      defaultValue: "comparison",
      comment: "Added to the suggested file name of a saved side-by-side image"
    )

    nonisolated static let fileSuffixDifference = L10n.string(
      "compare.file-suffix-difference",
      defaultValue: "difference",
      comment: "Added to the suggested file name of a saved difference image"
    )

    nonisolated static func saved(_ fileName: String) -> String {
      L10n.format(
        "compare.saved",
        defaultValue: "Saved “%@”",
        comment: "Toast after saving a comparison. %@ is the file name.",
        fileName
      )
    }

    nonisolated static let loading = L10n.string(
      "compare.loading",
      defaultValue: "Opening captures…",
      comment: "Shown while the two captures are read"
    )

    nonisolated static let computing = L10n.string(
      "compare.computing",
      defaultValue: "Comparing…",
      comment: "Shown while the difference is calculated"
    )

    nonisolated static let tolerance = L10n.string(
      "compare.tolerance",
      defaultValue: "Tolerance",
      comment: "Label of the slider that sets how large a color difference must be to count"
    )

    nonisolated static let toleranceHelp = L10n.string(
      "compare.tolerance-help",
      defaultValue: "Color differences up to this size are ignored. Raise it to hide antialiasing and compression noise.",
      comment: "Tooltip of the tolerance slider"
    )

    nonisolated static func changed(_ percentage: String) -> String {
      L10n.format(
        "compare.changed",
        defaultValue: "%@ changed",
        comment: "Share of the image that changed. %@ is a percentage such as 3.2%.",
        percentage
      )
    }

    nonisolated static let identical = L10n.string(
      "compare.identical",
      defaultValue: "Identical",
      comment: "Shown when both captures have exactly the same pixels"
    )

    nonisolated static let withinTolerance = L10n.string(
      "compare.within-tolerance",
      defaultValue: "Only differences within tolerance",
      comment: "Shown when captures differ, but by no more than the tolerance"
    )

    nonisolated static func differentSizes(_ before: String, _ after: String) -> String {
      L10n.format(
        "compare.different-sizes",
        defaultValue: "Different sizes (%1$@ and %2$@): aligned at the top left, and the area only one capture covers counts as changed.",
        comment: "Notice when captures differ in size. %1$@ and %2$@ are sizes such as 1200 × 800 px.",
        before, after
      )
    }

    nonisolated static func differentScales(_ before: String, _ after: String) -> String {
      L10n.format(
        "compare.different-scales",
        defaultValue: "Captured at %1$@ and %2$@: compared pixel for pixel, so content appears at different sizes.",
        comment: "Notice when captures have a different pixel density. %1$@ and %2$@ are scales such as 1x and 2x.",
        before, after
      )
    }

    nonisolated static let failedTitle = L10n.string(
      "compare.failed-title",
      defaultValue: "Can’t compare these captures",
      comment: "Title shown in the compare window when it cannot show the captures"
    )

    nonisolated static let needsTwoScreenshots = L10n.string(
      "compare.needs-two",
      defaultValue: "Select exactly two screenshots to compare.",
      comment: "Why Compare did not open: the selection is not exactly two captures"
    )

    nonisolated static let screenshotsOnly = L10n.string(
      "compare.screenshots-only",
      defaultValue: "Only screenshots can be compared, not videos or GIFs.",
      comment: "Why Compare did not open: the selection has a video or GIF"
    )

    nonisolated static func fileMissing(_ fileName: String) -> String {
      L10n.format(
        "compare.file-missing",
        defaultValue: "“%@” can’t be found. It may have been moved or deleted.",
        comment: "Why Compare did not open. %@ is a file name.",
        fileName
      )
    }

    nonisolated static func fileUnreadable(_ fileName: String) -> String {
      L10n.format(
        "compare.file-unreadable",
        defaultValue: "“%@” can’t be read as an image.",
        comment: "Why the compare window shows an error. %@ is a file name.",
        fileName
      )
    }

    nonisolated static func fileTooLarge(_ fileName: String) -> String {
      L10n.format(
        "compare.file-too-large",
        defaultValue: "“%@” is too large to compare.",
        comment: "Why the compare window shows an error. %@ is a file name.",
        fileName
      )
    }

    nonisolated static let notEnoughMemory = L10n.string(
      "compare.not-enough-memory",
      defaultValue: "There is not enough memory to compare these captures.",
      comment: "Why the compare window shows an error"
    )

    nonisolated static let exportTooLarge = L10n.string(
      "compare.export-too-large",
      defaultValue: "This comparison is too large to export as one image.",
      comment: "Error toast when a comparison is too large to copy or save"
    )

    nonisolated static let exportFailed = L10n.string(
      "compare.export-failed",
      defaultValue: "The comparison couldn’t be exported in this format. Try PNG.",
      comment: "Error toast when a comparison cannot be encoded"
    )

    nonisolated static let dividerAccessibility = L10n.string(
      "compare.divider-accessibility",
      defaultValue: "Divider between Before and After",
      comment: "VoiceOver label of the divider between Before and After"
    )

    nonisolated static let zoomAccessibility = L10n.string(
      "compare.zoom-accessibility",
      defaultValue: "Zoom",
      comment: "VoiceOver label of the zoom menu"
    )
  }
}
