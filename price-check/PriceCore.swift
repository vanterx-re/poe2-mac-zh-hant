import Foundation

struct ItemName: Decodable, Hashable {
  let k: String
  let en: String
  let zh: String
  let ja: String
  var isUnique: Bool { k == "u" }
}

enum Rarity { case unique, rare, magic, other }

struct StatLine: Hashable {
  let text: String
  let ids: [String]
  let value: Double?
}

struct ParsedItem {
  var rarity: Rarity = .other
  var itemClass: String?
  var title = ""
  var unique: ItemName?
  var base: ItemName?
  var stats: [StatLine] = []
  var corrupted = false
  var unidentified = false
  var unidentifiedTier: Int?
  /// True for text copied from the game, which starts with the item class and rarity.
  var fromGame = false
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
  private var uniques: [String: ItemName] = [:]
  private var bases: [String: ItemName] = [:]
  private var basesByLength: [(key: String, name: ItemName)] = []
  private var statIDs: [String: [String]] = [:]

  init(url: URL) throws {
    let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    names = file.names
    uniqueBases = file.uniqueBases
    classes = file.classes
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
    var text = replace("\\[(?:[^\\]|]*\\|)?([^\\]]*)\\]", in: line, with: "$1")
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
    let value = numbers.isEmpty ? nil : numbers.reduce(0, +) / Double(numbers.count)
    return (text.lowercased(), value)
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
        if ["item class", "物品種類", "物品類別", "アイテムクラス"].contains(label) {
          item.itemClass = classes[value]
          sawLabel = true
          continue
        }
        if ["rarity", "稀有度", "レアリティ"].contains(label) {
          switch value.lowercased() {
          case "unique", "傳奇", "ユニーク": item.rarity = .unique
          case "rare", "稀有", "レア": item.rarity = .rare
          case "magic", "魔法", "マジック": item.rarity = .magic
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
    if item.base == nil, let last = cleaned.last, item.rarity == .magic || item.rarity == .other {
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
    if item.rarity == .rare || item.rarity == .magic {
      // Runes and enchantments can be replaced, so they do not describe the item itself.
      for line in body where !line.hasPrefix("{") && !line.hasSuffix("(rune)") && !line.hasSuffix("(enchant)") {
        let parsed = Self.statKey(line)
        guard let ids = statIDs[parsed.key] else { continue }
        let kind = line.hasSuffix("(implicit)") ? "implicit." : "explicit."
        let matching = ids.filter { $0.hasPrefix(kind) }
        let preferred = matching.isEmpty ? ids : matching
        let stat = StatLine(text: line, ids: Array(Set(preferred)).sorted(), value: parsed.value)
        if !item.stats.contains(where: { $0.ids == stat.ids }) { item.stats.append(stat) }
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
  private(set) var exaltedPerDivine: Double?
  private(set) var chaosPerDivine: Double?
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
    exaltedPerDivine = nil
    chaosPerDivine = nil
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
    exaltedPerDivine = rates["exalted"]
    chaosPerDivine = rates["chaos"]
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
    "Quivers": "armour.quiver", "Gloves": "armour.gloves", "Boots": "armour.boots",
    "Body Armours": "armour.chest", "Helmets": "armour.helmet", "Tower Shields": "armour.towershield",
    "Bucklers": "armour.buckler", "Targes": "armour.targe", "Crest Shields": "armour.crestshield",
    "Foci": "armour.focus", "Amulets": "accessory.amulet", "Rings": "accessory.ring", "Belts": "accessory.belt",
    "Jewels": "jewel", "Life Flasks": "flask.life", "Mana Flasks": "flask.mana", "Charms": "flask.charm",
    "Waystones": "map.waystone", "Tablet": "map.tablet", "Relics": "sanctum.relic",
  ]

  // "securable" lists instant-buyout items only, so the prices are ones that can really be paid.
  private static let status = ["option": "securable"]

  static func named(_ name: String?, base: String?) -> [String: Any] {
    var query: [String: Any] = ["status": status, "stats": [["type": "and", "filters": [Any]()] as [String: Any]]]
    if let name { query["name"] = name }
    if let base { query["type"] = base }
    return query
  }

  static func unidentified(_ item: ParsedItem) -> [String: Any]? {
    guard let base = item.base else { return nil }
    var query = named(nil, base: base.en)
    var misc: [String: Any] = ["identified": ["option": "false"]]
    if let tier = item.unidentifiedTier { misc["unidentified_tier"] = ["min": tier] }
    query["filters"] = [
      "type_filters": ["filters": ["rarity": ["option": item.rarity == .magic ? "magic" : "rare"]]],
      "misc_filters": ["filters": misc],
    ]
    return query
  }

  /// Finds items of the same kind that share most of the modifiers at 80% or more of their value.
  static func similar(_ item: ParsedItem, relaxed: Bool = false) -> (query: [String: Any], required: Int)? {
    guard !item.stats.isEmpty else { return nil }
    let filters: [[String: Any]] = item.stats.flatMap { stat in
      stat.ids.map { id in
        guard let value = stat.value else { return ["id": id] }
        let bound = (value * 0.8 * 10).rounded() / 10
        return ["id": id, "value": value < 0 ? ["max": bound] : ["min": bound]]
      }
    }
    let normal = item.stats.count <= 2 ? item.stats.count : Int((Double(item.stats.count) * 0.6).rounded(.up))
    let required = relaxed ? max(1, normal - 1) : normal
    var typeFilters: [String: Any] = ["rarity": ["option": item.rarity == .magic ? "magic" : "rare"]]
    var query: [String: Any] = [
      "status": status,
      "stats": [["type": "count", "value": ["min": required], "filters": filters] as [String: Any]],
    ]
    if let category = item.itemClass.flatMap({ categories[$0] }) {
      typeFilters["category"] = ["option": category]
    } else if let base = item.base {
      query["type"] = base.en
    } else {
      return nil
    }
    query["filters"] = ["type_filters": ["filters": typeFilters]]
    return (query, required)
  }
}
