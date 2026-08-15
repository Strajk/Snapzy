//
//  AnnotateRecentExportImagesStrip.swift
//  Snapzy
//
//  Thumbnail row of recent export-folder images on the empty Annotate canvas.
//

import SwiftUI

struct AnnotateRecentExportImagesStrip: View {
  let urls: [URL]
  let onOpen: (URL) -> Void

  var body: some View {
    HStack(spacing: 10) {
      ForEach(urls, id: \.path) { url in
        AnnotateRecentExportImageCell(url: url) {
          onOpen(url)
        }
      }
    }
    .padding(.top, 4)
  }
}

private struct AnnotateRecentExportImageCell: View {
  let url: URL
  let onOpen: () -> Void

  @State private var thumbnail: NSImage?

  var body: some View {
    Button(action: onOpen) {
      VStack(spacing: 6) {
        Group {
          if let thumbnail {
            Image(nsImage: thumbnail)
              .resizable()
              .aspectRatio(contentMode: .fill)
          } else {
            Color.secondary.opacity(0.15)
          }
        }
        .frame(width: 88, height: 56)
        .clipped()
        .cornerRadius(6)
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )

        Text(AnnotateRecentExportImages.caption(for: url))
          .font(.caption2)
          .foregroundColor(.secondary)
          .lineLimit(1)
          .frame(width: 88)
      }
    }
    .buttonStyle(.plain)
    .help(url.lastPathComponent)
    .task(id: url) {
      thumbnail = await ThumbnailGenerator.generateImageThumbnail(from: url, maxSize: 176)
    }
  }
}
