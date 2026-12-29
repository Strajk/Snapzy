//
//  CompareMainView.swift
//  Snapzy
//
//  Layout of the compare window: toolbar, canvas, bottom bar.
//

import SwiftUI

struct CompareMainView: View {
  @ObservedObject var session: CompareSession
  @ObservedObject private var themeManager = ThemeManager.shared
  let onCanvasReady: (CompareCanvasNSView) -> Void
  let onCopy: () -> Void
  let onSave: () -> Void

  private static let barHeight: CGFloat = 44
  private static let trafficLightsWidth: CGFloat = 84
  private static let zoomPresets = [25, 50, 75, 100, 150, 200, 400, 800, 1_600]

  var body: some View {
    VStack(spacing: 0) {
      toolbar
      Divider()
      if let notice = session.alignmentNotice {
        noticeBar(notice)
        Divider()
      }
      canvas
      Divider()
      bottomBar
    }
    .preferredColorScheme(themeManager.systemAppearance)
    .ignoresSafeArea(.all, edges: .top)
  }

  // MARK: - Toolbar

  private var toolbar: some View {
    HStack(spacing: 8) {
      Spacer().frame(width: Self.trafficLightsWidth)
      Spacer(minLength: 0)
      // Translated mode names can be long; icons alone still fit the smallest window.
      ViewThatFits(in: .horizontal) {
        modePicker(showsTitles: true)
        modePicker(showsTitles: false)
      }
      Spacer(minLength: 0)
      LiquidGlassActionButton(title: L10n.Compare.swap, icon: "arrow.left.arrow.right", action: session.swap)
        .disabled(session.phase != .ready)
        .help("\(L10n.Compare.swapHelp) (S)")
      LiquidGlassActionButton(title: L10n.Common.copy, icon: "doc.on.doc", action: onCopy)
        .disabled(!session.canExport)
        .help("\(exportsDifference ? L10n.Compare.copyDifferenceHelp : L10n.Compare.copySideBySideHelp) (⌘C)")
      LiquidGlassActionButton(
        title: L10n.Common.saveAs, icon: "square.and.arrow.down", action: onSave
      )
      .disabled(!session.canExport)
      .help("\(exportsDifference ? L10n.Compare.saveDifferenceHelp : L10n.Compare.saveSideBySideHelp) (⌘S)")
    }
    .padding(.horizontal, 12)
    .frame(height: Self.barHeight)
  }

  private var exportsDifference: Bool {
    session.mode == .difference
  }

