//
//  AnnotateAlignmentControls.swift
//  Snapzy
//
//  Align / distribute controls for a multi-selection, shared by the full editor's
//  quick properties bar and the inline Capture Markup bar.
//

import SwiftUI

extension AnnotateAlignmentAction {
  /// Display order, in the groups the menus and bars separate.
  static let groups: [[AnnotateAlignmentAction]] = [
    [.left, .center, .right],
    [.top, .middle, .bottom],
    [.distributeHorizontally, .distributeVertically],
  ]

  var title: String {
    switch self {
    case .left: L10n.AnnotateAlign.left
    case .center: L10n.AnnotateAlign.center
    case .right: L10n.AnnotateAlign.right
    case .top: L10n.AnnotateAlign.top
    case .middle: L10n.AnnotateAlign.middle
    case .bottom: L10n.AnnotateAlign.bottom
    case .distributeHorizontally: L10n.AnnotateAlign.distributeHorizontally
    case .distributeVertically: L10n.AnnotateAlign.distributeVertically
    }
  }

  var symbolName: String {
    switch self {
    case .left: "align.horizontal.left"
    case .center: "align.horizontal.center"
    case .right: "align.horizontal.right"
    case .top: "align.vertical.top"
    case .middle: "align.vertical.center"
    case .bottom: "align.vertical.bottom"
    // The plain `distribute.horizontal` / `.vertical` symbols need macOS 15.
    case .distributeHorizontally: "distribute.horizontal.center"
    case .distributeVertically: "distribute.vertical.center"
    }
  }
}

/// One button per command. A command that would move nothing is dimmed.
struct AnnotateAlignmentButtons: View {
  @ObservedObject var state: AnnotateState
  let buttonWidth: CGFloat
  let height: CGFloat

  var body: some View {
    let available = state.availableAlignmentActions
    HStack(spacing: 8) {
      ForEach(AnnotateAlignmentAction.groups, id: \.self) { group in
        HStack(spacing: 2) {
          ForEach(group) { action in
            let isAvailable = available.contains(action)
            Button {
              state.alignSelectedAnnotations(action)
            } label: {
              Image(systemName: action.symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
                // Inside the glass: an opacity around it does not reach the glyph.
                .opacity(isAvailable ? 1 : 0.35)
                .frame(width: buttonWidth, height: height)
                .liquidGlassControl(isActive: false, activeGlassTint: nil)
            }
            .buttonStyle(.plain)
            .disabled(!isAvailable)
            .help(action.title)
            .accessibilityLabel(action.title)
          }
        }
      }
    }
  }
}

/// The same commands behind one button, for when the bar is short on space. Not for the
/// inline overlay: its panels sit above the level menus open at.
struct AnnotateAlignmentMenu: View {
  @ObservedObject var state: AnnotateState
  let height: CGFloat

  var body: some View {
    let available = state.availableAlignmentActions
    Menu {
      ForEach(AnnotateAlignmentAction.groups, id: \.self) { group in
        Section {
          ForEach(group) { action in
            Button {
              state.alignSelectedAnnotations(action)
            } label: {
              Label(action.title, systemImage: action.symbolName)
            }
            .disabled(!available.contains(action))
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: AnnotateAlignmentAction.left.symbolName)
          .font(.system(size: 12, weight: .medium))
        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .bold))
      }
      .foregroundColor(.secondary)
      .frame(width: 38, height: height)
      .liquidGlassControl(isActive: false, activeGlassTint: nil)
    }
    // `.borderlessButton` would keep only the first image of the label.
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .help(L10n.AnnotateAlign.title)
    .accessibilityLabel(L10n.AnnotateAlign.title)
  }
}
