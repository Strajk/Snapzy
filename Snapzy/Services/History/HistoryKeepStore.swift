//
//  HistoryKeepStore.swift
//  Snapzy
//
//  Remembers which History captures the user chose to keep, so automatic cleanup skips them.
//

import Combine
import Foundation

/// The kept list lives in its own JSON file instead of a `snapzy.db` column: debug builds erase
/// the whole database when its schema differs, and the list has to outlive a database reset.
///
/// Every automatic cleanup must read `keptFilePathsByID()` and delete nothing when it is `nil`.
@MainActor
final class HistoryKeepStore: ObservableObject {
  static let shared = HistoryKeepStore()

  /// Explicit and nonisolated: the synthesized main-actor deinit hops through the
  /// back-deployed swift_task_deinitOnExecutor, which aborts on macOS 13-15 (#668).
  nonisolated deinit {}

  private struct KeptCapture: Codable {
    let id: UUID
    /// Repeated from the History row, so the file stays protected if the database is reset.
    let filePath: String
  }

  private struct Contents: Codable {
    static let currentVersion = 1
    var version = Contents.currentVersion
    let captures: [KeptCapture]
  }

  private enum ReadError: Error {
    case unsupportedVersion(Int)
  }

  @Published private(set) var keptIDs: Set<UUID> = []
  /// False while the file exists but cannot be read. `keptIDs` is empty then, which does not
  /// mean that nothing is kept.
  @Published private(set) var isListReadable = true

  let fileURL: URL
  private var filePathsByID: [UUID: String] = [:]

  init(fileURL: URL = HistoryKeepStore.defaultFileURL) {
    self.fileURL = fileURL
    reload()
  }

  /// Next to the database, which already uses a throwaway folder while tests run.
  nonisolated static var defaultFileURL: URL {
    DatabaseManager.defaultDatabaseURL
      .deletingLastPathComponent()
      .appendingPathComponent("KeptCaptures.json")
  }

  // MARK: - Reading

  func reload() {
    do {
      let contents = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: fileURL))
      guard contents.version == Contents.currentVersion else {
        throw ReadError.unsupportedVersion(contents.version)
      }
      apply(Dictionary(contents.captures.map { ($0.id, $0.filePath) }, uniquingKeysWith: { _, last in last }))
      isListReadable = true
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      // Only a confirmed missing file means "nothing kept yet". `fileExists` would also be false
      // for a permission error, which must stop cleanup instead.
      apply([:])
      isListReadable = true
    } catch {
      apply([:])
      isListReadable = false
      DiagnosticLogger.shared.logError(
        .history, error, "Kept captures list unreadable; automatic History cleanup is paused"
      )
    }
  }

  /// Kept record IDs with their last known file paths, or `nil` when the list cannot be read.
  /// Tries again first, because the failure may have been temporary.
  func keptFilePathsByID() -> [UUID: String]? {
    if !isListReadable { reload() }
    return isListReadable ? filePathsByID : nil
  }

  /// `nil` when the list cannot be read.
  func keepsFile(atPath path: String) -> Bool? {
    guard let keptPaths = keptFilePathsByID() else { return nil }
    let target = Self.normalizedPath(path)
    return keptPaths.values.contains { Self.normalizedPath($0) == target }
  }

  // MARK: - Changing

  /// Returns false, with nothing changed, when the list cannot be read or saved.
  func setKept(_ isKept: Bool, for records: [CaptureHistoryRecord]) -> Bool {
    guard var updated = keptFilePathsByID() else { return false }
    for record in records {
      updated[record.id] = isKept ? record.filePath : nil
    }
    guard updated != filePathsByID else { return true }
    guard save(updated) else { return false }
    apply(updated)
    DiagnosticLogger.shared.log(
      .info,
      .history,
      isKept ? "History captures kept" : "History captures no longer kept",
      context: ["recordCount": "\(records.count)", "keptTotal": "\(updated.count)"]
    )
    return true
  }

  /// Drops records the user deleted.
  func forget(_ ids: some Sequence<UUID>) {
    updateInMemoryFirst { paths in ids.forEach { paths[$0] = nil } }
  }

  /// Follows a rename, or a save from temporary storage to the export folder.
  func fileDidMove(id: UUID, to newPath: String) {
    updateInMemoryFirst { paths in
      if paths[id] != nil { paths[id] = newPath }
    }
  }

  /// Sets the unreadable file aside, so it can still be inspected, and starts an empty list.
  /// Earlier kept captures lose their protection: call only after the user agreed to that.
  func startNewList() -> Bool {
    let asideURL = fileURL.deletingLastPathComponent()
      .appendingPathComponent("KeptCaptures-unreadable-\(UUID().uuidString).json")
    do {
      try FileManager.default.moveItem(at: fileURL, to: asideURL)
    } catch {
      DiagnosticLogger.shared.logError(.history, error, "Unreadable kept captures list could not be set aside")
      return false
    }
    reload()
    return isListReadable
  }

  // MARK: - Private

  /// The database already changed when this runs, so memory follows even if saving fails.
  /// A stale entry on disk can only keep too much, never too little.
  private func updateInMemoryFirst(_ change: (inout [UUID: String]) -> Void) {
    guard var updated = keptFilePathsByID() else { return }
    change(&updated)
    guard updated != filePathsByID else { return }
    _ = save(updated)
    apply(updated)
  }

  private func apply(_ paths: [UUID: String]) {
    filePathsByID = paths
    let ids = Set(paths.keys)
    if ids != keptIDs { keptIDs = ids }
  }

  private func save(_ paths: [UUID: String]) -> Bool {
    let captures = paths
      .map { KeptCapture(id: $0.key, filePath: $0.value) }
      .sorted { $0.id.uuidString < $1.id.uuidString }
    do {
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
      )
      try JSONEncoder().encode(Contents(captures: captures)).write(to: fileURL, options: .atomic)
      return true
    } catch {
      DiagnosticLogger.shared.logError(.history, error, "Kept captures list could not be saved")
      return false
    }
  }

  nonisolated static func normalizedPath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.path
  }
}

// MARK: - Cleanup lookups

extension CaptureHistoryStore {
  /// Paths no automatic cleanup may delete: files of History records plus kept files, which
  /// stay protected even when the database lost their rows. `nil` means unknown: delete nothing.
  func protectedFilePaths() -> Set<String>? {
    guard let keptPaths = HistoryKeepStore.shared.keptFilePathsByID(),
          let referencedPaths = referencedFilePaths() else { return nil }
    return referencedPaths.union(keptPaths.values)
  }

  /// Whether History still needs a temporary file its owner is done with. With History turned
  /// off, only kept captures count. `nil` means unknown: do not delete.
  func needsFile(atPath path: String, historyEnabled: Bool = true) -> Bool? {
    guard let isKept = HistoryKeepStore.shared.keepsFile(atPath: path) else { return nil }
    if isKept { return true }
    return historyEnabled ? referencesFile(atPath: path) : false
  }
}
