//
//  HistoryCommand.swift
//  SnapzyCLICore
//
//  `history latest|list`: files of captures the user already took, read from
//  Snapzy's History through the running app. Reading History has its own
//  approval in Snapzy, separate from capturing.
//

import ArgumentParser
import Foundation
import SnapzyCLIClient
import SnapzyCLIProtocol

struct HistoryCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "history",
    abstract: "Find screenshots, videos and GIFs you already took.",
    discussion: """
    Reads Snapzy's History, newest first. The first time an app uses this, Snapzy \
    asks you to approve it, even if that app may already capture the screen.
    """,
    subcommands: [Latest.self, List.self]
  )

  struct Latest: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "latest",
      abstract: "Print the newest capture's file.",
      discussion: """
      With --path only the bare path is printed, for use in other commands:

        open "$(snapzy history latest --path)"

      Exits 4 when no capture matches.
      """
    )

    @OptionGroup var global: GlobalOptions
    @OptionGroup var filters: HistoryFilterOptions

    @Option(
      name: [.customShort("n"), .customLong("limit")],
      help: "How many captures to print, newest first (1-\(HistoryListParams.maxLimit))."
    )
    var limit = 1

    @Flag(help: "Print only the path, one per line, even when stdout is not a terminal.")
    var path = false

    mutating func validate() throws {
      try HistoryCommand.validateLimit(limit)
      if path, global.json {
        throw ValidationError("Use either --path or --json.")
      }
    }

    func run() async throws {
      let params = filters.params(limit: limit)
      try await CommandRunner.run(global) { client, renderer in
        let list = try HistoryCommand.fetch(client, params)
        guard !list.captures.isEmpty else { throw HistoryCommand.nothingFound(params) }
        try StandardStreams.write(path ? HistoryCommand.pathLines(list) : renderer.render(list))
      }
    }
  }

  struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "list",
      abstract: "List recent captures, newest first."
    )

    @OptionGroup var global: GlobalOptions
    @OptionGroup var filters: HistoryFilterOptions

    @Option(
      name: [.customShort("n"), .customLong("limit")],
      help: "Most captures to list (1-\(HistoryListParams.maxLimit))."
    )
    var limit = 20

    mutating func validate() throws {
      try HistoryCommand.validateLimit(limit)
    }

    func run() async throws {
      let params = filters.params(limit: limit)
      try await CommandRunner.run(global) { client, renderer in
        try StandardStreams.write(renderer.render(HistoryCommand.fetch(client, params)))
      }
    }
  }

  // MARK: - Helpers

  static func validateLimit(_ limit: Int) throws {
    guard (1 ... HistoryListParams.maxLimit).contains(limit) else {
      throw ValidationError("--limit must be between 1 and \(HistoryListParams.maxLimit).")
    }
  }

  /// An app that predates `history.*` gets an update hint instead of a bare `unknownMethod`.
  static func fetch(_ client: CLIClient, _ params: HistoryListParams) throws -> CLIHistoryList {
    guard client.hello.protocolVersion >= .history else {
      throw updateRequired(appVersion: client.hello.appVersion)
    }
    do {
      return try client.call(.historyList, params: params, as: CLIHistoryList.self)
    } catch let error as CLIError where error.code == .unknownMethod {
      throw updateRequired(appVersion: client.hello.appVersion)
    }
  }

  static func updateRequired(appVersion: String) -> CLIError {
    let running = appVersion.isEmpty ? "The running Snapzy" : "Snapzy \(appVersion)"
    return CLIError(
      .unknownMethod,
      "Update Snapzy to read its History",
      hint: "\(running) does not support `snapzy history`; use Check for Updates in Snapzy"
    )
  }

  static func nothingFound(_ params: HistoryListParams) -> CLIError {
    let isFiltered = params.type != nil || params.since != nil || params.match != nil
    let missing = "Captures whose file is gone are left out; add --all to include them"
    let hint = switch (isFiltered, params.includeMissing) {
    case (true, true): "Loosen --type, --since or --match"
    case (true, false): "Loosen --type, --since or --match. \(missing)"
    case (false, true): "Take a capture with Snapzy, then retry"
    case (false, false): missing
    }
    return CLIError(
      .targetNotFound,
      isFiltered ? "No capture in History matches" : "No capture in History",
      hint: hint
    )
  }

  static func pathLines(_ list: CLIHistoryList) -> String {
    list.captures.map { $0.path + "\n" }.joined()
  }
}