  private func modePicker(showsTitles: Bool) -> some View {
    LiquidGlassSegmentedControl(
      items: CompareMode.allCases,
      selection: $session.mode,
      activeGlassTint: nil,
      controlHeight: ControlMetrics.toolbarButton
    ) { mode in
      HStack(spacing: 5) {
        Image(systemName: mode.systemImage)
        if showsTitles {
          Text(mode.title)
        }
      }
      .lineLimit(1)
      .fixedSize()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(mode.title)
      .help("\(mode.title) (\(mode.shortcut))")
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(L10n.Compare.modeAccessibility)
  }

  private func noticeBar(_ text: String) -> some View {
    Label(text, systemImage: "info.circle")
      .font(.system(size: 11.5))
      .foregroundStyle(LiquidGlassTokens.inkBody)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 16)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity)
  }

  // MARK: - Canvas

  private var canvas: some View {
    ZStack {
      CompareCanvasView(session: session, onReady: onCanvasReady)
      switch session.phase {
      case .loading:
        ProgressView(L10n.Compare.loading).controlSize(.small)
      case .failed(let message):
        failure(message)
      case .ready:
        sideLabels
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
  }

  private func failure(_ message: String) -> some View {
    VStack(spacing: 10) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 28, weight: .medium))
        .foregroundStyle(LiquidGlassTokens.inkMuted)
      Text(L10n.Compare.failedTitle).font(.system(size: 15, weight: .semibold))
      Text(message)
        .font(.system(size: 12))
        .foregroundStyle(LiquidGlassTokens.inkBody)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 380)
    }
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder
  private var sideLabels: some View {
    switch session.mode {
    case .slider:
      HStack(alignment: .top) {
        sideLabel(L10n.Compare.before, session.beforeSource)
        Spacer(minLength: 8)
        sideLabel(L10n.Compare.after, session.afterSource)
      }
      .padding(8)
      .frame(maxHeight: .infinity, alignment: .top)
    case .sideBySide:
      HStack(spacing: 0) {
        sideLabel(L10n.Compare.before, session.beforeSource)
          .padding(8)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        sideLabel(L10n.Compare.after, session.afterSource)
          .padding(8)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    case .difference:
      if case .computing = session.differenceState {
        ProgressView(L10n.Compare.computing)
          .controlSize(.small)
          .padding(16)
          .background(.regularMaterial, in: Radius.rect(Radius.card))
      }
    }
  }

  /// Solid dark chip: it sits on arbitrary capture content.
  private func sideLabel(_ title: String, _ source: CompareSource) -> some View {
    HStack(spacing: 6) {
      Text(title).fontWeight(.semibold)
      Text(HistoryFormatterCache.recordDate.string(from: source.capturedAt)).opacity(0.72)
    }
    .font(.system(size: 11))
    .lineLimit(1)
    .foregroundColor(.white)
    .padding(.horizontal, 10)
    .frame(height: 24)
    .background(Color.black.opacity(0.68), in: Capsule(style: .continuous))
    .help(source.url.lastPathComponent)
    .accessibilityElement(children: .combine)
  }

  // MARK: - Bottom bar

  private var bottomBar: some View {
    HStack(spacing: 12) {
      zoomPicker
      Spacer(minLength: 0)
      if session.mode == .difference {
        differenceControls
      }
    }
    .padding(.horizontal, 12)
    .frame(height: Self.barHeight)
    .disabled(session.phase != .ready)
  }

  private var zoomPicker: some View {
    Menu {
      ForEach(Self.zoomPresets, id: \.self) { percent in
        Button("\(percent)%") { session.viewport.zoom(toPercent: percent) }
      }
      Divider()
      Button("1:1") { session.viewport.zoomToActualPixels() }
      Button(L10n.AnnotateUI.fitWithShortcut("⌘0")) { session.viewport.fit() }
    } label: {
      HStack(spacing: 4) {
        Text("\(session.viewport.displayedPercent)%")
          .font(.system(size: 11.5, weight: .medium))
          .monospacedDigit()
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
      }
      .foregroundStyle(LiquidGlassTokens.inkBody)
      .padding(.horizontal, 10)
      .frame(height: ControlMetrics.bottomBarControl)
      .liquidGlassControl(
        isActive: false, in: Capsule(style: .continuous), showsRestingSurface: true, activeGlassTint: nil
      )
    }
    // `.borderlessButton` would rebuild the label and drop its glass surface.
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .accessibilityLabel(L10n.Compare.zoomAccessibility)
    .accessibilityValue("\(session.viewport.displayedPercent)%")
  }

  @ViewBuilder
  private var differenceControls: some View {
    if case .failed = session.differenceState {
      Label(L10n.Compare.notEnoughMemory, systemImage: "exclamationmark.triangle")
        .font(.system(size: 11.5))
    } else {
      if let summary = session.differenceSummary {
        Text(summary)
          .font(.system(size: 11.5, weight: .semibold))
          .monospacedDigit()
      }
      HStack(spacing: 8) {
        Text(L10n.Compare.tolerance).foregroundStyle(LiquidGlassTokens.inkBody)
        Slider(
          value: Binding(
            get: { Double(session.tolerancePercent) },
            set: { session.setTolerance(Int($0.rounded())) }
          ),
          in: Double(CompareSession.toleranceRange.lowerBound) ... Double(CompareSession.toleranceRange.upperBound)
        )
        .controlSize(.small)
        .frame(width: 150)
        .accessibilityLabel(L10n.Compare.tolerance)
        .accessibilityValue("\(session.tolerancePercent)%")
        Text("\(session.tolerancePercent)%")
          .monospacedDigit()
          .frame(width: 32, alignment: .trailing)
      }
      .font(.system(size: 11.5))
      .help("\(L10n.Compare.toleranceHelp) ([ ])")
    }
  }
}
