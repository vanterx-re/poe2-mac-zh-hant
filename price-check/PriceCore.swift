import CoreGraphics
import Foundation

struct ItemName: Decodable, Hashable {
  let k: String
  let en: String
  let zh: String
  let ja: String
  var isUnique: Bool { k == "u" }
}

enum Rarity { case unique, rare, magic, normal, other }

struct StatLine: Hashable {
  let text: String
  let ids: [String]
  var value: Double?
  var merged = false
  /// True when the trade site stores the opposite sign, as with "減少" worded as "增加".
  var negated = false
  var implicit = false
  /// 1 is the best tier. Only known with advanced descriptions.
  var tier: Int?
  /// The part of the id that stays the same across explicit, implicit and crafted modifiers.
  var stat: String { ids.first.map(StatRules.bare) ?? "" }
}

/// Totals shown at the top of an item, with defences and physical damage raised to 20% quality
/// because that is how the trade site compares them.
struct ItemProperties {
  var physicalDPS = 0.0
  var elementalDPS = 0.0
  var defences: [String: Double] = [:]
  var raisedQuality = false
}

struct WaystoneProperties: Equatable {
  var tier: Int?
  var bonus: Int?
  var itemRarity: Int?
  var packSize: Int?
  var monsterRarity: Int?
  var effectiveness: Int?
  var revives: Int?
  var areaLevel: Int?
}

struct ParsedItem {
  var rarity: Rarity = .other
  var itemClass: String?
  var title = ""
  var unique: ItemName?
  var base: ItemName?
  var stats: [StatLine] = []
  var properties = ItemProperties()
  var waystone = WaystoneProperties()
  /// Waystone enchantments (such as Delirium), kept separate from explicit monster modifiers.
  var enchants: [StatLine] = []
  /// Only filled for identified uniques. `stats` stays empty for them.
  var uniqueStats: [StatLine] = []
  /// Modifiers from socketed runes, kept apart from `stats` so they never feed the totals.
  var runes: [StatLine] = []
  var sockets = 0
  var corrupted = false
  var unidentified = false
  var unidentifiedTier: Int?
  /// True for text copied from the game, which starts with the item class and rarity.
  var fromGame = false

  var isWaystone: Bool {
    itemClass == "Waystones" || base?.en.hasPrefix("Waystone (Tier ") == true
  }
}

private func normalizeName(_ text: String) -> String {
  text.replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
    .replacingOccurrences(of: "’", with: "'")
    .filter { !$0.isWhitespace }.lowercased()
}

private func replace(_ pattern: String, in text: String, with template: String) -> String {
  text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
}

final class ItemDictionary {
  private struct File: Decodable {
    let names: [ItemName]
    let uniqueBases: [String: [String]]
    let classes: [String: String]
    let stats: [[String]]
  }

  let names: [ItemName]
  let uniqueBases: [String: [String]]
  private let classes: [String: String]
  private var normalizedClasses: [String: String] = [:]
  private var uniques: [String: ItemName] = [:]
  private var bases: [String: ItemName] = [:]
  private var basesByLength: [(key: String, name: ItemName)] = []
  private var statIDs: [String: [String]] = [:]
  /// For each id, which numbers in the text are the rolled value. Others, like "每10點力量", are fixed.
  private var rolledSlots: [String: [Bool]] = [:]
  /// Rune modifiers whose numbers never change, such as "每1力量+1護甲值".
  private var fixedRunes: Set<String> = []

  init(url: URL) throws {
    let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    names = file.names
    uniqueBases = file.uniqueBases
    classes = file.classes
    for (key, value) in file.classes {
      let normalized = normalizeName(key)
      if normalizedClasses[normalized] == nil { normalizedClasses[normalized] = value }
    }
    for name in names {
      for text in [name.en, name.zh, name.ja] where !text.isEmpty {
        let key = normalizeName(text)
        if name.isUnique {
          if uniques[key] == nil { uniques[key] = name }
        } else if bases[key] == nil {
          bases[key] = name
        }
      }
    }
    basesByLength = bases.map { ($0.key, $0.value) }.sorted { $0.key.count > $1.key.count }
    for entry in file.stats where entry.count == 2 {
      let key = Self.statKey(entry[1]).key
      statIDs[key, default: []].append(entry[0])
      if entry[0].hasPrefix("rune."), !entry[1].contains("#") { fixedRunes.insert(entry[0]) }
      if entry[1].contains("#"), entry[1].contains(where: { $0.isASCII && $0.isNumber }) {
        let text = replace("\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]", in: entry[1], with: "$1")
        var slots: [Bool] = []
        var rest = Substring(text)
        while let range = rest.range(of: "#|\\d+(?:\\.\\d+)?", options: .regularExpression) {
          slots.append(rest[range] == "#")
          rest = rest[range.upperBound...]
        }
        rolledSlots[entry[0]] = slots
      }
    }
  }

  func chineseName(forBase english: String) -> String? {
    bases[normalizeName(english)]?.zh
  }

  func search(_ query: String, limit: Int = 8) -> [ItemName] {
    let q = normalizeName(query)
    guard !q.isEmpty else { return [] }
    var scored: [(Int, ItemName)] = []
    for name in names {
      var best: Int?
      for text in [name.zh, name.en, name.ja] where !text.isEmpty {
        let key = normalizeName(text)
        guard let range = key.range(of: q) else { continue }
        let score = (range.lowerBound == key.startIndex ? 0 : 100) + key.count + (name.isUnique ? 0 : 1)
        best = min(best ?? score, score)
      }
      if let best { scored.append((best, name)) }
    }
    return scored.sorted { $0.0 < $1.0 }.prefix(limit).map(\.1)
  }

  /// Turns "增加 25(20-30)% 移動速度" and the trade site's "增加#%移動速度" into the same key.
  static func statKey(_ line: String) -> (key: String, value: Double?) {
    let parsed = statParts(line)
    return (parsed.key, parsed.numbers.isEmpty ? nil : parsed.numbers.reduce(0, +) / Double(parsed.numbers.count))
  }

  private static func statParts(_ line: String) -> (key: String, numbers: [Double]) {
    var text = replace("\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]", in: line, with: "$1")
    text = replace("\\s*[—–-]\\s*(無法變動的值|Unscalable Value)$", in: text, with: "")
    text = replace("\\s*[(（](?:\\.{3}|…)[)）]", in: text, with: "")
    text = replace("\\(-?[\\d.]+\\s*[-–—]\\s*-?[\\d.]+\\)", in: text, with: "")
    text = replace("\\s*[(（](?:部分|implicit|rune|enchant|crafted|fractured|desecrated|augmented|固定|固性|附魔|符文|增幅|工藝|已工藝|破裂|已破裂|褻瀆)[)）]", in: text, with: "")
    var numbers: [Double] = []
    if let regex = try? NSRegularExpression(pattern: "[-+]?\\d+(?:\\.\\d+)?") {
      let whole = NSRange(text.startIndex..., in: text)
      numbers = regex.matches(in: text, range: whole).compactMap {
        Range($0.range, in: text).flatMap { Double(text[$0]) }
      }
    }
    text = replace("[-+]?\\d+(?:\\.\\d+)?", in: text, with: "#")
    text = text.replacingOccurrences(of: "+#", with: "#").filter { !$0.isWhitespace }
    return (text.lowercased(), numbers)
  }

  private func matchStat(_ line: String, implicit: Bool, itemClass: String?, only kind: String? = nil) -> StatLine? {
    var (key, numbers) = Self.statParts(line)
    // A rune worded "減少" may share its text with another group while its own entry says "增加".
    let lookup = { (key: String) -> [String]? in
      guard let found = self.statIDs[key] else { return nil }
      return kind == "rune." && !found.contains { $0.hasPrefix("rune.") } ? nil : found
    }
    var ids = lookup(key)
    var sign = 1.0
    if ids == nil {
      // The trade site stores "減少25%能力值需求" as "增加#%能力值需求" with a negative value.
      for (a, b) in [("減少", "增加"), ("增加", "減少"), ("更少", "更多"), ("更多", "更少")] where key.contains(a) {
        if let found = lookup(key.replacingOccurrences(of: a, with: b)) {
          key = key.replacingOccurrences(of: a, with: b)
          ids = found
          sign = -1
          break
        }
      }
    }
    guard let ids else { return nil }
    let only = kind
    let kind = only ?? (implicit ? "implicit." : "explicit.")
    var matching = ids.filter { $0.hasPrefix(kind) }
    if matching.isEmpty, !implicit, only == nil {
      matching = ids.filter { id in ["fractured.", "crafted.", "desecrated."].contains { id.hasPrefix($0) } }
    }
    // Rune, enchantment and pseudo entries never describe a modifier rolled on the item.
    guard !matching.isEmpty else { return nil }
    matching = StatRules.resolve(Array(Set(matching)).sorted(), itemClass: itemClass)
    if let slots = matching.lazy.compactMap({ self.rolledSlots[$0] }).first, slots.count == numbers.count {
      numbers = zip(numbers, slots).filter(\.1).map(\.0)
    }
    let value = numbers.isEmpty ? nil : sign * numbers.reduce(0, +) / Double(numbers.count)
    return StatLine(text: line, ids: matching, value: value, negated: sign < 0, implicit: implicit)
  }

  private static let rollRange = "\\((-?[\\d.]+)\\s*[-–—]\\s*(-?[\\d.]+)\\)"

