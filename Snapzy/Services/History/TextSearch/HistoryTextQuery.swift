//
//  HistoryTextQuery.swift
//  Snapzy
//
//  Matching rules for History search: folding, multi-word queries and highlighted snippets.
//

import Foundation

/// A History search split into words. A capture matches when every word appears in its
/// filename or its recognized text, in any order.
nonisolated struct HistoryTextQuery: Equatable, Sendable {
  /// Folded, unique, in typed order.
  let terms: [String]

  init(_ rawValue: String) {
    var seen = Set<String>()
    terms = rawValue
      .split(whereSeparator: \.isWhitespace)
      .map { Self.fold(String($0)) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  var isEmpty: Bool { terms.isEmpty }

  static let foldingOptions: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

  /// Both sides of every comparison go through this, so "facture" finds "FACTURÉ".
  static func fold(_ text: String) -> String {
    replacingStrokeLetters(in: text).folding(options: foldingOptions, locale: nil)
  }

  /// Foundation treats a stroke as part of the letter, not as a diacritic, so "dong" would
  /// miss "đồng". Every replacement keeps the UTF-16 length: a range found in the result is
  /// valid in the original text too.
  static func replacingStrokeLetters(in text: String) -> String {
    guard text.utf16.contains(where: { strokeLetters[$0] != nil }) else { return text }
    return String(decoding: text.utf16.map { strokeLetters[$0] ?? $0 }, as: UTF16.self)
  }

  private static let strokeLetters: [UInt16: UInt16] = {
    let pairs: [(String, String)] = [("đ", "d"), ("Đ", "D"), ("ł", "l"), ("Ł", "L"), ("ø", "o"), ("Ø", "O"), ("ı", "i")]
    return Dictionary(uniqueKeysWithValues: pairs.map { ($0.utf16.first!, $1.utf16.first!) })
  }()
}

/// A single-line excerpt of recognized text around the match.
nonisolated struct HistoryTextSnippet: Equatable, Sendable {
  let text: String
  /// UTF-16 ranges in `text`.
  let highlights: [NSRange]

  /// Little context before the match, so it stays visible on a narrow card.
  private static let leadingContext = 14
  private static let maxLength = 110
  private static let maxOccurrencesPerTerm = 40

  /// `terms` must be folded (`HistoryTextQuery.terms`).
  static func make(from source: String, terms: [String]) -> HistoryTextSnippet? {
    let flattened = singleLine(source)
    let text = flattened as NSString
    guard text.length > 0 else { return nil }

    let anchor = bestAnchor(in: flattened, terms: terms) ?? 0
    let start = wordBoundary(in: text, before: anchor)
    var end = min(start + maxLength, text.length)
    if end < text.length {
      end = NSMaxRange(text.rangeOfComposedCharacterSequence(at: end - 1))
    }

    let body = text.substring(with: NSRange(location: start, length: end - start))
      .trimmingCharacters(in: .whitespaces)
    guard !body.isEmpty else { return nil }
    let excerpt = (start > 0 ? "…" : "") + body + (end < text.length ? "…" : "")
    return HistoryTextSnippet(text: excerpt, highlights: merged(occurrences(of: terms, in: excerpt).map(\.range)))
  }

  /// The match whose window shows the most different search words; the first one on a tie.
  private static func bestAnchor(in text: String, terms: [String]) -> Int? {
    let found = occurrences(of: terms, in: text).sorted { $0.range.location < $1.range.location }
    var best: (location: Int, count: Int)?
    for (index, candidate) in found.enumerated() {
      let limit = candidate.range.location + maxLength - leadingContext
      let count = Set(found[index...].prefix { NSMaxRange($0.range) <= limit }.map(\.term)).count
      if count > (best?.count ?? -1) { best = (candidate.range.location, count) }
    }
    return best?.location
  }

  private static func occurrences(of terms: [String], in text: String) -> [(term: Int, range: NSRange)] {
    let haystack = HistoryTextQuery.replacingStrokeLetters(in: text) as NSString
    var result: [(term: Int, range: NSRange)] = []
    for (index, term) in terms.enumerated() {
      var location = 0
      for _ in 0..<maxOccurrencesPerTerm where location < haystack.length {
        let range = haystack.range(
          of: term,
          options: HistoryTextQuery.foldingOptions,
          range: NSRange(location: location, length: haystack.length - location)
        )
        guard range.location != NSNotFound, range.length > 0 else { break }
        result.append((index, range))
        location = NSMaxRange(range)
      }
    }
    return result
  }

  private static func wordBoundary(in text: NSString, before anchor: Int) -> Int {
    let earliest = anchor - leadingContext
    guard earliest > 0 else { return 0 }
    let space = text.rangeOfCharacter(
      from: .whitespaces,
      range: NSRange(location: earliest, length: anchor - earliest)
    )
    guard space.location == NSNotFound else { return NSMaxRange(space) }
    return text.rangeOfComposedCharacterSequence(at: earliest).location
  }

  private static func merged(_ ranges: [NSRange]) -> [NSRange] {
    ranges.sorted { $0.location < $1.location }.reduce(into: []) { result, range in
      if let last = result.last, range.location <= NSMaxRange(last) {
        result[result.count - 1] = NSUnionRange(last, range)
      } else {
        result.append(range)
      }
    }
  }

  /// Every run of spaces and line breaks becomes one space.
  private static func singleLine(_ text: String) -> String {
    var units: [UInt16] = []
    units.reserveCapacity(text.utf16.count)
    for unit in text.utf16 {
      let isSpace = unit == 0x20 || (0x09...0x0D).contains(unit) || unit == 0x85 || unit == 0x2028 || unit == 0x2029
      if !isSpace {
        units.append(unit)
      } else if units.last != 0x20 {
        units.append(0x20)
      }
    }
    return String(decoding: units, as: UTF16.self)
  }
}

/// Runs a query against History records. Blocking (it reads the index), so never on main.
nonisolated enum HistoryTextSearch {
  struct Result {
    /// Records that match, in the order given.
    var records: [CaptureHistoryRecord] = []
    /// Only for records that needed their recognized text to match.
    var snippets: [UUID: HistoryTextSnippet] = [:]
  }

  static func run(
    _ query: HistoryTextQuery,
    in records: [CaptureHistoryRecord],
    index: HistoryTextIndexStore
  ) -> Result {
    guard !query.isEmpty else { return Result(records: records) }

    let textMatches = index.recordIDs(containing: query.terms)
    var result = Result()
    var matchedByText: [UUID] = []
    for record in records {
      let name = HistoryTextQuery.fold(record.fileName)
      var usesText = false
      let matches = query.terms.allSatisfy { term in
        if name.contains(term) { return true }
        usesText = true
        return textMatches[term]?.contains(record.id) == true
      }
      guard matches else { continue }
      result.records.append(record)
      if usesText { matchedByText.append(record.id) }
    }

    index.forEachText(of: matchedByText) { id, text in
      result.snippets[id] = HistoryTextSnippet.make(from: text, terms: query.terms)
    }
    return result
  }
}
