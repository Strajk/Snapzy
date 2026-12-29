//
//  CompareExporter.swift
//  Snapzy
//
//  Renders a comparison as one image and hands it to the app's encoder and clipboard.
//

import AppKit

nonisolated enum CompareExporter {
  /// Everything an export needs, so it can run off the main thread.
  struct Request: Sendable {
    let pair: ComparePair
    let before: CompareImage
    let after: CompareImage
    /// `nil` exports side by side.
    let difference: CompareDifference?
    let threshold: Int
    let style: CompareStyle
    let beforeLabel: String
    let afterLabel: String
  }

  enum Failure: Error {
    case tooLarge
    case encoding
  }

  /// Two of the largest captures side by side would need over a gigabyte for one bitmap, and
  /// most apps could not open the result.
  static let maximumPixelCount = 300_000_000

  // MARK: - Rendering

  static func render(_ request: Request) throws -> NSImage {
    // Points the way the newer capture was taken, so the export opens at a familiar size.
    let pixelScale = max(request.after.pixelScale ?? request.before.pixelScale ?? 1, 1)
    let layout = Layout(request: request, pixelScale: pixelScale)
    guard Int(layout.size.width) <= maximumPixelCount / max(Int(layout.size.height), 1) else {
      throw Failure.tooLarge
    }
    let buffer: ComparePixelBuffer
    do {
      buffer = try ComparePixelBuffer(
        width: Int(layout.size.width), height: Int(layout.size.height), colorSpace: request.after.colorSpace
      ) { context in
        context.translateBy(x: 0, y: layout.size.height)
        context.scaleBy(x: 1, y: -1)
        draw(request, layout: layout, pixelScale: pixelScale, in: context)
      }
    } catch {
      throw Failure.tooLarge
    }
    return NSImage(
      cgImage: buffer.image,
      size: CGSize(width: layout.size.width / pixelScale, height: layout.size.height / pixelScale)
    )
  }

  private struct Layout {
    let size: CGSize
    let beforeOrigin: CGPoint
    let afterOrigin: CGPoint

    init(request: Request, pixelScale: CGFloat) {
      let union = request.pair.unionSize
      guard request.difference == nil else {
        size = union
        beforeOrigin = .zero
        afterOrigin = .zero
        return
      }
      let gap = (24 * pixelScale).rounded()
      let header = (44 * pixelScale).rounded()
      // Room for the label even over a tiny capture.
      let column = max(union.width, (120 * pixelScale).rounded())
      size = CGSize(width: column * 2 + gap * 3, height: union.height + header + gap)
      beforeOrigin = CGPoint(x: gap, y: header)
      afterOrigin = CGPoint(x: gap * 2 + column, y: header)
    }
  }

  private static func draw(_ request: Request, layout: Layout, pixelScale: CGFloat, in context: CGContext) {
    let bounds = CGRect(origin: .zero, size: layout.size)
    context.setFillColor(request.style.background)
    context.fill(bounds)

    func placement(_ origin: CGPoint) -> CompareRenderer.Placement {
      .init(origin: origin, scale: 1, deviceScale: 1)
    }

    if let difference = request.difference {
      CompareRenderer.drawDifference(
        of: request.pair, difference: difference, top: request.after, threshold: request.threshold,
        at: placement(.zero), clip: bounds, style: request.style, in: context
      )
      return
    }

    CompareRenderer.draw(request.before, at: placement(layout.beforeOrigin), clip: bounds, in: context)
    CompareRenderer.draw(request.after, at: placement(layout.afterOrigin), clip: bounds, in: context)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    for (label, origin) in [(request.beforeLabel, layout.beforeOrigin), (request.afterLabel, layout.afterOrigin)] {
      let text = NSAttributedString(string: label, attributes: [
        .font: NSFont.systemFont(ofSize: 15 * pixelScale, weight: .semibold),
        .foregroundColor: NSColor(cgColor: request.style.label) ?? .labelColor,
      ])
      text.draw(at: CGPoint(x: origin.x, y: (origin.y - text.size().height) / 2))
    }
    NSGraphicsContext.restoreGraphicsState()
  }

  // MARK: - Delivery

  /// Blocking. Falls back to PNG when the preferred format cannot hold the image, for example
  /// WebP beyond 16 383 px.
  static func writeForClipboard(_ request: Request, preferredExtension: String, directory: URL) throws -> URL {
    let image = try render(request)
    for fileExtension in [preferredExtension, "png"] {
      guard let data = AnnotateExporter.imageData(from: image, for: fileExtension) else { continue }
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      // The prefix `ClipboardHelper` uses for rendered images.
      let url = directory.appendingPathComponent("Snapzy_clipboard_\(UUID().uuidString).\(fileExtension)")
      try data.write(to: url, options: .atomic)
      return url
    }
    throw Failure.encoding
  }

  static func encode(_ request: Request, fileExtension: String) throws -> Data {
    guard let data = try AnnotateExporter.imageData(from: render(request), for: fileExtension) else {
      throw Failure.encoding
    }
    return data
  }
}