  private static func varies(_ text: String) -> Bool {
    guard let regex = try? NSRegularExpression(pattern: rollRange) else { return false }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
      let ends = (1...2).compactMap { Range(match.range(at: $0), in: text).flatMap { Double(text[$0]) } }
      return ends.count == 2 && ends[0] != ends[1]
    }
  }

  private static func isRune(_ line: String) -> Bool { line.hasSuffix("(rune)") || line.hasSuffix("(added rune)") }

  /// Modifiers granted by socketed runes.
  private func runeStats(_ sections: [[String]], itemClass: String?) -> [StatLine] {
    var result: [StatLine] = []
    for section in sections where section.contains(where: Self.isRune) {
      // Runes have a section of their own, where a multi-line modifier may carry the tag on one line only.
      let whole = !section.contains { $0.hasPrefix("{") || $0.hasSuffix("(enchant)") || $0.hasSuffix("(implicit)") }
      let lines = section.filter { whole || Self.isRune($0) }.map {
        replace("\\s*[—–-]\\s*(無法變動的值|Unscalable Value)", in: replace("\\s*\\((added )?rune\\)$", in: $0, with: ""), with: "")
      }
      var index = 0
      while index < lines.count {
        var found: StatLine?
        var length = 1
        for count in stride(from: min(4, lines.count - index), through: 1, by: -1) {
          if let stat = matchStat(lines[index..<(index + count)].joined(separator: "\n"), implicit: false, itemClass: itemClass, only: "rune.") {
            found = stat; length = count
            break
          }
        }
        index += length
        guard var stat = found else { continue }
        if stat.ids.contains(where: fixedRunes.contains) { stat.value = nil }
        if let same = result.firstIndex(where: { $0.ids == stat.ids }) {
          if let old = result[same].value, let new = stat.value { result[same].value = old + new; result[same].merged = true }
        } else {
          result.append(stat)
        }
      }
    }
    return result
  }

  /// Modifiers of a unique that can differ between copies, plus its granted skills.
  private func uniqueStats(_ sections: [[String]], itemClass: String?) -> [StatLine] {
    let advanced = sections.joined().contains { $0.hasPrefix("{") }
    var result: [StatLine] = []
    let add = { (stat: StatLine) in if !result.contains(where: { $0.ids == stat.ids }) { result.append(stat) } }

    // Reads one run of lines, preferring the longest match because some modifiers span several lines.
    let read = { (lines: [String], kind: String, keepFixed: Bool) in
      var index = 0
      while index < lines.count {
        var found: StatLine?
        var length = 1
        for count in stride(from: min(6, lines.count - index), through: 1, by: -1) {
          let text = lines[index..<(index + count)].joined(separator: "\n")
          if let stat = self.matchStat(text, implicit: kind == "implicit.", itemClass: itemClass, only: kind) {
            found = stat; length = count
            break
          }
        }
        index += length
        guard var stat = found else { continue }
        let unscalable = stat.text.range(of: "無法變動的值|Unscalable Value", options: .regularExpression) != nil
        let option = stat.ids.allSatisfy { $0.contains("|") }
        if keepFixed || option {
          if unscalable || (advanced && !Self.varies(stat.text)) { stat.value = nil }
          add(stat)
        } else if stat.value != nil, !unscalable, !advanced || Self.varies(stat.text) {
          add(stat)
        }
      }
    }

    var implicitIndex: Int?
    if !advanced {
      let filled = sections.indices.filter { index in
        sections[index].contains { self.matchStat($0, implicit: false, itemClass: itemClass, only: "explicit.") != nil }
      }
      if filled.count >= 2, sections[filled[0]].allSatisfy({ self.matchStat($0, implicit: true, itemClass: itemClass) != nil }) {
        implicitIndex = filled[0]
      }
    }
    for (index, section) in sections.enumerated() {
      var rest: [String] = []
      for line in section {
        if line.hasPrefix("賦予技能") {
          if let skill = matchStat(line, implicit: false, itemClass: itemClass, only: "skill."), skill.value != nil { add(skill) }
        } else if line.hasSuffix("(enchant)") {
          read([line], "enchant.", true)
        } else if !line.hasSuffix("(rune)") && !line.hasSuffix("(added rune)") {
          rest.append(line)
        }
      }
      if !advanced {
        read(rest.filter { $0.hasSuffix("(implicit)") }, "implicit.", false)
        read(rest.filter { !$0.hasSuffix("(implicit)") }, index == implicitIndex ? "implicit." : "explicit.", false)
        continue
      }
      var header = ""
      var lines: [String] = []
      let flush = {
        guard !lines.isEmpty else { return }
        let name = header.components(separatedBy: "\"")[0].components(separatedBy: "—")[0].lowercased()
        if name.contains("附魔") || name.contains("enchant") {
          read(lines, "enchant.", true)
        } else if name.contains("固定詞綴") || name.contains("implicit") {
          read(lines, "implicit.", false)
        } else if name.contains("褻瀆") || name.contains("desecrated") {
          let before = result.count
          read(lines, "desecrated.", true)
          if result.count == before { read(lines, "explicit.", true) }
        } else {
          // Other headers, such as Vaal mutations, mark modifiers that not every copy has.
          let ordinary = name.contains("傳奇詞綴") || name.contains("unique modifier") || name.contains("ユニーク")
          read(lines, "explicit.", !ordinary)
        }
      }
      for line in rest {
        if line.hasPrefix("{") {
          flush()
          header = line
          lines = []
        } else if !header.isEmpty {
          lines.append(line)
        }
      }
      flush()
    }
    return result
  }

  private static func properties(_ lines: [String], corrupted: Bool) -> ItemProperties {
    var result = ItemProperties()
    var quality = 0.0, speed = 0.0, physical = 0.0, elemental = 0.0
    for line in lines {
      guard let colon = line.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
      let label = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      let numbers = statParts(String(line[line.index(after: colon)...])).numbers
      guard let first = numbers.first else { continue }
      let average = numbers.reduce(0, +) / Double(numbers.count)
      switch label {
      case "品質", "quality": quality = first
      case "每秒攻擊次數", "attacks per second": speed = first
      case "物理傷害", "physical damage": physical += average
      case "元素傷害", "火焰傷害", "冰冷傷害", "閃電傷害", "elemental damage", "fire damage", "cold damage", "lightning damage":
        elemental += average
      case "護甲值", "armour": result.defences["ar"] = first
      case "閃避值", "evasion rating": result.defences["ev"] = first
      case "能量護盾", "energy shield": result.defences["es"] = first
      default: break
      }
    }
    let scale = corrupted || quality >= 20 ? 1 : 1.2 / (1 + quality / 100)
    result.raisedQuality = scale > 1
    result.physicalDPS = physical * speed * scale
    result.elementalDPS = elemental * speed
    result.defences = result.defences.mapValues { $0 * scale }
    return result
  }

  private static func waystoneProperties(_ lines: [String], base: ItemName?) -> WaystoneProperties {
    var result = WaystoneProperties()
    if let en = base?.en,
       let range = en.range(of: "\\(Tier\\s*(\\d+)\\)", options: .regularExpression),
       let digits = en[range].range(of: "\\d+", options: .regularExpression) {
      result.tier = Int(en[digits])
    }
    for raw in lines {
      let line = replace("\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]", in: raw, with: "$1")
      guard let colon = line.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
      let label = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      let numbers = statParts(String(line[line.index(after: colon)...])).numbers
      guard let first = numbers.first else { continue }
      let value = Int(first.rounded())
      switch label {
      case "換界石階級", "換界石階層", "waystone tier", "ウェイストーンティア":
        if result.tier == nil { result.tier = value }
      case "換界石掉落機率", "waystone drop chance", "ウェイストーンドロップ確率":
        result.bonus = value
      case "物品稀有度", "item rarity", "アイテムレアリティ":
        result.itemRarity = value
      case "怪群大小", "怪物群大小", "pack size", "monster pack size", "モンスターパックサイズ":
        result.packSize = value
      case "怪物稀有度", "monster rarity", "モンスターレアリティ":
        result.monsterRarity = value
      case "怪物效能", "怪物效用", "monster effectiveness", "モンスター効果":
        result.effectiveness = value
      case "可用的復活數", "可用復活次數", "復活次數", "revives available", "復活可能回数":
        result.revives = value
      case "怪物等級", "monster level", "區域等級", "區域層級", "area level", "モンスターレベル", "エリアレベル":
        result.areaLevel = value
      default: break
      }
    }
    return result
  }

  private func matchWaystoneEnchant(_ line: String, itemClass: String?) -> StatLine? {
    if let stat = matchStat(line, implicit: false, itemClass: itemClass, only: "enchant.") {
      return stat
    }
    let parts = Self.statParts(line)
    if parts.key == "playersinareaare#%delirious", let value = parts.numbers.first {
      return StatLine(text: line, ids: ["enchant.stat_1715784068"], value: value)
    }
    return nil
  }

  private func waystoneEnchants(_ sections: [[String]], itemClass: String?) -> [StatLine] {
    var result: [StatLine] = []
    let add = { (stat: StatLine) in
      if let same = result.firstIndex(where: { $0.ids == stat.ids }) {
        if let old = result[same].value, let new = stat.value { result[same].value = old + new; result[same].merged = true }
      } else {
        result.append(stat)
      }
    }
    for section in sections {
      var inEnchant = false
      for line in section {
        if line.hasPrefix("{") {
          let header = line.components(separatedBy: "\"")[0].components(separatedBy: "—")[0].lowercased()
          inEnchant = header.contains("附魔") || header.contains("enchant") || header.contains("エンチャント")
          continue
        }
        guard inEnchant || line.hasSuffix("(enchant)") else { continue }
        if let stat = matchWaystoneEnchant(line, itemClass: itemClass) { add(stat) }
      }
    }
    return result
  }

  func parse(_ raw: String) -> ParsedItem? {
    let text = raw.replacingOccurrences(of: "\r", with: "")
    var sections = text.components(separatedBy: "\n").split { $0.hasPrefix("-----") }
      .map { $0.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
      .filter { !$0.isEmpty }
    // For gear the character cannot equip, the game puts a notice and a separator before the name.
    if sections.count > 1, let notice = sections[0].last,
       notice.range(of: "無法使用這|cannot use this item|使用できません|使用することができません",
                    options: [.regularExpression, .caseInsensitive]) != nil {
      sections[0] = sections[0].dropLast() + sections[1]
      sections.remove(at: 1)
    }
    guard let header = sections.first, header.count <= 8 else { return nil }

    var item = ParsedItem()
    var nameLines: [String] = []
    var sawLabel = false
    for line in header {
      if let colon = line.firstIndex(where: { $0 == ":" || $0 == "：" }) {
        let label = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if ["item class", "物品種類", "物品類別", "物品类别", "アイテムクラス"].contains(label) {
          item.itemClass = classes[value] ?? normalizedClasses[normalizeName(value)]
          sawLabel = true
          continue
        }
        if ["rarity", "稀有度", "レアリティ"].contains(label) {
          switch value.lowercased() {
          case "unique", "傳奇", "传奇", "ユニーク": item.rarity = .unique
          case "rare", "稀有", "レア": item.rarity = .rare
          case "magic", "魔法", "マジック": item.rarity = .magic
          case "normal", "普通", "ノーマル": item.rarity = .normal
          default: item.rarity = .other
          }
          sawLabel = true
          continue
        }
      }
      nameLines.append(replace("\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]|<[^>]*>|[{}]", in: line, with: "$1"))
    }
    guard let first = nameLines.first else { return nil }
    item.title = first
    item.fromGame = sawLabel

    let cleaned = nameLines.map {
      replace("^(精良的|卓越|Superior|Exceptional|上質な)\\s*", in: $0, with: "")
    }
    if item.rarity == .unique || !sawLabel {
      item.unique = cleaned.lazy.compactMap { self.uniques[normalizeName($0)] }.first
    }
    for line in cleaned.reversed() where item.base == nil {
      item.base = bases[normalizeName(line)]
    }
    if item.base == nil, let last = cleaned.last, item.rarity == .magic || item.rarity == .normal || item.rarity == .other {
      // Magic item names include affixes around the base name.
      let key = normalizeName(last)
      item.base = basesByLength.first { $0.key.count >= 2 && key.contains($0.key) }?.name
    }
    guard sawLabel || item.unique != nil || item.base != nil else { return nil }

    // "Uncut Skill Gem" is priced per level.
    if let base = item.base, base.en.hasPrefix("Uncut"), !base.en.contains("(Level") {
      for line in sections.dropFirst().joined() {
        guard line.range(of: "^(等級|Level|レベル)\\s*[:：]", options: .regularExpression) != nil,
              let digits = line.range(of: "\\d+", options: .regularExpression) else { continue }
        item.base = bases[normalizeName("\(base.en) (Level \(line[digits]))")] ?? base
        break
      }
    }

    let body = sections.dropFirst().joined()
    item.corrupted = body.contains { ["corrupted", "已汙染", "コラプト状態"].contains($0.lowercased()) }
    // The game writes "未鑑定" or "未鑑定（階級 2）".
    if let line = body.first(where: { $0.range(of: "^(未鑑定|Unidentified|未鑑定品)(\\s*[(（].*)?$", options: .regularExpression) != nil }) {
      item.unidentified = true
      item.unidentifiedTier = line.range(of: "\\d+", options: .regularExpression).flatMap { Int(line[$0]) }
    }
    if item.isWaystone {
      let levelIndex = sections.firstIndex { $0[0].range(of: "^(物品等級|Item Level|アイテムレベル)\\s*[:：]", options: .regularExpression) != nil }
      let top = Array(sections[1..<(levelIndex ?? sections.count)].joined())
      item.waystone = Self.waystoneProperties(top, base: item.base)
      if !item.unidentified {
        let modSections = Array(sections[((levelIndex ?? 0) + 1)...])
        item.enchants = waystoneEnchants(modSections, itemClass: item.itemClass)
      }
    }
    if item.unique != nil, item.rarity == .unique, !item.unidentified {
      let levelIndex = sections.firstIndex { $0[0].range(of: "^(物品等級|Item Level|アイテムレベル)\\s*[:：]", options: .regularExpression) != nil }
      let top = Array(sections[1..<(levelIndex ?? sections.count)].joined())
      item.properties = Self.properties(top, corrupted: item.corrupted)
      if let line = top.first(where: { $0.range(of: "^(插槽|Sockets)\\s*[:：]", options: .regularExpression) != nil }) {
        item.sockets = line.filter { $0 == "S" }.count
      }
      item.uniqueStats = uniqueStats(Array(sections[((levelIndex ?? 0) + 1)...]), itemClass: item.itemClass)
      item.runes = runeStats(Array(sections[((levelIndex ?? 0) + 1)...]), itemClass: item.itemClass)
    }
    if item.rarity == .rare || item.rarity == .magic {
      let levelIndex = sections.firstIndex { $0[0].range(of: "^(物品等級|Item Level|アイテムレベル)\\s*[:：]", options: .regularExpression) != nil }
      item.properties = Self.properties(Array(sections[1..<(levelIndex ?? sections.count)].joined()), corrupted: item.corrupted)
      let modSections = Array(sections[((levelIndex ?? 0) + 1)...])
      let advanced = modSections.joined().contains { $0.hasPrefix("{") }
      item.runes = runeStats(modSections, itemClass: item.itemClass)
      // Runes and enchantments can be replaced, so they do not describe the item itself.
      let replaceable = { (line: String) in line.hasSuffix("(rune)") || line.hasSuffix("(enchant)") || line.hasSuffix("(added rune)") }
      // Without advanced descriptions, implicits sit in their own section before the other modifiers.
      var implicitSection: Int?
      if !advanced, levelIndex != nil {
        let filled = modSections.indices.filter { index in
          modSections[index].contains { !replaceable($0) && !$0.contains(":") && matchStat($0, implicit: false, itemClass: item.itemClass) != nil }
            || modSections[index].contains { !replaceable($0) && matchStat($0, implicit: true, itemClass: item.itemClass) != nil }
        }
        if filled.count >= 2, modSections[filled[0]].allSatisfy({ $0.hasSuffix("(implicit)") || matchStat($0, implicit: true, itemClass: item.itemClass) != nil }) {
          implicitSection = filled[0]
        }
      }
      for (index, section) in modSections.enumerated() {
        var implicit = index == implicitSection
        var skip = false
        var inModifier = !advanced
        var tier: Int?
        for line in section {
          if line.hasPrefix("{") {
            let header = line.components(separatedBy: "\"")[0].components(separatedBy: "—")[0].lowercased()
            implicit = header.contains("固定詞綴") || header.contains("implicit") || header.contains("暗黙")
            skip = header.contains("附魔") || header.contains("enchant") || header.contains("エンチャント")
            inModifier = true
            tier = line.range(of: "(階層|階級|Tier)\\s*[:：]\\s*\\d+", options: .regularExpression)
              .flatMap { Int(line[$0].filter { $0.isASCII && $0.isNumber }) }
            continue
          }
          guard inModifier, !skip, !replaceable(line) else { continue }
          guard var stat = matchStat(line, implicit: implicit || line.hasSuffix("(implicit)"), itemClass: item.itemClass) else { continue }
          stat.tier = tier
          if let same = item.stats.firstIndex(where: { $0.ids == stat.ids }) {
            // Two modifiers with the same stat are added together on the trade site.
            if let old = item.stats[same].value, let new = stat.value { item.stats[same].value = old + new; item.stats[same].merged = true }
            if let tier { item.stats[same].tier = min(tier, item.stats[same].tier ?? tier) }
          } else {
            item.stats.append(stat)
          }
        }
      }
    }
    return item
  }
}

