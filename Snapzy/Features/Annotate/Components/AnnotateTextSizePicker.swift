//
//  AnnotateTextSizePicker.swift
//  Snapzy
//
//  Point-size readout that opens a type-scale menu. The slider stays
//  beside it for in-between everyday sizes.
//

import AppKit
import SwiftUI

struct AnnotateTextSizeButton: View {
  @Binding var size: CGFloat
  var fontName: String = AnnotateFontCatalog.defaultStoredName
  var width: CGFloat = 42
  var height: CGFloat = 26
  var arrowEdge: Edge = .bottom

  @State private var showsPopover = false

  var body: some View {
    Button {
      showsPopover.toggle()
    } label: {
      HStack(spacing: 3) {
        Text(verbatim: "\(Int(size.rounded()))")
          .font(Typography.labelSmall)
          .foregroundColor(.primary)
          .monospacedDigit()
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .trailing)

        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .bold))
          .foregroundColor(.secondary)
      }
      .padding(.horizontal, 6)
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
    .help(L10n.Common.size)
    .accessibilityLabel(L10n.Common.size)
    .accessibilityValue("\(Int(size.rounded()))")
    .popover(isPresented: $showsPopover, arrowEdge: arrowEdge) {
      AnnotateTextSizePopover(
        selectedSize: size,
        fontName: fontName,
        onSelect: { newSize in
          size = newSize
          showsPopover = false
        }
      )
    }
  }
}

private struct AnnotateTextSizePopover: View {
  let selectedSize: CGFloat
  let fontName: String
  let onSelect: (CGFloat) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(L10n.Common.size)
        .font(Typography.labelMedium)
        .foregroundColor(SidebarColors.labelSecondary)
        .padding(.horizontal, 8)

      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(AnnotateTextSize.presets, id: \.self) { preset in
              if preset == 96 {
                Divider()
                  .padding(.vertical, 4)
                  .padding(.horizontal, 6)
              }

              AnnotateTextSizeRow(
                preset: preset,
                isSelected: abs(preset - selectedSize) < 0.5,
                fontName: fontName,
                action: { onSelect(preset) }
              )
              .id(preset)
            }
          }
        }
        .frame(maxHeight: 340)
        .onAppear {
          DispatchQueue.main.async {
            proxy.scrollTo(nearestPreset(to: selectedSize), anchor: .center)
          }
        }
      }
    }
    .padding(10)
    .frame(width: 92, alignment: .leading)
  }

  private func nearestPreset(to size: CGFloat) -> CGFloat {
    AnnotateTextSize.presets.min { lhs, rhs in
      abs(lhs - size) < abs(rhs - size)
    } ?? size
  }
}

private struct AnnotateTextSizeRow: View {
  let preset: CGFloat
  let isSelected: Bool
  let fontName: String
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: "checkmark")
          .font(.system(size: 10, weight: .bold))
          .foregroundColor(.accentColor)
          .opacity(isSelected ? 1 : 0)
          .frame(width: 12)

        Text(verbatim: "\(Int(preset))")
          .font(Font(previewFont))
          .foregroundColor(.primary)
          .monospacedDigit()
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .frame(minHeight: 24)
      .background(
        RoundedRectangle(cornerRadius: 6)
          .fill(rowBackground)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .accessibilityLabel("\(Int(preset))")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var previewFont: NSFont {
    let previewSize = min(preset, 18)
    return AnnotateFontCatalog.font(named: fontName, size: previewSize)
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
