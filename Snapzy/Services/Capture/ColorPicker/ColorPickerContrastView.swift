//
//  ColorPickerContrastView.swift
//  Snapzy
//
//  The contrast check inside the Pick Color result window: sample text in the two picked colors,
//  the colors themselves, the WCAG 2 ratio with what it passes, and — when it fails AA — the
//  nearest text color that would not.
//

import SwiftUI

/// Asks for one side of a contrast pair while the other side stays fixed.
nonisolated struct ColorPickerContrastPick {
  let role: ColorContrastRole
  let otherColor: ColorPickerColor

  var hint: String {
    switch role {
    case .foreground: return L10n.ColorContrast.hintText
    case .background: return L10n.ColorContrast.hintBackground
    }
  }

  func pair(picking color: ColorPickerColor) -> ColorContrastPair {
    switch role {
    case .foreground: return ColorContrastPair(foreground: color, background: otherColor)
    case .background: return ColorContrastPair(foreground: otherColor, background: color)
    }
  }

  /// What the loupe shows for `color`: the ratio and the best level it reaches for text.
  func liveText(for color: ColorPickerColor) -> String {
    let contrast = pair(picking: color).contrast
    let level: String
    if contrast.passes(.normalText, .aaa) == true {
      level = "✓ AAA"
    } else if contrast.passes(.normalText, .aa) == true {
      level = "✓ AA"
    } else if contrast.passes(.largeText, .aa) == true {
      level = "✓ \(L10n.ColorContrast.aaLarge)"
    } else {
      level = "✕ \(L10n.ColorContrast.fail)"
    }
    return "\(contrast.text)  \(level)"
  }
}

/// The contrast check on screen, with everything derived from the pair worked out once.
nonisolated struct ColorPickerContrastState: Equatable {
  enum CopyTarget: Equatable {
    case foreground
    case background
    case suggestion
    case summary
  }

  let pair: ColorContrastPair
  let contrast: ColorContrast
  let suggestion: ColorContrastSuggestion?
  /// What the last click in this view put on the clipboard.
  var copied: CopyTarget?

  init(pair: ColorContrastPair) {
    self.pair = pair
    contrast = pair.contrast
    suggestion = ColorContrastSuggestion.nearestPassingAA(for: pair)
  }

  var summary: String {
    let rows = ColorContrastUse.allCases.map { use -> String in
      let levels = [("AA", ColorContrastLevel.aa), ("AAA", .aaa)].compactMap { name, level in
        contrast.passes(use, level).map { "\(name) \($0 ? L10n.ColorContrast.pass : L10n.ColorContrast.fail)" }
      }
      return "\(use.title): \(levels.joined(separator: ", "))"
    }
    return ([
      L10n.ColorContrast.summaryColors(text: pair.foreground.hex, background: pair.background.hex),
      L10n.ColorContrast.summaryRatio(contrast.text),
    ] + rows).joined(separator: "\n")
  }
}

nonisolated extension ColorContrastUse {
  var title: String {
    switch self {
    case .normalText: return L10n.ColorContrast.normalText
    case .largeText: return L10n.ColorContrast.largeText
    case .uiComponents: return L10n.ColorContrast.uiComponents
    }
  }
}

struct ColorPickerContrastActions {
  let onPick: (ColorContrastRole) -> Void
  let onSwap: () -> Void
  let onCopy: (ColorPickerContrastState.CopyTarget) -> Void
  let onBack: () -> Void
}