struct Listing: Identifiable {
  let id: String
  let amount: Double
  let currency: String
  let indexed: Date?
}

struct Quote {
  var divine: Double?
  var change: Double?
  var count: Int?
  var variant: String?
  /// The currency this is traded in most on the currency exchange.
  var market: String?
}

struct TradeResult {
  var listings: [Listing]
  var total: Int
  var page: URL
}

enum PriceError: LocalizedError {
  case limited(Int)
  case refused(Int)
  case server(String)

  var errorDescription: String? {
    switch self {
    case .limited(let seconds): return "官方市集限制查詢次數，請 \(seconds) 秒後再試。"
    case .refused(let code): return "官方市集拒絕查詢（HTTP \(code)）。請改用瀏覽器開啟市集。"
    case .server(let message): return message
    }
  }
}

actor PriceClient {
  static let userAgent = "PoE2-Mac-ZhHant-PriceCheck/0.1 (+https://github.com/vanterx-re/poe2-mac-zh-hant)"
  static let currencyTypes = [
    "Currency", "Fragments", "Runes", "Essences", "SoulCores", "Idols", "Ritual", "Breach",
    "Delirium", "Expedition", "Abyss", "UncutGems", "LineageSupportGems", "Verisium",
  ]
  static let uniqueTypes = [
    "UniqueWeapons", "UniqueArmours", "UniqueAccessories", "UniqueFlasks", "UniqueJewels",
    "UniqueCharms", "UniqueTablets", "UniqueSanctumRelics",
  ]

  private struct Unique {
    let name: String, base: String, corrupted: Bool
    let quote: Quote
  }

  private(set) var league = ""
  private(set) var rates = Rates()
  private var currency: [String: Quote] = [:]
  private var uniques: [Unique] = []
  private var loadedAt: Date?
  private var loading: Task<Void, Error>?
  private var tradeCache: [String: (Date, TradeResult)] = [:]
  private var blockedUntil = Date.distantPast
  private let session: URLSession

  init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
    session = URLSession(configuration: configuration)
  }

  func setLeague(_ value: String) {
    guard league != value else { return }
    league = value
    loading?.cancel()
    loading = nil
    loadedAt = nil
    currency = [:]
    uniques = []
    tradeCache = [:]
    rates = Rates()
  }

  func leagues() async throws -> [String] {
    let url = URL(string: "https://www.pathofexile.com/api/trade2/data/leagues")!
    let json = try await object(URLRequest(url: url))
    return (json["result"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
  }

  /// Loads poe.ninja prices, at most once an hour. Older prices stay in use while new ones load.
  func loadPrices() async throws {
    if let loadedAt {
      if Date().timeIntervalSince(loadedAt) >= 3600, loading == nil { Task { try? await refreshPrices() } }
      return
    }
    try await refreshPrices()
  }

  private func refreshPrices() async throws {
    if let loading { return try await loading.value }
    let current = league
    let task = Task { try await self.fetchPrices(league: current) }
    loading = task
    defer { if league == current { loading = nil } }
    try await task.value
  }

  private func fetchPrices(league current: String) async throws {
    var newCurrency: [String: Quote] = [:]
    var newUniques: [Unique] = []
    var rates: [String: Double] = [:]
    var values: [String: Double] = [:]
    var succeeded = 0
    var lastError: Error?
    for (path, types) in [("exchange/current/overview", Self.currencyTypes),
                          ("stash/current/item/overview", Self.uniqueTypes)] {
      for type in types {
        try Task.checkCancellation()
        var parts = URLComponents(string: "https://poe.ninja/poe2/api/economy/\(path)")!
        parts.queryItems = [URLQueryItem(name: "league", value: current), URLQueryItem(name: "type", value: type)]
        do {
          let json = try await object(URLRequest(url: parts.url!))
          succeeded += 1
          if type == "Currency", let core = json["core"] as? [String: Any] {
            rates = core["rates"] as? [String: Double] ?? [:]
          }
          var idNames: [String: String] = [:]
          for entry in json["items"] as? [[String: Any]] ?? [] {
            if let id = entry["id"] as? String, let name = entry["name"] as? String { idNames[id] = name }
          }
          for line in json["lines"] as? [[String: Any]] ?? [] {
            let spark = (line["sparkline"] ?? line["sparkLine"]) as? [String: Any]
            var quote = Quote(divine: line["primaryValue"] as? Double, change: spark?["totalChange"] as? Double,
                              count: line["listingCount"] as? Int, variant: line["variant"] as? String)
            if let id = line["id"] as? String, let name = idNames[id] {
              quote.market = line["maxVolumeCurrency"] as? String
              if type == "Currency", let value = quote.divine, value > 0 { values[id] = value }
              newCurrency[name.lowercased()] = quote
            } else if let name = line["name"] as? String {
              quote.variant = quote.variant ?? line["baseType"] as? String
              newUniques.append(Unique(name: name, base: line["baseType"] as? String ?? "",
                                       corrupted: line["corrupted"] as? Bool ?? false, quote: quote))
            }
          }
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          lastError = error
        }
      }
    }
    guard league == current else { throw CancellationError() }
    if succeeded == 0 { throw lastError ?? PriceError.server("無法取得參考價。") }
    currency = newCurrency
    uniques = newUniques
    for (id, perDivine) in rates where perDivine > 0 { values[id] = 1 / perDivine }
    if !values.isEmpty { self.rates = Rates(divine: values) }
    // Retry sooner when some categories failed.
    loadedAt = lastError == nil ? Date() : Date().addingTimeInterval(-3300)
  }

  func quote(currency name: String) -> Quote? { currency[name.lowercased()] }

  func quote(unique name: String, base: String?, corrupted: Bool) -> Quote? {
    let matches = uniques.filter { $0.name == name }
    let sameBase = matches.filter { $0.base == base }
    let pool = sameBase.isEmpty ? matches : sameBase
    return (pool.first { $0.corrupted == corrupted } ?? pool.first)?.quote
  }

  func uniqueQuotes(base: String) -> [(name: String, quote: Quote)] {
    uniques.filter { $0.base == base && !$0.corrupted }
      .map { ($0.name, $0.quote) }
      .sorted { ($0.1.divine ?? 0) > ($1.1.divine ?? 0) }
  }

  func trade(_ query: [String: Any]) async throws -> TradeResult {
    let body = try JSONSerialization.data(
      withJSONObject: ["query": query, "sort": ["price": "asc"]], options: [.sortedKeys])
    let key = String(decoding: body, as: UTF8.self)
    if let (date, result) = tradeCache[key], Date().timeIntervalSince(date) < 300 { return result }

    let escaped = league.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? league
    var request = URLRequest(url: URL(string: "https://www.pathofexile.com/api/trade2/search/poe2/\(escaped)")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    let found = try await object(request, limited: true)
    guard let id = found["id"] as? String else { throw PriceError.server("市集沒有回傳搜尋結果。") }
    let page = URL(string: "https://www.pathofexile.com/trade2/search/poe2/\(escaped)/\(id)")!
    let hashes = Array((found["result"] as? [String] ?? []).prefix(10))
    var result = TradeResult(listings: [], total: found["total"] as? Int ?? hashes.count, page: page)
    if !hashes.isEmpty {
      let url = URL(string: "https://www.pathofexile.com/api/trade2/fetch/\(hashes.joined(separator: ","))?query=\(id)&realm=poe2")!
      let fetched = try await object(URLRequest(url: url), limited: true)
      let dates = ISO8601DateFormatter()
      for entry in fetched["result"] as? [Any] ?? [] {
        guard let entry = entry as? [String: Any], let hash = entry["id"] as? String,
              let listing = entry["listing"] as? [String: Any],
              let price = listing["price"] as? [String: Any],
              let amount = (price["amount"] as? NSNumber)?.doubleValue,
              let unit = price["currency"] as? String else { continue }
        result.listings.append(Listing(id: hash, amount: amount, currency: unit,
                                       indexed: (listing["indexed"] as? String).flatMap(dates.date)))
      }
    }
    tradeCache[key] = (Date(), result)
    return result
  }

  private func object(_ request: URLRequest, limited: Bool = false) async throws -> [String: Any] {
    let pause = blockedUntil.timeIntervalSinceNow
    if limited, pause > 0, pause <= 10 {
      try await Task.sleep(nanoseconds: UInt64((pause + 0.1) * 1_000_000_000))
    }
    if limited, blockedUntil > Date() {
      throw PriceError.limited(Int(blockedUntil.timeIntervalSinceNow.rounded(.up)))
    }
    let (data, response) = try await session.data(for: request)
    let http = response as? HTTPURLResponse
    let code = http?.statusCode ?? 0
    if limited, let http { updateLimit(http) }
    if code == 429 {
      let wait = Int(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
      if limited { blockedUntil = max(blockedUntil, Date().addingTimeInterval(Double(wait))) }
      throw PriceError.limited(wait)
    }
    if code == 401 || code == 403 { throw PriceError.refused(code) }
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard code == 200, let json else {
      let message = (json?["error"] as? [String: Any])?["message"] as? String
      throw PriceError.server("查詢失敗（HTTP \(code)）\(message.map { "：\($0)" } ?? "")")
    }
    return json
  }

  /// Pauses before the server's own limit is reached, so the user's IP is not locked out.
  private func updateLimit(_ response: HTTPURLResponse) {
    guard let limits = response.value(forHTTPHeaderField: "X-Rate-Limit-Ip"),
          let states = response.value(forHTTPHeaderField: "X-Rate-Limit-Ip-State") else { return }
    for (limit, state) in zip(limits.split(separator: ","), states.split(separator: ",")) {
      let l = limit.split(separator: ":").compactMap { Double($0) }
      let s = state.split(separator: ":").compactMap { Double($0) }
      guard l.count == 3, s.count == 3 else { continue }
      let wait = s[2] > 0 ? s[2] : (s[0] >= l[0] ? l[1] : 0)
      if wait > 0 { blockedUntil = max(blockedUntil, Date().addingTimeInterval(wait)) }
    }
  }
}

enum TradeQuery {
  static let categories = [
    "Claws": "weapon.claw", "Daggers": "weapon.dagger", "Wands": "weapon.wand",
    "One Hand Swords": "weapon.onesword", "One Hand Axes": "weapon.oneaxe", "One Hand Maces": "weapon.onemace",
    "Bows": "weapon.bow", "Staves": "weapon.staff", "Two Hand Swords": "weapon.twosword",
    "Two Hand Axes": "weapon.twoaxe", "Two Hand Maces": "weapon.twomace", "Quarterstaves": "weapon.warstaff",
    "Sceptres": "weapon.sceptre", "Spears": "weapon.spear", "Crossbows": "weapon.crossbow",
    "Flails": "weapon.flail", "Talismans": "weapon.talisman", "Traps": "weapon.trap",
    "Fishing Rods": "weapon.rod",
    "Quivers": "armour.quiver", "Gloves": "armour.gloves", "Boots": "armour.boots",
    "Body Armours": "armour.chest", "Helmets": "armour.helmet", "Shields": "armour.shield",
    "Tower Shields": "armour.towershield", "Bucklers": "armour.buckler", "Targes": "armour.targe",
    "Crest Shields": "armour.crestshield", "Foci": "armour.focus",
    "Amulets": "accessory.amulet", "Rings": "accessory.ring", "Belts": "accessory.belt",
    "Jewels": "jewel", "Abyss Jewels": "jewel",
    "Life Flasks": "flask.life", "Mana Flasks": "flask.mana", "Charms": "flask.charm",
    "Waystones": "map.waystone", "Tablet": "map.tablet", "Tablets": "map.tablet",
    "Expedition Logbook": "map.logbook", "Expedition Logbooks": "map.logbook",
    "Relics": "sanctum.relic", "Small Relics": "sanctum.relic", "Medium Relics": "sanctum.relic",
    "Large Relics": "sanctum.relic", "Sanctified Relics": "sanctum.relic",
  ]

  static func category(for item: ParsedItem) -> String? {
    if let itemClass = item.itemClass, let category = categories[itemClass] { return category }
    if item.isWaystone { return "map.waystone" }
    return nil
  }

  // "securable" lists instant-buyout items only, so the prices are ones that can really be paid.
  private static let status = ["option": "securable"]

  static func named(_ name: String?, base: String?) -> [String: Any] {
    var query: [String: Any] = ["status": status, "stats": [["type": "and", "filters": [Any]()] as [String: Any]]]
    if let name { query["name"] = name }
    if let base { query["type"] = base }
    return query
  }

  static func unidentified(_ item: ParsedItem) -> [String: Any]? {
    guard var query = kind(item), var filters = query["filters"] as? [String: Any] else { return nil }
    query["stats"] = [["type": "and", "filters": [Any]()] as [String: Any]]
    var misc: [String: Any] = ["identified": ["option": "false"]]
    if let tier = item.unidentifiedTier { misc["unidentified_tier"] = ["min": tier] }
    filters["misc_filters"] = ["filters": misc]
    if item.isWaystone, let tier = item.waystone.tier {
      filters["map_filters"] = ["filters": ["map_tier": ["min": Double(tier), "max": Double(tier)]]]
    }
    query["filters"] = filters
    return query
  }

  static func byCategory(_ item: ParsedItem) -> [String: Any]? {
    guard item.rarity != .unique, category(for: item) != nil, var query = kind(item) else { return nil }
    query["stats"] = [["type": "and", "filters": [Any]()] as [String: Any]]
    return query
  }

  enum Plan {
    case unique(name: String, base: String?)
    case unidentifiedUnique(base: String)
    case unidentified(query: [String: Any], title: String)
    case similar(Similar, title: String)
    case category(query: [String: Any], title: String)
    case currencyOrNamed(base: String, gem: Bool)
    case unreadableRare
    case unknown
  }

  static func plan(_ item: ParsedItem, uniqueBases: [String: [String]], allowSlack: Bool) -> Plan {
    if let unique = item.unique {
      let known = uniqueBases[unique.en] ?? []
      let base = item.base?.en ?? (known.count == 1 ? known[0] : nil)
      return .unique(name: unique.en, base: base)
    }
    if item.rarity == .unique, let base = item.base {
      return .unidentifiedUnique(base: base.en)
    }
    if item.unidentified, item.rarity == .rare || item.rarity == .magic, let search = unidentified(item) {
      let kindLabel = category(for: item) != nil ? "未鑑定同部位最低價" : "未鑑定同款最低價"
      return .unidentified(query: search, title: kindLabel + (item.unidentifiedTier.map { "（階級 \($0) 以上）" } ?? ""))
    }
    if item.rarity == .rare || (item.rarity == .magic && (!item.stats.isEmpty || item.isWaystone)) || (item.isWaystone && item.fromGame) {
      if let similar = similar(item, allowSlack: allowSlack) {
        return .similar(similar, title: item.isWaystone ? "類似換界石最低價" : "類似裝備最低價")
      }
      if item.isWaystone, let search = byCategory(item) {
        return .category(query: search, title: "類似換界石最低價")
      }
      return .unreadableRare
    }
    if item.fromGame, item.rarity == .normal || item.rarity == .magic, let search = byCategory(item) {
      return .category(query: search, title: item.rarity == .magic ? "同部位魔法裝備最低價" : "同部位普通裝備最低價")
    }
    if let base = item.base {
      let gem = item.itemClass == "Skill Gems" || item.itemClass == "Support Gems"
      return .currencyOrNamed(base: base.en, gem: gem)
    }
    return .unknown
  }

  struct Similar {
    let query: [String: Any]
    let summary: String
    var conditions: [Condition] = []
    /// How many of the selected modifiers may be missing.
    var slack = 0
    var looseness = 0
  }

  /// One search condition the player can turn on or off.
  struct Condition: Identifiable {
    let id: String
    let label: String
    var selected: Bool
    /// True when the automatic search insisted on this condition.
    var pinned = false
    /// Either an equipment total such as "dps" or a modifier.
    var property: String?
    /// A numeric filter from the trade site's map_filters group (e.g. "map_tier", "map_bonus").
    var mapFilter: String?
    /// A numeric filter from the trade site's misc_filters group (e.g. "area_level").
    var miscNumber: String?
    /// When true, numeric filter uses both min and max equal to `bound` (e.g. exact Waystone tier).
    var exact = false
    var stat: StatLine?
    var bound: Double?
    var lowerIsBetter: Bool?
    /// An on/off filter from the trade site's misc group.
    var misc: (key: String, value: Bool)?
    /// What the player typed. Nil while the suggested limit is untouched.
    var input: String?
    var isMaximum: Bool { lowerIsBetter ?? ((stat?.value ?? 0) < 0) }

    var isEditable: Bool { property != nil || mapFilter != nil || miscNumber != nil || stat?.value != nil }
    /// Limits are shown with the same sign as the modifier's text.
    private var flipped: Bool { stat?.negated == true }
    var shownAsMaximum: Bool { isMaximum != flipped }
    var shownBound: String {
      if let input { return input }
      guard let bound else { return "" }
      let value = flipped ? -bound : bound
      return value == value.rounded() ? String(Int(value)) : String(value)
    }
    var isInvalid: Bool {
      guard let input, !input.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
      return Self.parse(input) == nil
    }

    private static func parse(_ text: String) -> Double? {
      let plain = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text)
        .trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
      guard plain.range(of: "^[-+]?(\\d+(\\.\\d*)?|\\.\\d+)$", options: .regularExpression) != nil,
            let value = Double(plain), abs(value) < 1e9 else { return nil }
      return value
    }

    /// Applies typed input and turns the condition on. Empty input means no limit.
    mutating func edit(_ text: String) {
      guard text != shownBound else { return }
      input = text
      selected = true
      if text.trimmingCharacters(in: .whitespaces).isEmpty {
        bound = nil
      } else if let value = Self.parse(text) {
        bound = flipped ? -value : value
      }
    }
  }

  private static func statFilters(_ condition: Condition) -> [[String: Any]] {
    (condition.stat?.ids ?? []).map { id in
      guard let bound = condition.bound else { return ["id": id] }
      return ["id": id, "value": [condition.isMaximum ? "max" : "min": bound]]
    }
  }

  private static func requireAll(_ conditions: [Condition]) -> [[String: Any]] {
    var groups: [[String: Any]] = []
    var all: [[String: Any]] = []
    for condition in conditions where condition.stat != nil {
      let options = statFilters(condition)
      if options.count == 1 { all += options } else { groups.append(["type": "count", "value": ["min": 1], "filters": options]) }
    }
    if !all.isEmpty { groups.insert(["type": "and", "filters": all], at: 0) }
    return groups
  }

  /// Optional conditions for an identified unique, all off at first. The item's own rolls are the limits.
  static func uniqueConditions(_ item: ParsedItem) -> [Condition] {
    guard item.unique != nil, item.rarity == .unique else { return [] }
    var conditions: [Condition] = []
    let category = item.itemClass.flatMap { categories[$0] } ?? ""
    let has = { (group: Set<String>) in item.uniqueStats.contains { group.contains($0.stat) } }
    let props = item.properties
    let limit = { (key: String, value: Double, label: String) in
      let bound = value.rounded(.down)
      let note = props.raisedQuality && props.physicalDPS + props.defences.values.reduce(0, +) > 0 ? "（以 20% 品質計）" : ""
      conditions.append(Condition(id: key, label: "\(label) \(Int(bound))\(note)", selected: false, property: key, bound: bound))
    }
    let dps = props.physicalDPS + props.elementalDPS
    if category.hasPrefix("weapon."), dps > 0, has(StatRules.weaponDamage) {
      limit(props.elementalDPS == 0 ? "pdps" : "dps", dps, props.elementalDPS == 0 ? "物理 DPS" : "DPS")
    }
    if category.hasPrefix("armour."), has(StatRules.armourDefence) {
      for (key, label) in [("ar", "護甲"), ("ev", "閃避"), ("es", "能量護盾")] {
        if let value = props.defences[key] { limit(key, value, label) }
      }
    }
    for stat in item.uniqueStats {
      let text = label(stat, sources: []).replacingOccurrences(of: "\n", with: " ")
      let enchant = stat.ids[0].hasPrefix("enchant.")
      let shown = enchant ? replace("\\s*\\(enchant\\)$", in: text, with: "") + "（附魔）" : text
      conditions.append(Condition(id: stat.ids[0], label: shown, selected: false, stat: stat, bound: stat.value.map { ($0 * 100).rounded() / 100 },
                                  lowerIsBetter: StatRules.lowerIsBetter.contains(stat.stat)))
    }
    conditions += item.runes.map { runeCondition($0, selected: false) }
    if item.sockets > 0 {
      conditions.append(Condition(id: "sockets", label: "插槽 \(item.sockets)", selected: false, property: "rune_sockets", bound: Double(item.sockets)))
    }
    conditions.append(Condition(id: "corrupted", label: item.corrupted ? "已汙染" : "未汙染", selected: false, misc: ("corrupted", item.corrupted)))
    return conditions
  }

  /// Runes have fixed values, so the limit is exact. A chosen rune is always required.
  private static func runeCondition(_ stat: StatLine, selected: Bool) -> Condition {
    Condition(id: stat.ids[0], label: label(stat, sources: []).replacingOccurrences(of: "\n", with: " ") + "（符文）",
              selected: selected, pinned: true, stat: stat, bound: stat.value.map { ($0 * 100).rounded() / 100 })
  }

  private static func customUnique(_ item: ParsedItem, name: String, chosen: [Condition], conditions: [Condition]) -> Similar {
    var query = named(name, base: item.base?.en)
    var groups = requireAll(chosen)
    var equipment: [String: Any] = [:]
    var misc: [String: Any] = [:]
    for condition in chosen {
      if let key = condition.property, let bound = condition.bound { equipment[key] = ["min": bound] }
      if let option = condition.misc { misc[option.key] = ["option": option.value ? "true" : "false"] }
    }
    if groups.isEmpty { groups = [["type": "and", "filters": [Any]()]] }
    query["stats"] = groups
    var filters: [String: Any] = [:]
    if !equipment.isEmpty { filters["equipment_filters"] = ["filters": equipment] }
    if !misc.isEmpty { filters["misc_filters"] = ["filters": misc] }
    if !filters.isEmpty { query["filters"] = filters }
    return Similar(query: query, summary: "自選 \(chosen.count) 項條件全部符合", conditions: conditions)
  }

  private static let ratios = [0.9, 0.85, 0.8]

  private static func bound(_ stat: StatLine, looseness: Int) -> Double? {
    guard let value = stat.value else { return nil }
    // One skill level less is a different item.
    if StatRules.skillLevels.contains(stat.stat) { return looseness == 0 ? value : max(1, value - 1) }
    return (value * ratios[looseness] * 10).rounded() / 10
  }

  private static func filter(_ stat: StatLine, _ id: String, looseness: Int) -> [String: Any] {
    guard let value = stat.value, let bound = bound(stat, looseness: looseness) else { return ["id": id] }
    return ["id": id, "value": value < 0 ? ["max": bound] : ["min": bound]]
  }

  private static func requireAll(_ stats: [StatLine], looseness: Int) -> [[String: Any]] {
    var groups: [[String: Any]] = []
    var all: [[String: Any]] = []
    for stat in stats {
      let options = stat.ids.map { filter(stat, $0, looseness: looseness) }
      if options.count == 1 { all += options } else { groups.append(["type": "count", "value": ["min": 1], "filters": options]) }
    }
    if !all.isEmpty { groups.insert(["type": "and", "filters": all], at: 0) }
    return groups
  }

  /// The item's kind and rarity, without any conditions.
  private static func kind(_ item: ParsedItem) -> [String: Any]? {
    var typeFilters: [String: Any] = [:]
    switch item.rarity {
    case .normal: typeFilters["rarity"] = ["option": "normal"]
    case .magic: typeFilters["rarity"] = ["option": "magic"]
    case .rare: typeFilters["rarity"] = ["option": "rare"]
    case .other where item.isWaystone && item.fromGame: typeFilters["rarity"] = ["option": "normal"]
    default: typeFilters["rarity"] = ["option": "rare"]
    }
    var query: [String: Any] = ["status": status]
    if let category = category(for: item) {
      typeFilters["category"] = ["option": category]
    } else if let base = item.base {
      query["type"] = base.en
    } else {
      return nil
    }
    query["filters"] = ["type_filters": ["filters": typeFilters]] as [String: Any]
    return query
  }

  /// A search with the selected conditions. Up to `slack` of the unpinned modifiers may be missing.
  static func custom(_ item: ParsedItem, conditions: [Condition], looseness: Int, slack: Int = 0) -> Similar? {
    let chosen = conditions.filter(\.selected)
    guard !chosen.contains(where: \.isInvalid) else { return nil }
    if let unique = item.unique {
      return chosen.isEmpty ? nil : customUnique(item, name: unique.en, chosen: chosen, conditions: conditions)
    }
    guard !chosen.isEmpty, var query = kind(item), var filters = query["filters"] as? [String: Any] else { return nil }
    let loose = chosen.filter { !$0.pinned && $0.stat != nil }
    let missing = min(slack, max(0, loose.count - 1))
    var groups = requireAll(chosen.filter { missing == 0 || $0.pinned })
    if missing > 0 {
      groups.append(["type": "count", "value": ["min": loose.count - missing], "filters": loose.flatMap(statFilters)])
    }
    if groups.isEmpty { groups = [["type": "and", "filters": [Any]()]] }
    query["stats"] = groups
    var equipment: [String: Any] = [:]
    var mapFilters: [String: Any] = [:]
    var misc: [String: Any] = [:]
    for condition in chosen {
      if let key = condition.property, let bound = condition.bound {
        equipment[key] = condition.exact ? ["min": bound, "max": bound] : ["min": bound]
      }
      if let key = condition.mapFilter, let bound = condition.bound {
        mapFilters[key] = condition.exact ? ["min": bound, "max": bound] : ["min": bound]
      }
      if let key = condition.miscNumber, let bound = condition.bound {
        misc[key] = condition.exact ? ["min": bound, "max": bound] : ["min": bound]
      }
      if let option = condition.misc {
        misc[option.key] = ["option": option.value ? "true" : "false"]
      }
    }
    if !equipment.isEmpty { filters["equipment_filters"] = ["filters": equipment] }
    if !mapFilters.isEmpty { filters["map_filters"] = ["filters": mapFilters] }
    if !misc.isEmpty { filters["misc_filters"] = ["filters": misc] }
    query["filters"] = filters
    let hasScaled = chosen.contains { !$0.exact && $0.misc == nil && $0.bound != nil }
    let ratioNote = !hasScaled || chosen.contains { $0.input != nil } ? "" : "，數值達 \(Int(ratios[looseness] * 100))%"
    return Similar(query: query, summary: "自選 \(chosen.count) 項條件" + (missing > 0 ? "中至少 \(chosen.count - missing) 項" : "全部符合") + ratioNote,
                   conditions: conditions, slack: missing, looseness: looseness)
  }

  /// The single modifier behind a total, when the total adds nothing to it.
  /// Combined resistance is kept apart because it matches any element.
  private static func sameAsTotal(_ stat: StatLine, _ sources: [StatLine]) -> StatLine? {
    guard sources.count == 1, sources[0].value == stat.value, stat.stat != "pseudo_total_elemental_resistance" else { return nil }
    return sources[0]
  }

  /// The modifier as the player reads it, without roll ranges.
  private static func label(_ stat: StatLine, sources: [StatLine]) -> String {
    if let same = sameAsTotal(stat, sources) { return label(same, sources: []) }
    if let name = StatRules.totalNames[stat.stat], let value = stat.value {
      return "\(name) \(value.formatted(.number.precision(.fractionLength(0...1))))"
    }
    var text = replace("\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]", in: stat.text, with: "$1")
    text = replace("\\s*[(（](?:\\.{3}|…)[)）]", in: text, with: "")
    text = replace("\\(-?[\\d.]+\\s*[-–—]\\s*-?[\\d.]+\\)", in: text, with: "")
    text = replace("\\s*\\((implicit|crafted|fractured|desecrated)\\)$|\\s*[—–-]\\s*(無法變動的值|Unscalable Value)$", in: text, with: "")
    if stat.merged, let value = stat.value { text += "（合計 \(abs(value).formatted(.number.precision(.fractionLength(0...1))))）" }
    return stat.implicit ? "\(text)（固定）" : text
  }

  static let loosest = 2

  private static func similarWaystone(_ item: ParsedItem, looseness: Int) -> Similar? {
    guard var query = kind(item), var filters = query["filters"] as? [String: Any] else { return nil }
    let ws = item.waystone
    let ratio = ratios[looseness]
    var mapFilters: [String: Any] = [:]
    var conditions: [Condition] = []

    if let tier = ws.tier {
      let bound = Double(tier)
      mapFilters["map_tier"] = ["min": bound, "max": bound]
      conditions.append(Condition(id: "map_tier", label: "換界石階級 \(tier)", selected: true, pinned: true,
                                  mapFilter: "map_tier", exact: true, bound: bound))
    }

    let coreEntries: [(key: String, label: String, value: Int?, primary: Bool)] = [
      ("map_bonus", "換界石掉落機率", ws.bonus, true),
      ("map_iir", "物品稀有度", ws.itemRarity, true),
      ("map_packsize", "怪群大小", ws.packSize, false),
      ("map_rare_monsters", "怪物稀有度", ws.monsterRarity, false),
      ("map_magic_monsters", "怪物效能", ws.effectiveness, false),
    ]
    let hasPrimary = (ws.bonus ?? 0) > 0 || (ws.itemRarity ?? 0) > 0
    var selectedCore = 0
    for entry in coreEntries {
      guard let value = entry.value, value > 0 else { continue }
      let bound = max(1, (Double(value) * ratio).rounded(.down))
      let on = looseness < Self.loosest || !hasPrimary || entry.primary
      conditions.append(Condition(id: entry.key, label: "\(entry.label) +\(value)%", selected: on,
                                  mapFilter: entry.key, bound: bound))
      if on {
        mapFilters[entry.key] = ["min": bound]
        selectedCore += 1
      }
    }

    guard !mapFilters.isEmpty else { return nil }

    if let revives = ws.revives, revives > 0 {
      conditions.append(Condition(id: "map_revives", label: "可用的復活數 \(revives)", selected: false,
                                  mapFilter: "map_revives", bound: Double(revives)))
    }
    if let areaLevel = ws.areaLevel {
      conditions.append(Condition(id: "area_level", label: "怪物等級 \(areaLevel)", selected: false,
                                  miscNumber: "area_level", bound: Double(areaLevel)))
    }
    conditions.append(Condition(id: "corrupted", label: item.corrupted ? "已汙染" : "未汙染", selected: false,
                                misc: ("corrupted", item.corrupted)))

    for enchant in item.enchants {
      let text = label(enchant, sources: []).replacingOccurrences(of: "\n", with: " ")
      let shown = replace("\\s*\\(enchant\\)$", in: text, with: "") + "（附魔）"
      conditions.append(Condition(id: enchant.ids[0], label: shown, selected: false,
                                  stat: enchant, bound: bound(enchant, looseness: looseness)))
    }
    for stat in item.stats {
      conditions.append(Condition(id: stat.ids[0], label: label(stat, sources: []), selected: false,
                                  stat: stat, bound: bound(stat, looseness: looseness)))
    }

    query["stats"] = [["type": "and", "filters": [Any]()]]
    filters["map_filters"] = ["filters": mapFilters]
    query["filters"] = filters

    var notes: [String] = []
    if let tier = ws.tier { notes.append("階級 \(tier)") }
    if selectedCore > 0 { notes.append("\(selectedCore) 項換界石屬性，數值達 \(Int(ratio * 100))%") }
    let summary = (looseness > 0 && selectedCore > 0 ? "已放寬：" : "") + notes.joined(separator: "，")
    return Similar(query: query, summary: summary, conditions: conditions, slack: 0, looseness: looseness)
  }

  /// Finds items of the same kind. `looseness` 0 is the closest match; higher levels widen the search.
  /// With `allowSlack` off, every selected condition must match; `slack` still says what could be allowed.
  static func similar(_ item: ParsedItem, looseness: Int = 0, allowSlack: Bool = true) -> Similar? {
    if item.isWaystone { return similarWaystone(item, looseness: looseness) }
    guard !item.stats.isEmpty else { return nil }
    let category = Self.category(for: item)
    let gear = category.map { $0.hasPrefix("weapon.") || $0.hasPrefix("armour.") || $0.hasPrefix("accessory.") } ?? false
    let ratio = ratios[looseness]
    guard var query = kind(item), var filters = query["filters"] as? [String: Any] else { return nil }

    var required: [StatLine] = []
    var optional: [StatLine] = []
    var equipment: [String: Any] = [:]
    var notes: [String] = []
    var totals: [Condition] = []
    var sources: [String: [StatLine]] = [:]

    if gear {
      let explicit = item.stats.filter { !$0.implicit }
      let has = { (group: Set<String>) in explicit.contains { group.contains($0.stat) } }
      let total = { (group: [String: Double]) in item.stats.reduce(0.0) { $0 + ($1.value ?? 0) * (group[$1.stat] ?? 0) } }
      let used = { (group: [String: Double]) in has(Set(group.keys)) }
      var covered = Set<String>()
      let pseudo = { (id: String, value: Double, from: Set<String>) -> StatLine in
        sources["pseudo_\(id)"] = item.stats.filter { from.contains($0.stat) }
        return StatLine(text: id, ids: ["pseudo.pseudo_\(id)"], value: value,
                 tier: explicit.filter { from.contains($0.stat) }.compactMap(\.tier).min())
      }
      let limit = { (key: String, value: Double, label: String, on: Bool, room: Double) in
        let bound = (value * room * ratio).rounded(.down)
        totals.append(Condition(id: key, label: "\(label) \(Int(value.rounded()))", selected: on, property: key, bound: bound))
        guard on else { return }
        equipment[key] = ["min": bound]
        notes.append("\(label) ≥ \(Int(bound))")
      }

      // Weapons and armour are priced by their totals, so the modifiers behind those totals are folded in.
      let props = item.properties
      let dps = props.physicalDPS + props.elementalDPS
      if category!.hasPrefix("weapon."), dps > 0 {
        let on = has(StatRules.weaponDamage)
        if on { covered.formUnion(StatRules.weaponDamage) }
        if props.elementalDPS == 0 {
          limit("pdps", dps, "物理 DPS", on, 1)
        } else {
          limit("dps", dps, "DPS", on, 1)
          limit("edps", props.elementalDPS, "元素 DPS", on && props.elementalDPS / dps >= 0.4, 1)
        }
      }
      if category!.hasPrefix("armour."), !props.defences.isEmpty {
        let on = has(StatRules.armourDefence)
        if on { covered.formUnion(StatRules.armourDefence) }
        // Runes add to the shown defence, so allow a little more room.
        for (key, label) in [("ar", "護甲"), ("ev", "閃避"), ("es", "能量護盾")] {
          if let value = props.defences[key] { limit(key, value, label, on, 0.95) }
        }
      }

      if used(StatRules.elementalResistance) {
        let value = total(StatRules.elementalResistance)
        if value > 0 {
          optional.append(pseudo("total_elemental_resistance", value, Set(StatRules.elementalResistance.keys)))
          covered.formUnion(StatRules.elementalResistance.keys)
        }
      }
      for (id, own, attribute) in [("total_life", "3299347043", StatRules.strength),
                                   ("total_mana", "1050105434", StatRules.intelligence)] where has([own]) {
        var group = Dictionary(uniqueKeysWithValues: attribute.map { ($0, 2.0) })
        group[own] = 1
        optional.append(pseudo(id, total(group), [own]))
        covered.insert(own)
      }
      for (id, own) in [("total_chaos_resistance", "2923486259"), ("increased_movement_speed", StatRules.movement)] where has([own]) {
        let stat = pseudo(id, total([own: 1]), [own])
        if own == StatRules.movement, item.itemClass == "Boots" { required.append(stat) } else { optional.append(stat) }
        covered.insert(own)
      }
      for stat in explicit where !covered.contains(stat.stat) {
        if StatRules.skillLevels.contains(stat.stat) || StatRules.spirit.contains(stat.stat) {
          required.append(stat)
        } else {
          optional.append(stat)
        }
      }
      let useful = optional.filter { !StatRules.filler.contains($0.stat) }
      if useful.count + required.count + (equipment.isEmpty ? 0 : 1) >= 2 { optional = useful }
      // Without this, the one condition allowed to be missing is usually the item's best modifier.
      if looseness == 0, optional.count >= 2 {
        let best = optional.filter { ($0.tier ?? 9) <= 2 && !StatRules.attributes.contains($0.stat) }
          .sorted { ($0.tier!, $0.ids[0].hasPrefix("pseudo.") ? 0 : 1) < ($1.tier!, $1.ids[0].hasPrefix("pseudo.") ? 0 : 1) }
          .prefix(2)
        required += best
        optional.removeAll { best.contains($0) }
      }
      if looseness == Self.loosest && allowSlack {
        optional = required + optional
        required = []
      }
    } else {
      let explicit = item.stats.filter { !$0.implicit }
      optional = explicit.isEmpty ? item.stats : explicit
    }
    guard !required.isEmpty || !optional.isEmpty || !equipment.isEmpty else { return nil }

    // Only permanent, valuable rune effects narrow the automatic search. Effects already in DPS or defence never do.
    let runes = item.runes.map { stat in
      let covered = StatRules.weaponDamage.contains(stat.stat) || StatRules.armourDefence.contains(stat.stat)
      return runeCondition(stat, selected: gear && !covered && StatRules.boundRunes.contains(stat.stat))
    }
    let keptRunes = runes.filter(\.selected)
    var groups = requireAll(allowSlack ? required : required + optional, looseness: looseness) + requireAll(keptRunes)

    let count = optional.count
    let anchored = !required.isEmpty || !equipment.isEmpty
    let strict = count >= 3 || (anchored && count == 2) ? count - 1 : count
    let wider = min(strict, max(anchored ? 1 : 2, Int((Double(count) * 0.5).rounded(.up))))
    let widest = min(count, max(1, Int((Double(count) * 0.4).rounded(.up))))
    let needed = [strict, wider, widest][looseness]
    if allowSlack, count > 0 {
      groups.append(["type": "count", "value": ["min": needed], "filters": optional.flatMap { stat in stat.ids.map { filter(stat, $0, looseness: looseness) } }])
    }
    if groups.isEmpty { groups = [["type": "and", "filters": [Any]()]] }
    query["stats"] = groups
    if !equipment.isEmpty { filters["equipment_filters"] = ["filters": equipment] }
    query["filters"] = filters

    let total = required.count + keptRunes.count + count
    if total > 0 {
      notes.append(allowSlack ? "\(total) 項條件中至少 \(total - count + needed) 項" : "\(total) 項條件全部符合")
    }
    notes.append("數值達 \(Int(ratio * 100))%")
    let used = required + optional
    let condition = { (stat: StatLine, on: Bool) in
      Condition(id: stat.ids[0], label: label(stat, sources: sources[stat.stat] ?? []), selected: on,
                stat: stat, bound: bound(stat, looseness: looseness))
    }
    // Modifiers shown through a one-to-one total are not listed twice.
    let shown = used.flatMap { stat -> [StatLine] in
      guard let from = sources[stat.stat] else { return [stat] }
      return sameAsTotal(stat, from).map { [$0] } ?? []
    }
    let skipped = item.stats.filter { stat in !shown.contains { $0.ids == stat.ids } }
    let pinned = required.map { stat -> Condition in
      var entry = condition(stat, true)
      entry.pinned = true
      return entry
    }
    let conditions = totals + keptRunes + pinned + optional.map { condition($0, true) } + skipped.map { condition($0, false) }
      + runes.filter { !$0.selected }
    return Similar(query: query, summary: (looseness > 0 ? "已放寬：" : "") + notes.joined(separator: "，"),
                   conditions: conditions, slack: count - needed, looseness: looseness)
  }
}

/// The player's choice for allowing missing modifiers, kept across lookups and restarts.
struct SlackPreference {
  var defaults = UserDefaults.standard
  var allowed: Bool {
    get { defaults.object(forKey: "allowSlack") as? Bool ?? true }
    nonmutating set { defaults.set(newValue, forKey: "allowSlack") }
  }
}

enum StatRules {
  static func bare(_ id: String) -> String {
    let tail = id.split(separator: ".", maxSplits: 1).last.map(String.init) ?? id
    return tail.hasPrefix("stat_") ? String(tail.dropFirst(5)) : tail
  }

  private static func set(_ list: String) -> Set<String> { Set(list.split(separator: ",").map(String.init)) }

  static let totalNames = [
    "pseudo_total_elemental_resistance": "元素抗性總和", "pseudo_total_life": "最大生命總和",
    "pseudo_total_mana": "最大魔力總和", "pseudo_total_chaos_resistance": "混沌抗性總和",
    "pseudo_increased_movement_speed": "移動速度總和",
  ]
  /// Costs, penalties and drawbacks, where a smaller trade value is the better roll.
  static let lowerIsBetter = set("3423694372,3639275092,752930724,388617051,3691641145,1692879867,2920970371,2590797182,227374493,1345835998,2267564181,2282052746,396200591,2905515354,3694078435,924253255")
  /// Raven-Touched, a socket-bound effect that alone puts a high floor under a helmet's price.
  /// Other bound effects turned up on listings worth only a few chaos.
  static let boundRunes = set("3198163869")
  static let movement = "2250533757"
  static let weaponDamage = set("1509134228,1940865751,709508406,1037193709,3336890334,210067635")
  static let armourDefence = set("3484657501,53045048,4052037485,763210054,1062208444,124859000,4015621042,2451402625,3321629045,1999113824,3523867985")
  static let skillLevels = set("9187492,1202301673,2162097452,124131830,1545858329,591105508,2254480358,4226189338,1600707273,239953100,3035140377,599749213,1147690586,2901213448,1078455967,2061237517,2148999925,653358410,805298720,1992191903,67169579,4283407333,493812998,146924886,2339012908")
  static let spirit = set("3981240776,2704225257,3984865854,1416406066")
  static let attributes = set("4080418644,3261801346,328541901")
  static let strength = ["4080418644", "1379411836", "2897413282", "538848803", "1535626285"]
  static let intelligence = ["328541901", "1379411836", "2897413282", "1535626285", "2300185227"]
  static let elementalResistance: [String: Double] = [
    "3372524247": 1, "4220027924": 1, "1671376347": 1, "2901986750": 3,
    "2915988346": 2, "4277795662": 2, "3441501978": 2, "378817135": 1, "3393628375": 1,
  ]
  /// Light radius, attribute requirements, thorns, stun threshold, life and mana on kill or hit, leech, life regeneration.
  static let filler = set("1263695895,3639275092,2881298780,1993950627,1515531208,915769802,680068163,1368271171,3695891184,821021828,2797971005,55876295,669069897,3325883026")

  private enum Scope { case armour, weapon, only(String) }
  /// Stats that read the same in Chinese: the first id applies inside the scope, the second elsewhere.
  private static let pairs: [(Scope, String, String)] = [
    (.armour, "124859000", "2106365538"), (.armour, "1062208444", "2866361420"),
    (.armour, "3484657501", "809229260"), (.armour, "53045048", "2144192055"),
    (.armour, "4052037485", "3489782002"), (.armour, "2481353198", "4147897060"),
    (.weapon, "691932474", "803737631"), (.weapon, "2897413282", "1379411836"),
    (.weapon, "210067635", "681332047"), (.weapon, "2375316951", "587431675"),
    (.weapon, "2933846633", "3146310524"), (.weapon, "791928121", "239367161"),
    (.weapon, "1519615863", "2174054121"),
    (.only("Sceptres"), "3984865854", "1416406066"),
  ]
  private static let byClass: [String: String] = [
    "3217704906": "Foci", "2886964002": "Staves", "586295982": "Wands",
    "2819922232": "Staves", "1727490735": "Wands",
  ]

  static func resolve(_ ids: [String], itemClass: String?) -> [String] {
    guard ids.count > 1 else { return ids }
    // Explicit spirit on equipment always uses this id.
    if let spirit = ids.first(where: { bare($0) == "3981240776" }) { return [spirit] }
    guard let itemClass, let category = TradeQuery.categories[itemClass] else { return ids }
    if let own = ids.first(where: { byClass[bare($0)] == itemClass }) { return [own] }
    if let jewelKeystone = ids.first(where: { bare($0).hasPrefix("3831171903|") }) {
      let plain = ids.filter { !$0.contains("|") }
      if itemClass == "Jewels" { return [jewelKeystone] }
      if !plain.isEmpty { return plain }
    }
    for (scope, inside, outside) in pairs {
      guard let a = ids.first(where: { bare($0) == inside }), let b = ids.first(where: { bare($0) == outside }) else { continue }
      switch scope {
      case .armour: return [category.hasPrefix("armour.") && itemClass != "Quivers" ? a : b]
      case .weapon: return [category.hasPrefix("weapon.") ? a : b]
      case .only(let name): return [itemClass == name ? a : b]
      }
    }
    return ids
  }
}

/// Exchange rates from poe.ninja, as the value of one unit in divine orbs.
struct Rates {
  var divine: [String: Double]

  init(divine: [String: Double] = [:]) {
    self.divine = divine
    self.divine["divine"] = 1
  }

  func value(_ listing: Listing) -> Double? { divine[listing.currency].map { $0 * listing.amount } }

  /// The trade site sorts with its own rates, which can lag behind. Listings in unknown currencies go last.
  func sorted(_ listings: [Listing]) -> [Listing] {
    listings.enumerated().sorted { a, b in
      let x = value(a.element) ?? .infinity, y = value(b.element) ?? .infinity
      return x == y ? a.offset < b.offset : x < y
    }.map(\.element)
  }

  /// Median of the five cheapest listings, so one underpriced listing does not decide the estimate.
  func estimate(_ listings: [Listing]) -> Double? {
    let values = listings.compactMap(value).sorted().prefix(5)
    guard !values.isEmpty else { return nil }
    return values[values.startIndex + values.count / 2]
  }

  /// The currency most of the cheapest listings use.
  func market(_ listings: [Listing]) -> String? {
    var counts: [String: Int] = [:]
    let known = listings.prefix(6).map(\.currency).filter { ["exalted", "chaos", "divine"].contains($0) && divine[$0] != nil }
    for id in known { counts[id, default: 0] += 1 }
    guard let top = counts.values.max() else { return nil }
    return known.first { counts[$0] == top }
  }

  /// Picks the unit to show a price in. The market's own currency wins when the amount reads well in it.
  func unit(for value: Double, market: String? = nil) -> String {
    if let market, ["exalted", "chaos", "divine"].contains(market), let rate = divine[market] {
      let amount = value / rate
      if amount >= 0.8, market == "divine" || value < 1.5 { return market }
    }
    if value >= 1 { return "divine" }
    // Chaos is only worth using as a middle unit when it is clearly worth more than an exalted orb.
    if let chaos = divine["chaos"], let exalted = divine["exalted"], chaos >= exalted * 4, value >= chaos * 2 { return "chaos" }
    return divine["exalted"] != nil ? "exalted" : "divine"
  }

  func amount(_ value: Double, in unit: String) -> Double { value / (divine[unit] ?? 1) }
}

/// What can be read about the keyboard without any permission.
struct KeySample {
  var control: Bool
  /// macOS hides the state of letter keys unless Input Monitoring is allowed, so this is often false.
  var c: Bool
  /// Counts of all key presses and releases, without saying which key.
  var presses: UInt32 = 0
  var releases: UInt32 = 0
}

/// Tracks one hold of ⌃C, starting when the game copies an item.
/// When C cannot be seen, it counts as held while Control stays down and no key has been released.
struct CopyHold {
  static let duration: TimeInterval = 1
  private var start: (at: Date, keys: KeySample)?
  private var copied = ""
  private var sawC = false
  private var fired = false
  private var repeats = 0
  private(set) var report: String?

  var isActive: Bool { start != nil }

  private func ended(_ keys: KeySample) -> String? {
    guard let start else { return nil }
    if !keys.control { return "Control released" }
    if sawC { return keys.c ? nil : "C released" }
    return keys.releases != start.keys.releases ? "key released" : nil
  }

  private mutating func finish(_ keys: KeySample, now: Date, reason: String) {
    guard let start else { return }
    report = "hold \(Int(now.timeIntervalSince(start.at) * 1000)) ms, ended: \(reason), Control seen, C \(sawC ? "seen" : "not seen"), "
      + "repeats \(repeats), key events +\(keys.presses &- start.keys.presses)/-\(keys.releases &- start.keys.releases), long press \(fired ? "yes" : "no")"
    self.start = nil
  }

  /// Returns true once per hold. `report` is set when a hold ends.
  mutating func update(_ keys: KeySample, now: Date) -> Bool {
    report = nil
    guard let start else { return false }
    if keys.c, keys.control { sawC = true }
    if let reason = ended(keys) {
      finish(keys, now: now, reason: reason)
      return false
    }
    guard !fired, now.timeIntervalSince(start.at) >= Self.duration else { return false }
    fired = true
    return true
  }

  /// Records a copied item. Returns true when it only repeats the item copied during this same hold.
  mutating func isRepeat(_ text: String, keys: KeySample, now: Date) -> Bool {
    report = nil
    if start != nil {
      if copied == text { repeats += 1; return true }
      finish(keys, now: now, reason: "other item")
    }
    guard keys.control else { report = "hold not started: Control not seen, C \(keys.c ? "seen" : "not seen")"; return false }
    start = (now, keys)
    copied = text
    sawC = keys.c
    fired = false
    repeats = 0
    return false
  }
}

/// CLI options controlling runtime features of PoE2 查價.app.
/// When launched from the launcher, `--gamepad-mode` or `--no-gamepad` is passed explicitly.
/// When launched directly without either flag, gamepad mode defaults to enabled.
struct PriceCheckLaunchOptions: Equatable {
  let fromLauncher: Bool
  let gamepadModeEnabled: Bool

  static func parse(arguments: [String]) -> PriceCheckLaunchOptions {
    let fromLauncher = arguments.contains("--from-launcher")
    var gamepadMode = true
    for arg in arguments {
      if arg == "--gamepad-mode" {
        gamepadMode = true
      } else if arg == "--no-gamepad" {
        gamepadMode = false
      }
    }
    return PriceCheckLaunchOptions(fromLauncher: fromLauncher, gamepadModeEnabled: gamepadMode)
  }
}

/// Pure focus policy for deciding whether presenting the popup should immediately grab focus.
enum GamepadPanelFocusPolicy {
  static func shouldGrabFocusOnPresent(fromGamepad: Bool, gamepadModeEnabled: Bool) -> Bool {
    fromGamepad && gamepadModeEnabled
  }
}

/// Pure policy deciding whether returning/hiding the panel needs to actively hand focus back to PoE 2.
/// Avoids redundant cooperative activation calls when PoE 2 is already the active frontmost app.
enum GamepadFocusReturnPolicy {
  static func shouldActivateGame(
    appIsActive: Bool,
    panelIsKey: Bool,
    gameIsFrontmost: Bool
  ) -> Bool {
    appIsActive || panelIsKey || !gameIsFrontmost
  }
}

/// Pure policy deciding whether the dedicated L3 hold timer must run to poll stage 1 / stage 2.
enum GamepadHoldTimerPolicy {
  static func needsHoldTimer(
    gamepadModeEnabled: Bool,
    inGame: Bool,
    hasGamepadPanelFocus: Bool,
    clipboardTimerActive: Bool,
    isHolding: Bool,
    hasFiredAdvanced: Bool
  ) -> Bool {
    guard gamepadModeEnabled, isHolding, !hasFiredAdvanced else { return false }
    if hasGamepadPanelFocus { return true }
    return inGame && !clipboardTimerActive
  }
}

/// Stage transitions emitted by `GamepadHold`.
enum GamepadHoldEvent: Equatable {
  case none
  case triggerPriceCheck
  case openAdvanced
}

/// Tracks a two-stage long press of gamepad L3:
/// - Stage 1 (`duration`, default 0.35s): triggers price check once.
/// - Stage 2 (`advancedDuration`, default 0.95s): if still held continuously, opens advanced mode once.
/// Requires a full release before either stage can re-arm.
struct GamepadHold {
  static let defaultDuration: TimeInterval = 0.35
  static let defaultAdvancedDuration: TimeInterval = 0.95

  let duration: TimeInterval
  let advancedDuration: TimeInterval
  private var pressedAt: Date?
  private var fired = false
  private var advancedFired = false
  private var waitingForRelease = false

  init(duration: TimeInterval = Self.defaultDuration,
       advancedDuration: TimeInterval = Self.defaultAdvancedDuration) {
    self.duration = duration
    self.advancedDuration = max(duration, advancedDuration)
  }

  var isHolding: Bool { pressedAt != nil }
  var hasFired: Bool { fired }
  var hasFiredAdvanced: Bool { advancedFired }

  /// Resets hold tracking when entering or leaving the game.
  /// If L3 is already held, requires releasing it first before a new hold can start.
  mutating func reset(currentlyPressed: Bool = false) {
    pressedAt = nil
    fired = false
    advancedFired = false
    waitingForRelease = currentlyPressed
  }

  /// Updates the hold state with current L3 button state and whether PoE 2 is frontmost.
  /// Returns `.triggerPriceCheck` once at `duration`, then `.openAdvanced` once at `advancedDuration`.
  /// Once stage 1 has fired, `canCompleteStage2` allows stage 2 to complete even if the
  /// gamepad-opened price panel immediately took focus from PoE 2, while stage 1 itself
  /// only arms and fires when `active` (PoE 2 frontmost) is true.
  mutating func updateEvent(
    pressed: Bool,
    active: Bool = true,
    canCompleteStage2: Bool? = nil,
    now: Date
  ) -> GamepadHoldEvent {
    guard pressed else {
      pressedAt = nil
      fired = false
      advancedFired = false
      waitingForRelease = false
      return .none
    }
    let stageAllowed = fired ? (canCompleteStage2 ?? active) : active
    guard stageAllowed else {
      pressedAt = nil
      fired = false
      advancedFired = false
      waitingForRelease = true
      return .none
    }
    if waitingForRelease || advancedFired { return .none }
    guard let start = pressedAt else {
      pressedAt = now
      return .none
    }
    if now < start {
      pressedAt = now
      return .none
    }
    let elapsed = now.timeIntervalSince(start) + 1e-6
    if !fired {
      guard elapsed >= duration else { return .none }
      fired = true
      return .triggerPriceCheck
    }
    guard elapsed >= advancedDuration else { return .none }
    advancedFired = true
    return .openAdvanced
  }

  /// Updates the hold state and returns true only on the stage-1 trigger transition.
  mutating func update(pressed: Bool, active: Bool = true, now: Date) -> Bool {
    updateEvent(pressed: pressed, active: active, now: now) == .triggerPriceCheck
  }
}

/// Computes a fixed upper-right / right-of-center frame for gamepad-triggered popups
/// so the panel does not follow an idle mouse cursor sitting in a screen corner.
enum GamepadPanelLayout {
  static func frame(for size: CGSize, in visibleFrame: CGRect) -> CGRect {
    let inset: CGFloat = 8
    let rightMargin = max(28, min(96, visibleFrame.width * 0.05))
    let topMargin = max(48, min(140, visibleFrame.height * 0.12))
    let rawX = visibleFrame.maxX - size.width - rightMargin
    let rawY = visibleFrame.maxY - topMargin - size.height
    let maxX = max(visibleFrame.minX + inset, visibleFrame.maxX - size.width - inset)
    let maxY = max(visibleFrame.minY + inset, visibleFrame.maxY - size.height - inset)
    let x = min(max(rawX, visibleFrame.minX + inset), maxX)
    let y = min(max(rawY, visibleFrame.minY + inset), maxY)
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }
}

/// Evaluates whether the process can synthesize Control+C for PoE 2 via CGEvent.
/// On macOS 27.3+, per-target Accessibility (`kAXTrustedCheckOptionTargetBundleIdentifier`)
/// authorizes `com.GGG.PathOfExile2` even when global `CGPreflightPostEventAccess()` is false.
/// On older macOS, both `AXIsProcessTrusted()` and `CGPreflightPostEventAccess()` must be true.
struct GamepadEventPermission: Equatable {
  let axTrusted: Bool
  let postEventAllowed: Bool
  let targetTrusted: Bool?

  init(axTrusted: Bool, postEventAllowed: Bool, targetTrusted: Bool? = nil) {
    self.axTrusted = axTrusted
    self.postEventAllowed = postEventAllowed
    self.targetTrusted = targetTrusted
  }

  var canPostEvents: Bool {
    if let targetTrusted {
      return targetTrusted || postEventAllowed
    }
    return axTrusted && postEventAllowed
  }

  var likelyStaleEntry: Bool {
    axTrusted && !canPostEvents
  }
}

/// Delivery methods for synthetic Control+C events.
/// Under macOS 27.3 per-target Accessibility (`postEventAllowed == false`), WindowServer's
/// EventQuarantine rejects posts at `.cghidEventTap`, so `.sessionTap` and `.processPid`
/// are attempted instead.
enum GamepadEventDelivery: String, Equatable {
  case sessionTap
  case processPid
  case hidTap

  static func plan(for permission: GamepadEventPermission) -> [GamepadEventDelivery] {
    if permission.postEventAllowed {
      return [.sessionTap, .processPid, .hidTap]
    }
    return [.sessionTap, .processPid]
  }
}

/// Vertical direction classified from the right thumbstick Y axis (+1 up, -1 down).
enum GamepadStickDirection: Equatable {
  case neutral
  case up
  case down
}

/// Actions emitted by `GamepadAdvancedEditor` for the controller layer to execute.
enum GamepadAdvancedAction: Equatable {
  case none
  case queueEnterOnLoad
  case entered(index: Int)
  case moved(index: Int)
  case toggleSelected(index: Int)
  case adjustSlack(Int)
  case cycleSlack
  case search
  case returnToGame
  case closePanel
}

/// Pure state machine for Option 1 gamepad Advanced editing:
/// - R-side (Right Thumbstick Up/Down or R3) enters edit mode on demand, even from the
///   compact non-advanced panel (automatically opening Advanced when conditions exist).
/// - While editing: Right Stick navigates rows `0..<conditionCount` plus the bottom search
///   button at index `conditionCount`, A toggles a condition or triggers search on the bottom
///   button, RB/X run custom search immediately, RT cycles allowed missing modifiers
///   (`0...maxSlack`), Y tightens allowed missing modifiers (`-1`), B closes panel.
/// - L-side (Left Thumbstick or D-Pad) exits edit mode immediately to return focus to PoE 2.
struct GamepadAdvancedEditor: Equatable {
  static let stickDeadzone: Double = 0.45
  static let repeatInterval: TimeInterval = 0.18
  static let triggerPressThreshold: Double = 0.5
  static let triggerReleaseThreshold: Double = 0.35

  let deadzone: Double
  let repeatInterval: TimeInterval

  private(set) var isEditing = false
  private(set) var wantsEditAfterLoad = false
  private(set) var focusedIndex = 0
  private(set) var heldDirection: GamepadStickDirection = .neutral
  private var lastStepAt: Date?
  private var rightTriggerPressed = false

  init(deadzone: Double = Self.stickDeadzone, repeatInterval: TimeInterval = Self.repeatInterval) {
    self.deadzone = deadzone
    self.repeatInterval = repeatInterval
  }

  /// Returns true when R-side input may grab focus and enter gamepad edit mode
  /// (regardless of whether Advanced is already open or still collapsed).
  static func canActivate(
    panelVisible: Bool,
    needsAccessibility: Bool,
    conditionCount: Int,
    appOrGameFocused: Bool
  ) -> Bool {
    panelVisible && !needsAccessibility && conditionCount > 0 && appOrGameFocused
  }

  /// Maximum allowed missing modifiers matching `TradeQuery.custom`'s non-pinned stat conditions.
  static func maxSlack(for conditions: [TradeQuery.Condition], isUnique: Bool = false) -> Int {
    guard !isUnique else { return 0 }
    let looseCount = conditions.filter { $0.selected && !$0.pinned && $0.stat != nil }.count
    return max(0, looseCount - 1)
  }

  /// Clamps a slack count into `0...maxSlack`.
  static func clampSlack(_ slack: Int, for conditions: [TradeQuery.Condition], isUnique: Bool = false) -> Int {
    let upper = maxSlack(for: conditions, isUnique: isUnique)
    return min(max(0, slack), upper)
  }

  /// Cycles slack cleanly across `0 -> 1 -> ... -> maxSlack -> 0`.
  static func nextCycledSlack(_ current: Int, maxSlack: Int) -> Int {
    guard maxSlack > 0 else { return 0 }
    return current >= maxSlack ? 0 : max(0, current) + 1
  }

  /// Returns true when `focusedIndex` points at the bottom search button (`conditionCount`).
  func isSearchButtonFocused(conditionCount: Int) -> Bool {
    conditionCount > 0 && focusedIndex == conditionCount
  }

  func verticalDirection(y: Double) -> GamepadStickDirection {
    if y >= deadzone { return .up }
    if y <= -deadzone { return .down }
    return .neutral
  }

  func isLeftStickDeflected(x: Double, y: Double) -> Bool {
    hypot(x, y) >= deadzone
  }

  /// Keeps `focusedIndex` valid across `0...count` (conditions + bottom search button); resets if empty.
  mutating func syncConditionCount(_ count: Int) {
    guard count > 0 else {
      reset()
      return
    }
    focusedIndex = min(max(0, focusedIndex), count)
  }

  /// Exits edit mode while preserving `focusedIndex` for re-entry on the same item.
  mutating func exitEditMode() {
    isEditing = false
    wantsEditAfterLoad = false
    heldDirection = .neutral
    lastStepAt = nil
    rightTriggerPressed = false
  }

  /// Full cleanup when hiding, resetting, or closing Advanced.
  mutating func reset() {
    isEditing = false
    wantsEditAfterLoad = false
    focusedIndex = 0
    heldDirection = .neutral
    lastStepAt = nil
    rightTriggerPressed = false
  }

  /// Pressing R3 enters edit mode at the current valid row without stepping,
  /// or queues entry if a lookup is still loading.
  mutating func pressR3(
    eligible: Bool,
    conditionCount: Int,
    loading: Bool = false,
    rightTriggerCurrentlyPressed: Bool = false
  ) -> GamepadAdvancedAction {
    guard eligible, !isEditing else { return .none }
    if conditionCount == 0 {
      guard loading else { return .none }
      if wantsEditAfterLoad { return .none }
      wantsEditAfterLoad = true
      return .queueEnterOnLoad
    }
    isEditing = true
    wantsEditAfterLoad = false
    focusedIndex = min(max(0, focusedIndex), conditionCount)
    heldDirection = .neutral
    lastStepAt = nil
    rightTriggerPressed = rightTriggerCurrentlyPressed
    return .entered(index: focusedIndex)
  }

  /// Enters edit mode immediately at the current valid row (e.g. when Advanced
  /// opens while the panel already holds gamepad focus via L3 sustained hold).
  mutating func enterImmediate(
    conditionCount: Int,
    rightTriggerCurrentlyPressed: Bool = false
  ) -> GamepadAdvancedAction {
    guard conditionCount > 0, !isEditing else { return .none }
    isEditing = true
    wantsEditAfterLoad = false
    focusedIndex = min(max(0, focusedIndex), conditionCount)
    heldDirection = .neutral
    lastStepAt = nil
    rightTriggerPressed = rightTriggerCurrentlyPressed
    return .entered(index: focusedIndex)
  }

  /// Processes Right Thumbstick Y updates (both value changes and repeat timer ticks).
  mutating func updateRightStick(
    y: Double,
    eligible: Bool,
    conditionCount: Int,
    loading: Bool = false,
    now: Date,
    rightTriggerCurrentlyPressed: Bool = false
  ) -> GamepadAdvancedAction {
    let dir = verticalDirection(y: y)
    guard eligible else {
      if isEditing { exitEditMode() }
      return .none
    }
    if conditionCount == 0 {
      if isEditing { exitEditMode() }
      guard loading, dir != .neutral else { return .none }
      if wantsEditAfterLoad { return .none }
      wantsEditAfterLoad = true
      return .queueEnterOnLoad
    }
    focusedIndex = min(max(0, focusedIndex), conditionCount)
    guard dir != .neutral else {
      heldDirection = .neutral
      lastStepAt = nil
      return .none
    }
    if !isEditing {
      isEditing = true
      wantsEditAfterLoad = false
      rightTriggerPressed = rightTriggerCurrentlyPressed
      applyStep(dir, conditionCount: conditionCount)
      heldDirection = dir
      lastStepAt = now
      return .entered(index: focusedIndex)
    }
    if dir != heldDirection {
      let previous = focusedIndex
      applyStep(dir, conditionCount: conditionCount)
      heldDirection = dir
      lastStepAt = now
      return focusedIndex != previous ? .moved(index: focusedIndex) : .none
    }
    guard let last = lastStepAt else {
      lastStepAt = now
      return .none
    }
    if now < last {
      lastStepAt = now
      return .none
    }
    guard now.timeIntervalSince(last) + 1e-6 >= repeatInterval else { return .none }
    let previous = focusedIndex
    applyStep(dir, conditionCount: conditionCount)
    lastStepAt = now
    return focusedIndex != previous ? .moved(index: focusedIndex) : .none
  }

  /// Completes a queued R-side edit request once a lookup finishes.
  /// Cleanly drops the request if the item has no conditions or is no longer eligible.
  mutating func completePendingEnter(
    eligible: Bool,
    conditionCount: Int,
    rightTriggerCurrentlyPressed: Bool = false
  ) -> GamepadAdvancedAction {
    guard wantsEditAfterLoad else { return .none }
    wantsEditAfterLoad = false
    guard eligible, conditionCount > 0, !isEditing else { return .none }
    isEditing = true
    focusedIndex = min(max(0, focusedIndex), conditionCount)
    heldDirection = .neutral
    lastStepAt = nil
    rightTriggerPressed = rightTriggerCurrentlyPressed
    return .entered(index: focusedIndex)
  }

  private mutating func applyStep(_ dir: GamepadStickDirection, conditionCount: Int) {
    guard conditionCount > 0 else { focusedIndex = 0; return }
    switch dir {
    case .up:
      focusedIndex = max(0, focusedIndex - 1)
    case .down:
      focusedIndex = min(conditionCount, focusedIndex + 1)
    case .neutral:
      break
    }
  }

  mutating func pressA(conditionCount: Int) -> GamepadAdvancedAction {
    guard isEditing, conditionCount > 0 else { return .none }
    focusedIndex = min(max(0, focusedIndex), conditionCount)
    if focusedIndex == conditionCount {
      return .search
    }
    return .toggleSelected(index: focusedIndex)
  }

  mutating func pressRB() -> GamepadAdvancedAction {
    guard isEditing else { return .none }
    return .search
  }

  mutating func pressY() -> GamepadAdvancedAction {
    guard isEditing else { return .none }
    return .adjustSlack(-1)
  }

  mutating func updateRightTrigger(value: Double, pressed: Bool) -> GamepadAdvancedAction {
    guard isEditing else {
      rightTriggerPressed = false
      return .none
    }
    if !rightTriggerPressed {
      if pressed || value >= Self.triggerPressThreshold {
        rightTriggerPressed = true
        return .cycleSlack
      }
    } else if !pressed && value < Self.triggerReleaseThreshold {
      rightTriggerPressed = false
    }
    return .none
  }

  mutating func pressX() -> GamepadAdvancedAction {
    guard isEditing else { return .none }
    return .search
  }

  mutating func pressB() -> GamepadAdvancedAction {
    guard isEditing else { return .none }
    reset()
    return .closePanel
  }

  mutating func updateLeftStick(x: Double, y: Double, panelFocused: Bool = false) -> GamepadAdvancedAction {
    guard (isEditing || panelFocused), isLeftStickDeflected(x: x, y: y) else { return .none }
    if isEditing { exitEditMode() }
    return .returnToGame
  }

  mutating func pressDPad(
    up: Bool = false,
    down: Bool = false,
    left: Bool = false,
    right: Bool = false,
    panelFocused: Bool = false
  ) -> GamepadAdvancedAction {
    guard (isEditing || panelFocused), up || down || left || right else { return .none }
    if isEditing { exitEditMode() }
    return .returnToGame
  }
}