struct HistoryFilterOptions: ParsableArguments {
  @Option(help: "Only this kind: screenshot, video or gif.")
  var type: CLIHistoryType?

  @Option(help: ArgumentHelp(
    "Only captures from the last 10m, 2h or 3d, or since a date such as 2026-11-23 or 2026-11-23T09:15.",
    valueName: "when"
  ), transform: HistorySince.parse)
  var since: HistorySince?

  @Option(help: ArgumentHelp("Only captures whose file name contains this text.", valueName: "text"))
  var match: String?

  @Flag(help: "Include captures whose file no longer exists, marked as missing.")
  var all = false

  mutating func validate() throws {
    if let match, match.isEmpty {
      throw ValidationError("--match needs some text.")
    }
  }

  func params(limit: Int, now: Date = Date()) -> HistoryListParams {
    HistoryListParams(
      type: type,
      limit: limit,
      since: since?.date(now: now).timeIntervalSince1970,
      match: match,
      includeMissing: all
    )
  }
}

/// `--since`: an age (`45s`, `10m`, `2h`, `3d`, `1w`) or an ISO 8601 date, read in the
/// user's time zone unless it names one.
enum HistorySince: Equatable {
  case ago(TimeInterval)
  case at(Date)

  static func parse(_ argument: String) throws -> HistorySince {
    guard let since = HistorySince(argument: argument) else {
      throw ValidationError("Use an age such as 10m, 2h or 3d, or a date such as 2026-11-23 or 2026-11-23T09:15.")
    }
    return since
  }

  init?(argument: String, timeZone: TimeZone = .current) {
    let text = argument.trimmingCharacters(in: .whitespaces)
    if let age = Self.age(text) {
      self = .ago(age)
    } else if let date = Self.date(text, timeZone: timeZone) {
      self = .at(date)
    } else {
      return nil
    }
  }

  func date(now: Date) -> Date {
    switch self {
    case .ago(let age): now.addingTimeInterval(-age)
    case .at(let date): date
    }
  }

  private static let unitSeconds: [Character: Double] = [
    "s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604_800,
  ]

  private static func age(_ text: String) -> TimeInterval? {
    // Digits only: Double() alone would also take "1e9", "0x1p3" and "inf".
    guard
      let unit = text.last.flatMap({ unitSeconds[$0] }),
      let amount = Double(text.dropLast()), amount > 0, text.count <= 10,
      text.dropLast().allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") })
    else { return nil }
    return amount * unit
  }

  private static func date(_ text: String, timeZone: TimeZone) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.isLenient = false
    let isoText = text.replacingOccurrences(of: " ", with: "T")
    for format in [
      "yyyy-MM-dd",
      "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS",
      "yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
    ] {
      formatter.dateFormat = format
      // DateFormatter reads "26-1-2" as year 26 even when strict; the year must have four digits.
      if isoText.prefix(4).allSatisfy(\.isNumber), let date = formatter.date(from: isoText) {
        return date
      }
    }
    return nil
  }
}

extension CLIHistoryType: ExpressibleByArgument {}

extension CLIHistoryList: HumanReadable {
  public var humanDescription: String {
    humanDescription(timeZone: .current)
  }

  /// `/…/shot.png  screenshot  1512x982  1.2 MB  2026-11-23 10:15`, flagged when the file is gone.
  func humanDescription(timeZone: TimeZone) -> String {
    guard !captures.isEmpty else { return "No captures." }
    let output = DateFormatter()
    output.locale = Locale(identifier: "en_US_POSIX")
    output.timeZone = timeZone
    output.dateFormat = "yyyy-MM-dd HH:mm"
    let input = ISO8601DateFormatter()

    return captures.map { capture in
      var parts = [capture.path, capture.type]
      if let width = capture.width, let height = capture.height {
        parts.append("\(width)x\(height)")
      }
      if let duration = capture.durationSeconds {
        parts.append(RecordingDuration.text(duration))
      }
      parts.append(ByteCountFormatter.string(fromByteCount: capture.bytes, countStyle: .file))
      parts.append(input.date(from: capture.capturedAt).map(output.string(from:)) ?? capture.capturedAt)
      if capture.missing {
        parts.append("missing")
      }
      return parts.joined(separator: "  ")
    }.joined(separator: "\n")
  }
}
