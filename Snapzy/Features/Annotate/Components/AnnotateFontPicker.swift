//
//  AnnotateFontPicker.swift
//  Snapzy
//
//  Shared font-family popover and bold toggle for annotate text controls.
//

import AppKit
import SwiftUI

struct AnnotateFontFamilyButton: View {
  let selectedFontName: String
  var width: CGFloat = 112
  var height: CGFloat = 26
  var arrowEdge: Edge = .bottom
  let onSelect: (String) -> Void

  @State private var showsPopover = false

  var body: some View {
    Button {
      showsPopover.toggle()
    } label: {
      HStack(spacing: 4) {
        Text(verbatim: AnnotateFontCatalog.displayName(for: selectedFontName))
          .font(Font(previewFont))
          .foregroundColor(.primary)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)

        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .bold))
          .foregroundColor(.secondary)
      }
      .padding(.horizontal, 7)
      .frame(width: width, height: height)
      .background(
        RoundedRectangle(cornerRadius: 7)
          .fill(SidebarColors.itemDefault)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7)
          .stroke(Color.secondary.opacity(0.14), lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
    .help(AnnotateFontCatalog.displayName(for: selectedFontName))
    .accessibilityLabel(L10n.AnnotateUI.font)
    .popover(isPresented: $showsPopover, arrowEdge: arrowEdge) {
      AnnotateFontPickerPopover(
        selectedFontName: selectedFontName,
        onSelectFamily: { fontName in
          onSelect(fontName)
          showsPopover = false
        },
        onSelectWeight: onSelect
      )
    }
  }

  private var previewFont: NSFont {
    AnnotateFontCatalog.font(named: selectedFontName, size: 12)
  }
}

struct AnnotateFontBoldToggle: View {
  let selectedFontName: String
  var width: CGFloat = 28
  var height: CGFloat = 26
  let onSelect: (String) -> Void

  private var isBold: Bool {
    AnnotateFontCatalog.isBold(selectedFontName)
  }

  private var canToggle: Bool {
    AnnotateFontCatalog.supportsBold(selectedFontName)
  }

  var body: some View {
    Button {
      guard let nextName = AnnotateFontCatalog.togglingBold(of: selectedFontName) else { return }
      onSelect(nextName)
    } label: {
      Text(verbatim: "B")
        .font(.system(size: 12, weight: .bold))
        .foregroundColor(isBold ? .accentColor : .secondary)
        .frame(width: width, height: height)
        .background(
          RoundedRectangle(cornerRadius: 7)
            .fill(isBold ? Color.accentColor.opacity(0.16) : SidebarColors.itemDefault)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7)
            .stroke(
              isBold ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.14),
              lineWidth: 1
            )
        )
    }
    .buttonStyle(.plain)
    .disabled(!canToggle)
    .opacity(canToggle ? 1 : 0.42)
    .help(L10n.AnnotateUI.fontBold)
    .accessibilityLabel(L10n.AnnotateUI.fontBold)
    .accessibilityAddTraits(isBold ? .isSelected : [])
  }
}

struct AnnotateFontPickerPopover: View {
  let selectedFontName: String
  let onSelectFamily: (String) -> Void
  let onSelectWeight: (String) -> Void

  private var groups: [(category: AnnotateFontCatalog.Category, families: [AnnotateFontCatalog.Family])] {
    AnnotateFontCatalog.groupedAvailableFamilies()
  }

  private var selectedMatch: (family: AnnotateFontCatalog.Family, isBold: Bool)? {
    AnnotateFontCatalog.match(selectedFontName)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      header

      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            ForEach(groups, id: \.category) { group in
              VStack(alignment: .leading, spacing: 3) {
                Text(group.category.title)
                  .font(Typography.labelSmall)
                  .foregroundColor(SidebarColors.labelSecondary)
                  .padding(.horizontal, 8)
                  .padding(.top, 2)

                ForEach(group.families) { family in
                  AnnotateFontFamilyRow(
                    family: family,
                    isSelected: selectedMatch?.family.id == family.id,
                    previewBold: (selectedMatch?.isBold ?? false) && family.supportsBold
                  ) {
                    onSelectFamily(AnnotateFontCatalog.selecting(family, preservingWeightOf: selectedFontName))
                  }
                  .id(family.id)
                }
              }
            }
          }
          .padding(.bottom, 2)
        }
        .frame(maxHeight: 360)
        .onAppear {
          guard let id = selectedMatch?.family.id else { return }
          DispatchQueue.main.async {
            proxy.scrollTo(id, anchor: .center)
          }
        }
      }
    }
    .padding(10)
    .frame(width: 248, alignment: .leading)
  }

  private var header: some View {
    HStack(spacing: 8) {
      Text(L10n.AnnotateUI.font)
        .font(Typography.labelMedium)
        .foregroundColor(SidebarColors.labelSecondary)
        .lineLimit(1)

      Spacer(minLength: 8)

      AnnotateFontWeightSegment(
        selectedFontName: selectedFontName,
        onSelect: onSelectWeight
      )
    }
    .padding(.horizontal, 4)
  }
}

private struct AnnotateFontWeightSegment: View {
  let selectedFontName: String
  let onSelect: (String) -> Void

  private var isBold: Bool {
    AnnotateFontCatalog.isBold(selectedFontName)
  }

  private var canToggle: Bool {
    AnnotateFontCatalog.supportsBold(selectedFontName)
  }

  var body: some View {
    HStack(spacing: 3) {
      weightButton(title: L10n.AnnotateUI.fontRegular, selected: !isBold) {
        setBold(false)
      }
      weightButton(title: L10n.AnnotateUI.fontBold, selected: isBold) {
        setBold(true)
      }
    }
    .opacity(canToggle ? 1 : 0.45)
    .disabled(!canToggle)
  }

  private func weightButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 10, weight: .semibold))
        .foregroundColor(selected ? .accentColor : .secondary)
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(
          RoundedRectangle(cornerRadius: 6)
            .fill(selected ? Color.accentColor.opacity(0.16) : SidebarColors.itemDefault)
        )
    }
    .buttonStyle(.plain)
  }

  private func setBold(_ bold: Bool) {
    guard bold != isBold, let nextName = AnnotateFontCatalog.togglingBold(of: selectedFontName) else { return }
    onSelect(nextName)
  }
}

private struct AnnotateFontFamilyRow: View {
  let family: AnnotateFontCatalog.Family
  let isSelected: Bool
  let previewBold: Bool
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: "checkmark")
          .font(.system(size: 10, weight: .bold))
          .foregroundColor(.accentColor)
          .opacity(isSelected ? 1 : 0)
          .frame(width: 12)

        Text(verbatim: family.displayName)
          .font(Font(previewFont))
          .foregroundColor(.primary)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .background(
        RoundedRectangle(cornerRadius: 6)
          .fill(rowBackground)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .help(family.displayName)
    .onHover { isHovering = $0 }
    .accessibilityLabel(family.displayName)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var previewFont: NSFont {
    let stored = AnnotateFontCatalog.storedName(for: family, bold: previewBold)
    return AnnotateFontCatalog.font(named: stored, size: 15)
  }

  private var rowBackground: Color {
    if isSelected {
      return Color.accentColor.opacity(0.14)
    }
    if isHovering {
      return Color.primary.opacity(0.05)
    }
    return .clear
  }
}
