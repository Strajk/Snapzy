//
//  VideoEditorFrameControl.swift
//  Snapzy
//
//  Camera chip beside the playback controls: Copy, Save or Annotate the frame on screen.
//

import AppKit
import SwiftUI

/// Sized like `TimelineZoomControls`. While a slow frame renders, the same chip shows progress and
/// cancels, so the row never changes width.
struct VideoEditorFrameControl: View {
  @ObservedObject var grabber: VideoEditorFrameGrabController
  @ObservedObject private var shortcuts = VideoEditorShortcutManager.shared
  /// Holds the frame the user is looking at while they choose from the menu.
  let onOpen: () -> Void
  @State private var anchor = MenuAnchor()
  @State private var isMenuOpen = false

  init(grabber: VideoEditorFrameGrabController, onOpen: @escaping () -> Void) {
    self.grabber = grabber
    self.onOpen = onOpen
  }

  var body: some View {
    Group {
      if grabber.showsProgress {
        Button(action: grabber.cancel) {
          chip {
            ProgressView()
              .controlSize(.small)
              .scaleEffect(0.7)
          } trailing: {
            Image(systemName: "xmark")
              .opacity(grabber.canCancel ? 1 : 0.4)
          }
        }
        .keyboardShortcut(.cancelAction)
        .disabled(!grabber.canCancel)
        .accessibilityLabel(L10n.VideoFrame.cancel)
        .help(L10n.VideoFrame.cancel)
      } else {
        Button(action: presentMenu) {
          chip {
            Image(systemName: "camera")
              .font(.system(size: 11, weight: .medium))
          } trailing: {
            Image(systemName: "chevron.down")
          }
        }
        .disabled(grabber.runningAction != nil)
        .accessibilityLabel(L10n.VideoFrame.menu)
        .help(L10n.VideoFrame.menuHelp)
      }
    }
    .buttonStyle(.plain)
    .background(MenuAnchorView(anchor: anchor))
    .liquidGlassChrome(
      shape: Capsule(style: .continuous),
      isVisible: true,
      isActive: isMenuOpen || grabber.showsProgress
    )
  }

  private func chip(
    @ViewBuilder leading: () -> some View,
    @ViewBuilder trailing: () -> some View
  ) -> some View {
    HStack(spacing: 4) {
      leading()
        .frame(width: 15, height: 13)
      trailing()
        .font(.system(size: 7, weight: .bold))
        .frame(width: 7, height: 13)
    }
    .foregroundColor(.secondary)
    .padding(.horizontal, 9)
    .padding(.vertical, 6)
    .contentShape(Capsule(style: .continuous))
  }

  private func presentMenu() {
    guard let view = anchor.view else { return }
    onOpen()
    let menu = NSMenu()
    menu.autoenablesItems = false
    for action in VideoEditorFrameAction.allCases {
      let kind = action.shortcutKind
      let shortcut = shortcuts.activeShortcut(for: kind)
      let item = ClosureMenuItem(title: kind.displayName, keyEquivalent: shortcut?.menuKeyEquivalent ?? "") {
        grabber.perform(action)
      }
      item.keyEquivalentModifierMask = shortcut?.menuModifierFlags ?? []
      item.image = NSImage(systemSymbolName: kind.icon, accessibilityDescription: nil)
      menu.addItem(item)
    }
    isMenuOpen = true
    let origin = NSPoint(x: 0, y: view.isFlipped ? view.bounds.height + 4 : -4)
    menu.popUp(positioning: nil, at: origin, in: view)
    isMenuOpen = false
  }
}

extension View {
  /// In a bar too narrow for the frame control, a slow frame started by shortcut takes this view's
  /// place while it renders, so progress and cancel stay reachable.
  func videoFrameProgress(_ grabber: VideoEditorFrameGrabController, isActive: Bool) -> some View {
    modifier(VideoFrameProgressSlot(grabber: grabber, isActive: isActive))
  }
}

private struct VideoFrameProgressSlot: ViewModifier {
  @ObservedObject var grabber: VideoEditorFrameGrabController
  let isActive: Bool

  func body(content: Content) -> some View {
    if isActive, grabber.showsProgress {
      content
        .hidden()
        .overlay(alignment: .trailing) { VideoEditorFrameControl(grabber: grabber) {} }
    } else {
      content
    }
  }
}
