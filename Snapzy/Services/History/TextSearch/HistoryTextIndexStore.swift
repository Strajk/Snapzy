//
//  HistoryTextIndexStore.swift
//  Snapzy
//
//  On-disk index of the text recognized in History screenshots.
//

import Foundation
import GRDB

/// Identifies the file contents a text was read from.
nonisolated struct HistoryFileSignature: Equatable, Sendable {
  let size: Int64
  let modifiedAt: TimeInterval

  init(size: Int64, modifiedAt: TimeInterval) {
    self.size = size
    self.modifiedAt = modifiedAt
  }

  /// Nil when the file is missing or cannot be read.
  init?(fileAt path: String) {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
      let size = (attributes[.size] as? NSNumber)?.int64Value,
      let modified = attributes[.modificationDate] as? Date
    else { return nil }
    self.init(size: size, modifiedAt: modified.timeIntervalSinceReferenceDate)
  }
}

/// A separate SQLite file instead of a `snapzy.db` table: Debug builds erase `snapzy.db` when
/// its migrations change, and this data can always be rebuilt from the screenshots. So there
/// are no migrations here either: an outdated or damaged file is deleted and built again.
///
/// Recognized text is as sensitive as the screenshots. Deleted text is overwritten
/// (`secure_delete`), the folder is private to the user and left out of backups.
///
/// Every operation runs on one serial queue in call order, so a delete requested after a save
/// always wins.
nonisolated final class HistoryTextIndexStore: @unchecked Sendable {
  /// Explicit and nonisolated: see `DatabaseManager` (#668).
  nonisolated deinit {}

  struct EntryState: Equatable, Sendable {
    let signature: HistoryFileSignature
    let isComplete: Bool
    /// Recognitions started for this signature without a result, crashes included.
    let attempts: Int
  }

  static let schemaVersion = 1
  static let maxTextLength = 100_000

  private let directory: URL
  private let queue = DispatchQueue(label: "com.snapzy.history.text-index", qos: .utility)
  // Both only touched on `queue`.
  private var database: DatabaseQueue?
  private var isActive = false

  var databaseURL: URL { directory.appendingPathComponent("index.sqlite") }

  init(directory: URL) {
    self.directory = directory
  }

  // MARK: - Lifecycle

  /// Until this is called, and after `destroy()`, reads are empty and writes are dropped.
  func activate() {
    queue.async { self.isActive = true }
  }

  /// Deletes the index. A recognition still running cannot bring it back: its save is dropped.
  func destroy() {
    queue.async {
      self.isActive = false
      self.deleteFiles()
    }
  }

  /// Waits for everything requested so far.
  func flush() async {
    await withCheckedContinuation { continuation in
      queue.async { continuation.resume() }
    }
  }

  // MARK: - Writing

  /// Recorded before the image is touched, so a file that crashes the decoder is not retried
  /// on every launch.
  func beginAttempt(id: UUID, signature: HistoryFileSignature) {
    write { db in
      try db.execute(
        sql: """
          INSERT INTO entry (recordID, fileSize, modifiedAt, isComplete, attempts, folded, text)
          VALUES (:id, :size, :modified, 0, 1, '', '')
          ON CONFLICT(recordID) DO UPDATE SET
            attempts = CASE WHEN fileSize = :size AND modifiedAt = :modified THEN attempts + 1 ELSE 1 END,
            fileSize = :size, modifiedAt = :modified, isComplete = 0, folded = '', text = ''
          """,
        arguments: ["id": id.uuidString, "size": signature.size, "modified": signature.modifiedAt]
      )
    }
  }

  /// `text` may be empty: the screenshot was read and has no text.
  func save(id: UUID, signature: HistoryFileSignature, text: String) {
    // SQLite text functions stop at a NUL.
    let text = String(text.prefix(Self.maxTextLength)).replacingOccurrences(of: "\0", with: " ")
    write { db in
      try db.execute(
        sql: """
          INSERT OR REPLACE INTO entry (recordID, fileSize, modifiedAt, isComplete, attempts, folded, text)
          VALUES (?, ?, ?, 1, 0, ?, ?)
          """,
        arguments: [id.uuidString, signature.size, signature.modifiedAt, HistoryTextQuery.fold(text), text]
      )
    }
  }

  func remove(_ id: UUID) {
    write { try $0.execute(sql: "DELETE FROM entry WHERE recordID = ?", arguments: [id.uuidString]) }
  }

  func removeAll(except ids: Set<UUID>) {
    write { db in
      let stored = try String.fetchAll(db, sql: "SELECT recordID FROM entry")
      for id in stored where UUID(uuidString: id).map(ids.contains) != true {
        try db.execute(sql: "DELETE FROM entry WHERE recordID = ?", arguments: [id])
      }
    }
  }

  // MARK: - Reading

  func states() async -> [UUID: EntryState] {
    await withCheckedContinuation { continuation in
      queue.async {
        let states: [UUID: EntryState]? = self.perform { database in
          try database.read { db in
            var result: [UUID: EntryState] = [:]
            let rows = try Row.fetchCursor(
              db, sql: "SELECT recordID, fileSize, modifiedAt, isComplete, attempts FROM entry"
            )
            while let row = try rows.next() {
              guard let id = UUID(uuidString: row[0]) else { continue }
              result[id] = EntryState(
                signature: HistoryFileSignature(size: row[1], modifiedAt: row[2]),
                isComplete: row[3],
                attempts: row[4]
              )
            }
            return result
          }
        }
        continuation.resume(returning: states ?? [:])
      }
    }
  }

  /// For each folded term, the records whose text contains it. SQLite scans the file, so
  /// memory stays flat however much text is indexed. Blocking.
  func recordIDs(containing terms: [String]) -> [String: Set<UUID>] {
    guard !terms.isEmpty else { return [:] }
    return queue.sync {
      perform { database in
        try database.read { db in
          var result: [String: Set<UUID>] = [:]
          for term in terms {
            let ids = try String.fetchAll(
              db, sql: "SELECT recordID FROM entry WHERE instr(folded, ?) > 0", arguments: [term]
            )
            result[term] = Set(ids.compactMap(UUID.init(uuidString:)))
          }
          return result
        }
      } ?? [:]
    }
  }

  /// Hands over one text at a time instead of returning them all. Blocking.
  func forEachText(of ids: [UUID], _ body: (UUID, String) -> Void) {
    guard !ids.isEmpty else { return }
    queue.sync {
      _ = perform { database in
        try database.read { db in
          let statement = try db.cachedStatement(sql: "SELECT text FROM entry WHERE recordID = ?")
          for id in ids {
            if let text = try String.fetchOne(statement, arguments: [id.uuidString]) { body(id, text) }
          }
        }
      }
    }
  }

  // MARK: - Database (on `queue`)

  private func write(_ updates: @escaping @Sendable (Database) throws -> Void) {
    queue.async {
      _ = self.perform { try $0.write(updates) }
    }
  }

  private func perform<T>(_ work: (DatabaseQueue) throws -> T) -> T? {
    guard isActive else { return nil }
    do {
      return try work(openedDatabase())
    } catch {
      DiagnosticLogger.shared.logError(.history, error, "History text index operation failed")
      if Self.isDamaged(error) { deleteFiles() }
      return nil
    }
  }

  private static func isDamaged(_ error: Error) -> Bool {
    guard let code = (error as? DatabaseError)?.resultCode else { return false }
    // `SQLITE_ERROR` is a missing table or column: not a file this version wrote.
    return code == .SQLITE_CORRUPT || code == .SQLITE_NOTADB || code == .SQLITE_ERROR
  }

  private func openedDatabase() throws -> DatabaseQueue {
    if let database { return database }
    do {
      database = try open()
    } catch where Self.isDamaged(error) {
      DiagnosticLogger.shared.logError(.history, error, "History text index is damaged; rebuilding it")
      deleteFiles()
      database = try open()
    }
    return database!
  }

  private func open() throws -> DatabaseQueue {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
    )
    var folder = directory
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)

    var configuration = Configuration()
    configuration.label = "HistoryTextIndex"
    configuration.prepareDatabase { try $0.execute(sql: "PRAGMA secure_delete = ON") }
    let database = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
    try database.write { db in
      guard try Int.fetchOne(db, sql: "PRAGMA user_version") != Self.schemaVersion else { return }
      try db.execute(sql: "DROP TABLE IF EXISTS entry")
      // Text columns last: scans that skip them never load their pages.
      try db.execute(
        sql: """
          CREATE TABLE entry (
            recordID TEXT NOT NULL PRIMARY KEY,
            fileSize INTEGER NOT NULL,
            modifiedAt REAL NOT NULL,
            isComplete INTEGER NOT NULL,
            attempts INTEGER NOT NULL,
            folded TEXT NOT NULL,
            text TEXT NOT NULL
          );
          PRAGMA user_version = \(Self.schemaVersion);
          """
      )
    }
    return database
  }

  private func deleteFiles() {
    try? database?.close()
    database = nil
    guard FileManager.default.fileExists(atPath: directory.path) else { return }
    do {
      try FileManager.default.removeItem(at: directory)
    } catch {
      DiagnosticLogger.shared.logError(.history, error, "History text index could not be deleted")
    }
  }
}
