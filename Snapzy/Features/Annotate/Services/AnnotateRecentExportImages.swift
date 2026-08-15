//
//  AnnotateRecentExportImages.swift
//  Snapzy
//
//  Newest image files in the screenshot export folder for the empty Annotate canvas.
//

import Foundation

enum AnnotateRecentExportImages {
  static let limit = 5

  static let imageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "webp", "heic", "gif",
  ]

  /// Newest image files in the configured export folder. Non-recursive.
  @MainActor
  static func latestInExportFolder(
    fileAccess: SandboxFileAccessing = SandboxFileAccessManager.shared,
    fileManager: FileManager = .default,
    limit: Int = limit
  ) -> [URL] {
    let directory = fileAccess.resolvedExportDirectoryURL()
    let access = fileAccess.beginAccessingURL(directory)
    defer { access.stop() }
    return latest(in: directory, fileManager: fileManager, limit: limit)
  }

  /// Newest regular image files in `directory` by content-modification date.
  static func latest(
    in directory: URL,
    fileManager: FileManager = .default,
    limit: Int = limit
  ) -> [URL] {
    guard limit > 0 else { return [] }

    let urls: [URL]
    do {
      urls = try fileManager.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    } catch {
      return []
    }

    return urls
      .filter { url in
        guard imageExtensions.contains(url.pathExtension.lowercased()) else { return false }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
        return values?.isRegularFile == true
      }
      .sorted { lhs, rhs in
        modificationDate(of: lhs) > modificationDate(of: rhs)
      }
      .prefix(limit)
      .map { $0.standardizedFileURL }
  }

  static func caption(for url: URL) -> String {
    let date = modificationDate(of: url)
    if Calendar.current.isDateInToday(date) {
      return date.formatted(date: .omitted, time: .shortened)
    }
    return date.formatted(date: .abbreviated, time: .shortened)
  }

  private static func modificationDate(of url: URL) -> Date {
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
    return values?.contentModificationDate ?? .distantPast
  }
}
