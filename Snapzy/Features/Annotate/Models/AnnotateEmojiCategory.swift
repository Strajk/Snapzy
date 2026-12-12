import Foundation

nonisolated enum AnnotateEmojiCategory: String, CaseIterable, Identifiable {
  case all
  case smileys
  case people
  case nature
  case food
  case activity
  case travel
  case objects
  case symbols

  var id: String { rawValue }

  var icon: String {
    switch self {
    case .all: "square.grid.3x3"
    case .smileys: "face.smiling"
    case .people: "person"
    case .nature: "leaf"
    case .food: "fork.knife"
    case .activity: "sportscourt"
    case .travel: "airplane"
    case .objects: "lightbulb"
    case .symbols: "heart"
    }
  }

  var title: String { rawValue.capitalized }
}

extension AnnotateEmojiCatalog {
  static func category(of emoji: String) -> AnnotateEmojiCategory {
    guard let value = emoji.unicodeScalars.first?.value else { return .symbols }
    return scalarRanges.first { $0.0.contains(value) }?.1 ?? .symbols
  }

  static func matches(_ term: String, entry: Entry) -> Bool {
    entry.name.contains(term) || shortAliases[entry.emoji]?.contains(where: { $0.contains(term) }) == true
  }

  private static let scalarRanges: [(ClosedRange<UInt32>, AnnotateEmojiCategory)] = [
    (0x1F600 ... 0x1F64F, .smileys),
    (0x1F910 ... 0x1F92F, .smileys),
    (0x1F970 ... 0x1F97F, .smileys),
    (0x1F440 ... 0x1F445, .smileys),
    (0x1F446 ... 0x1F450, .people),
    (0x1F466 ... 0x1F487, .people),
    (0x1F9B0 ... 0x1F9B9, .people),
    (0x1F9D0 ... 0x1F9DF, .people),
    (0x1F330 ... 0x1F343, .nature),
    (0x1F400 ... 0x1F43F, .nature),
    (0x1F980 ... 0x1F9AE, .nature),
    (0x1F344 ... 0x1F37F, .food),
    (0x1F950 ... 0x1F96F, .food),
    (0x1F9C0 ... 0x1F9CB, .food),
    (0x1F3A0 ... 0x1F3FF, .activity),
    (0x1F93C ... 0x1F94F, .activity),
    (0x1F680 ... 0x1F6F0, .travel),
    (0x1F30D ... 0x1F32C, .travel),
    (0x1F4A0 ... 0x1F4FF, .objects),
    (0x1F5A4 ... 0x1F5FF, .objects),
    (0x1F9E0 ... 0x1F9FF, .objects),
    (0x1FA70 ... 0x1FAF8, .objects),
    (0x2600 ... 0x26FF, .symbols),
    (0x2700 ... 0x27BF, .symbols),
    (0x1F191 ... 0x1F19A, .symbols),
    (0x1F500 ... 0x1F54A, .symbols),
    (0x1F7E0 ... 0x1F7EB, .symbols),
  ]

  /// Screenshot-oriented short names. Unicode names already cover "FIRE", "BUG", etc.
  private static let shortAliases: [String: [String]] = [
    "🔥": ["fire", "hot", "lit"],
    "✅": ["check", "done", "yes", "ok"],
    "❌": ["x", "no", "wrong", "delete"],
    "👀": ["eyes", "look", "see"],
    "💡": ["idea", "tip"],
    "🎉": ["party", "tada", "celebrate"],
    "⚠️": ["warn", "warning", "caution"],
    "❤️": ["love", "heart"],
    "🐛": ["bug"],
    "🚀": ["ship", "rocket", "launch"],
    "📌": ["pin"],
    "⭐": ["star"],
    "✨": ["sparkle"],
    "💯": ["100", "perfect"],
    "👍": ["thumbsup", "like", "yes"],
    "👎": ["thumbsdown", "dislike", "no"],
    "🤔": ["hmm", "think"],
    "😂": ["lol", "laugh"],
    "😅": ["sweat", "nervous"],
    "🙌": ["hooray"],
    "👏": ["clap"],
    "💬": ["comment", "chat"],
    "🧠": ["brain"],
    "⚡": ["zap", "fast"],
    "🎯": ["target", "bullseye"],
    "📝": ["note", "memo"],
    "🔗": ["link"],
    "🔒": ["lock", "secure"],
    "🔑": ["key"],
    "🧩": ["puzzle"],
    "🧪": ["test", "lab"],
    "🧱": ["brick"],
    "🪄": ["magic"],
    "📣": ["announce"],
    "🕒": ["time"],
    "📷": ["camera", "screenshot"],
  ]
}