struct ColorPickerContrastView: View {
  let state: ColorPickerContrastState
  let copyFormat: ColorPickerFormat
  let actions: ColorPickerContrastActions

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      sample
      colors
      ratio
      results
      if let suggestion = state.suggestion {
        suggestionRow(suggestion)
      }
      footer
    }
  }

  // MARK: - Sample

  private var sample: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        // WCAG's own sizes: 24 px is where large text starts.
        Text(L10n.ColorContrast.largeText)
          .font(.system(size: 24))
        Text(L10n.ColorContrast.sampleNormal)
          .font(.system(size: 14))
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      Image(systemName: "slider.horizontal.3")
        .font(.system(size: 16))
        .frame(width: 36, height: 36)
        .overlay(Radius.controlRect(forHeight: 36).strokeBorder(lineWidth: 1.5))
    }
    .foregroundStyle(Color(cgColor: state.pair.foreground.cgColor))
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Radius.rect(Radius.card).fill(Color(cgColor: state.pair.background.cgColor)))
    .overlay(Radius.rect(Radius.card).strokeBorder(.separator))
    .accessibilityHidden(true)
  }

  // MARK: - Colors

  private var colors: some View {
    HStack(spacing: 8) {
      VStack(spacing: 8) {
        colorRow(.foreground)
        colorRow(.background)
      }
      ContrastIconButton(
        title: L10n.ColorContrast.swap,
        systemImage: "arrow.up.arrow.down",
        action: actions.onSwap
      )
    }
  }

  private func colorRow(_ role: ColorContrastRole) -> some View {
    let isText = role == .foreground
    let color = isText ? state.pair.foreground : state.pair.background
    let target: ColorPickerContrastState.CopyTarget = isText ? .foreground : .background
    let title = isText ? L10n.ColorContrast.text : L10n.ColorContrast.background
    return HStack(spacing: 8) {
      Circle()
        .fill(Color(cgColor: color.cgColor))
        .overlay(Circle().strokeBorder(.separator))
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
      Text(title)
        .foregroundStyle(.secondary)
      Spacer(minLength: 4)
      Text(verbatim: color.hex)
        .monospaced()
        .textSelection(.enabled)
      ContrastIconButton(
        title: "\(L10n.Common.copy) \(copyFormat.string(for: color))",
        systemImage: state.copied == target ? "checkmark" : "doc.on.doc",
        value: state.copied == target ? L10n.ScreenCapture.magnifierColorCopiedFeedback : "",
        action: { actions.onCopy(target) }
      )
      ContrastIconButton(
        title: isText ? L10n.ColorContrast.pickText : L10n.ColorContrast.pickBackground,
        systemImage: "eyedropper",
        action: { actions.onPick(role) }
      )
    }
    .font(.callout)
  }

  // MARK: - Result

  private var ratio: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(L10n.ColorContrast.ratio)
        .font(.callout)
        .foregroundStyle(.secondary)
      Spacer(minLength: 8)
      Text(verbatim: state.contrast.text)
        .font(.title.monospacedDigit().weight(.semibold))
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
  }

  private var results: some View {
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
      GridRow {
        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
        Text(verbatim: "AA")
        Text(verbatim: "AAA")
      }
      .font(.caption.weight(.semibold))
      .foregroundStyle(.secondary)
      .accessibilityHidden(true)

      ForEach(ColorContrastUse.allCases, id: \.self) { use in
        GridRow {
          Text(use.title)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(use == .largeText ? L10n.ColorContrast.largeTextHelp : "")
            .accessibilityHidden(true)
          status(use, .aa)
          status(use, .aaa)
        }
      }
    }
    .font(.callout)
  }

  /// A word and a distinct symbol; the tint only repeats what they say.
  private func status(_ use: ColorContrastUse, _ level: ColorContrastLevel) -> some View {
    let passes = state.contrast.passes(use, level)
    let word = switch passes {
    case true?: L10n.ColorContrast.pass
    case false?: L10n.ColorContrast.fail
    case nil: L10n.ColorContrast.notDefined
    }
    return Group {
      if let passes {
        HStack(spacing: 4) {
          Image(systemName: passes ? "checkmark.circle.fill" : "xmark.octagon")
            .foregroundStyle(passes ? Color.green : Color.red)
          Text(word)
        }
      } else {
        Text(verbatim: "–").foregroundStyle(.secondary)
      }
    }
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(use.title), \(level == .aa ? "AA" : "AAA")")
    .accessibilityValue(word)
  }

  // MARK: - Suggestion

  private func suggestionRow(_ suggestion: ColorContrastSuggestion) -> some View {
    let isCopied = state.copied == .suggestion
    let pair = ColorContrastPair(foreground: suggestion.color, background: state.pair.background)
    let caption = suggestion.keepsHue ? L10n.ColorContrast.suggestion : L10n.ColorContrast.suggestionNone
    return VStack(alignment: .leading, spacing: 6) {
      Text(caption)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Button {
        actions.onCopy(.suggestion)
      } label: {
        HStack(spacing: 10) {
          Text(verbatim: "Aa")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(cgColor: pair.foreground.cgColor))
            .frame(width: 40, height: 28)
            .background(Radius.controlRect(forHeight: 28).fill(Color(cgColor: pair.background.cgColor)))
            .overlay(Radius.controlRect(forHeight: 28).strokeBorder(.separator))
          Text(verbatim: suggestion.color.hex)
            .monospaced()
          Text(verbatim: pair.contrast.text)
            .monospacedDigit()
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
          Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
            .foregroundStyle(isCopied ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(width: 16)
        }
        .font(.callout)
        .padding(8)
        .modifier(ContrastHoverFill(shape: Radius.rect(Radius.card), restingOpacity: 0.5))
      }
      .buttonStyle(.plain)
      .help("\(L10n.Common.copy) \(copyFormat.string(for: suggestion.color))")
      .accessibilityLabel("\(L10n.Common.copy) \(suggestion.color.hex), \(pair.contrast.text)")
      .accessibilityValue(isCopied ? L10n.ScreenCapture.magnifierColorCopiedFeedback : "")
    }
  }

  // MARK: - Footer

  private var footer: some View {
    HStack(spacing: 12) {
      Button(action: actions.onBack) {
        Label(L10n.ColorContrast.back, systemImage: "chevron.backward")
          .padding(.horizontal, 4)
      }
      .keyboardShortcut("[", modifiers: .command)
      .help("\(L10n.ColorContrast.back) (⌘[)")

      Spacer(minLength: 0)

      Button { actions.onCopy(.summary) } label: {
        Label(
          L10n.ColorContrast.copySummary,
          systemImage: state.copied == .summary ? "checkmark" : "doc.on.doc"
        )
        .padding(.horizontal, 4)
      }
      .buttonStyle(.borderedProminent)
      .keyboardShortcut(.defaultAction)
      .accessibilityValue(state.copied == .summary ? L10n.ScreenCapture.magnifierColorCopiedFeedback : "")
    }
    .controlSize(.large)
  }
}

private struct ContrastIconButton: View {
  let title: String
  let systemImage: String
  var value = ""
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .frame(width: 28, height: 28)
        .modifier(ContrastHoverFill(shape: Radius.controlRect(forHeight: 28), restingOpacity: 0))
    }
    .buttonStyle(.plain)
    .help(title)
    .accessibilityLabel(title)
    .accessibilityValue(value)
  }
}

private struct ContrastHoverFill<S: Shape>: ViewModifier {
  let shape: S
  let restingOpacity: Double

  @State private var isHovering = false

  func body(content: Content) -> some View {
    content
      .background(shape.fill(.quaternary.opacity(isHovering ? 1 : restingOpacity)))
      .contentShape(shape)
      .onHover { isHovering = $0 }
  }
}
