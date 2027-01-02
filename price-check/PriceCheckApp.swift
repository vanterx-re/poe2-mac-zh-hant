import AppKit
import ApplicationServices
import Carbon
import GameController
import SwiftUI

private let gameBundleID = "com.GGG.PathOfExile2"
private let launcherBundleID = "local.poe2.zh-hant.launcher"

private func isGame(_ app: NSRunningApplication?) -> Bool {
  guard let app, !app.isTerminated else { return false }
  return app.bundleIdentifier == gameBundleID || app.executableURL?.lastPathComponent == "Path of Exile 2"
}

/// A small local log for finding out why an item was not recognised.
enum PriceLog {
  private static let url = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/PoE2PriceCheck.log")

  static func write(_ text: String) {
    let line = "\(Date().formatted(date: .numeric, time: .standard)) \(text)\n"
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    if size < 200_000, let handle = try? FileHandle(forWritingTo: url) {
      defer { try? handle.close() }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: Data(line.utf8))
    } else {
      try? Data(line.utf8).write(to: url)
    }
  }
}

@MainActor
final class PriceModel: ObservableObject {
  struct Row: Identifiable {
    let id: String
    let left: String
    var converted: String?
    let right: String
  }

  @Published var title = ""
  @Published var subtitle = ""
  @Published var price: String?
  @Published var equivalent: String?
  @Published var priceNote: String?
  @Published var change: Double?
  @Published var listTitle: String?
  @Published var listNote: String?
  @Published var rows: [Row] = []
  @Published var status: String?
  @Published var loading = false
  @Published var needsAccessibility = false
  @Published var page: URL?
  @Published var query = ""
  @Published var focusSearch = 0
  @Published var conditions: [TradeQuery.Condition] = []
  @Published var showAdvanced = false {
    didSet {
      if oldValue, !showAdvanced {
        gamepadEditing = false
        focusedConditionIndex = 0
        onAdvancedClosed?()
      }
    }
  }
  @Published var gamepadEditing = false
  @Published var focusedConditionIndex = 0
  @Published var gamepadModeEnabled = true
  @Published var gamepadConnected = false
  @Published var openedFromGamepad = false
  @Published private(set) var customSlack = 0
  var onAdvancedClosed: (() -> Void)?
  var onLookupFinished: (() -> Void)?
  private var wantsAdvanced = false
  private let slackPreference = SlackPreference()
  @Published private(set) var allowSlack = SlackPreference().allowed
  private var lastNonZeroSlack: Int?
  private(set) var slack = 0
  private var searched: (item: ParsedItem, looseness: Int)?

  var isSearchedUnique: Bool { searched?.item.unique != nil }
  var maxSlack: Int {
    GamepadAdvancedEditor.maxSlack(for: conditions, isUnique: isSearchedUnique)
  }
  var focusedConditionID: String? {
    guard conditions.indices.contains(focusedConditionIndex) else { return nil }
    return conditions[focusedConditionIndex].id
  }
  var isSearchButtonFocused: Bool {
    !conditions.isEmpty && focusedConditionIndex == conditions.count
  }

  func toggleSlack() {
    if customSlack > 0 {
      lastNonZeroSlack = customSlack
      customSlack = 0
      allowSlack = false
      slackPreference.allowed = false
    } else {
      let upper = maxSlack
      customSlack = upper > 0 ? min(upper, max(1, lastNonZeroSlack ?? slack)) : 0
      if customSlack > 0 { lastNonZeroSlack = customSlack }
      allowSlack = true
      slackPreference.allowed = true
    }
  }

  func adjustSlack(_ delta: Int) {
    let upper = maxSlack
    guard upper > 0 else {
      customSlack = 0
      return
    }
    let next = min(upper, max(0, customSlack + delta))
    customSlack = next
    if next > 0 { lastNonZeroSlack = next }
  }

  func cycleSlack() {
    let next = GamepadAdvancedEditor.nextCycledSlack(customSlack, maxSlack: maxSlack)
    customSlack = next
    if next > 0 { lastNonZeroSlack = next }
  }

  private func clampCustomSlack() {
    let clamped = GamepadAdvancedEditor.clampSlack(customSlack, for: conditions, isUnique: isSearchedUnique)
    if customSlack != clamped { customSlack = clamped }
  }

  let dictionary: ItemDictionary
  let client = PriceClient()
  private var generation = 0

  init(dictionary: ItemDictionary) { self.dictionary = dictionary }

  func reset() {
    generation += 1
    title = ""; subtitle = ""; price = nil; equivalent = nil; priceNote = nil; change = nil
    listTitle = nil; listNote = nil; rows = []; status = nil; loading = false; needsAccessibility = false; page = nil; query = ""
    conditions = []; showAdvanced = false; wantsAdvanced = false; searched = nil; slack = 0
    customSlack = 0; lastNonZeroSlack = nil; gamepadEditing = false; focusedConditionIndex = 0; openedFromGamepad = false
    onAdvancedClosed?()
  }

  /// Opens the advanced section now, or once the running lookup has produced it.
  func openAdvanced() -> String {
    if !conditions.isEmpty { showAdvanced = true; return "opened" }
    if loading { wantsAdvanced = true; return "waiting for lookup" }
    return "no advanced section"
  }

  func toggle(_ id: String) {
    guard let index = conditions.firstIndex(where: { $0.id == id }) else { return }
    conditions[index].selected.toggle()
    clampCustomSlack()
  }

  func toggleFocusedCondition() {
    guard conditions.indices.contains(focusedConditionIndex) else { return }
    conditions[focusedConditionIndex].selected.toggle()
    clampCustomSlack()
  }

  func edit(_ id: String, _ text: String) {
    guard let index = conditions.firstIndex(where: { $0.id == id }) else { return }
    conditions[index].edit(text)
    clampCustomSlack()
  }

  /// Runs one search with the conditions the player picked.
  func searchSelected() async {
    guard !loading, let searched,
          let search = TradeQuery.custom(searched.item, conditions: conditions, looseness: searched.looseness, slack: customSlack) else { return }
    generation += 1
    let current = generation
    loading = true
    status = nil
    do {
      let rates = await client.rates
      let result = try await client.trade(search.query)
      guard current == generation else { return }
      price = nil; equivalent = nil; priceNote = nil; change = nil
      listTitle = searched.item.unique == nil
        ? (searched.item.isWaystone ? "類似換界石最低價" : "類似裝備最低價")
        : "符合條件的最低價"
      listNote = search.summary
      present(result, rates: rates, reference: nil, isSimilar: true)
      PriceLog.write("custom search, \(search.summary), price \(price ?? "-"), listings " + rows.map(\.left).joined(separator: " / "))
    } catch {
      guard current == generation else { return }
      status = error.localizedDescription
    }
    loading = false
  }

  func select(_ name: ItemName) {
    var item = ParsedItem()
    item.title = name.zh
    if name.isUnique {
      item.rarity = .unique
      item.unique = name
    } else {
      item.base = name
    }
    Task { await show(item) }
  }

  func show(_ item: ParsedItem, openAdvanced: Bool = false, fromGamepad: Bool = false) async {
    reset()
    openedFromGamepad = fromGamepad
    wantsAdvanced = openAdvanced
    let current = generation
    let name = item.unique ?? item.base
    title = item.unique?.zh ?? (item.rarity == .rare ? item.title : item.base?.zh ?? item.title)
    subtitle = [item.unique?.en, item.base?.en].compactMap { $0 }.joined(separator: " · ")
    guard name != nil || !item.stats.isEmpty || (item.rarity != .unique && TradeQuery.category(for: item) != nil) else {
      status = "對照表裡找不到「\(item.title)」，可能是新版本才加入的物品。"
      return
    }
    loading = true
    var problems: [String] = []
    do { try await client.loadPrices() } catch is CancellationError {} catch {
      problems.append("參考價讀取失敗：\(error.localizedDescription)")
    }
    guard current == generation else { return }

    let rates = await client.rates
    guard current == generation else { return }
    var query: [String: Any]?
    var reference: Quote?
    var isSimilar = false
    var automatic: TradeQuery.Similar?
    let allowSlack = self.allowSlack
    switch TradeQuery.plan(item, uniqueBases: dictionary.uniqueBases, allowSlack: allowSlack) {
    case .unique(let uniqueName, let base):
      reference = await client.quote(unique: uniqueName, base: base, corrupted: item.corrupted)
      guard current == generation else { return }
      if let reference { apply(reference, rates: rates) }
      query = TradeQuery.named(uniqueName, base: base)
      listTitle = "目前上架最低價"
    case .unidentifiedUnique(let base):
      let quotes = await client.uniqueQuotes(base: base)
      let chinese = Dictionary(dictionary.names.filter(\.isUnique).map { ($0.en, $0.zh) }, uniquingKeysWith: { a, _ in a })
      let found = quotes.prefix(8).enumerated().map { index, entry in
        Row(id: "\(index)", left: chinese[entry.name] ?? entry.name, right: format(divine: entry.quote.divine, rates: rates))
      }
      guard current == generation else { return }
      listTitle = "未鑑定，這個基底可能是"
      rows = found
      if found.isEmpty { status = "找不到使用這個基底的傳奇物品價格。" }
    case .unidentified(let search, let title):
      query = search
      listTitle = title
    case .similar(let similar, let title):
      query = similar.query
      isSimilar = true
      automatic = similar
      listTitle = title
      listNote = similar.summary
    case .category(let search, let title):
      query = search
      listTitle = title
    case .currencyOrNamed(let base, let gem):
      if let quote = await client.quote(currency: base) {
        guard current == generation else { return }
        apply(quote, rates: rates, own: base)
      } else {
        query = TradeQuery.named(nil, base: base)
        listTitle = gem ? "同名寶石最低價（不分等級）" : "同名物品最低價"
      }
    case .unreadableRare:
      status = "讀不到可搜尋的詞綴。稀有裝備的價格由詞綴決定，無法只用名稱查價。"
    case .unknown:
      break
    }
    guard current == generation else { return }

    if let query {
      do {
        var result = try await client.trade(query)
        var level = 0
        // Widen the search while too few listings are found to judge a price.
        while isSimilar, result.listings.count < 3, level < TradeQuery.loosest {
          level += 1
          guard current == generation else { return }
          guard let wider = TradeQuery.similar(item, looseness: level, allowSlack: allowSlack) else { break }
          let found: TradeResult
          do { found = try await client.trade(wider.query) } catch {
            if result.listings.isEmpty { throw error }
            break
          }
          guard current == generation else { return }
          if found.listings.count > result.listings.count || result.listings.isEmpty {
            result = found
            automatic = wider
            listNote = wider.summary
          }
        }
        guard current == generation else { return }
        present(result, rates: rates, reference: reference, isSimilar: isSimilar)
        if result.listings.isEmpty, !allowSlack, (automatic?.slack ?? 0) > 0 {
          status = "找不到全部條件都符合的上架物品。可在「進階」取消部分條件，或重新勾選「允許少符合」。"
        }
      } catch is CancellationError {
      } catch {
        guard current == generation else { return }
        listTitle = nil
        listNote = nil
        problems.append(error.localizedDescription)
      }
    }
    let uniqueConditions = TradeQuery.uniqueConditions(item)
    if !uniqueConditions.isEmpty {
      searched = (item, 0)
      conditions = uniqueConditions
      slack = 0
      customSlack = 0
      showAdvanced = wantsAdvanced
      if showAdvanced { PriceLog.write("advanced section opened after lookup") }
    }
    if let automatic {
      searched = (item, automatic.looseness)
      conditions = automatic.conditions
      slack = automatic.slack
      customSlack = allowSlack ? GamepadAdvancedEditor.clampSlack(automatic.slack, for: automatic.conditions, isUnique: item.unique != nil) : 0
      if customSlack > 0 { lastNonZeroSlack = customSlack }
      showAdvanced = wantsAdvanced && !conditions.isEmpty
      if showAdvanced { PriceLog.write("advanced section opened after lookup") }
    }
    if price == nil, rows.isEmpty, status == nil, problems.isEmpty { status = "查不到這個物品的價格。" }
    if !problems.isEmpty { status = problems.joined(separator: "\n") }
    loading = false
    onLookupFinished?()
  }

  private func present(_ result: TradeResult, rates: Rates, reference: Quote?, isSimilar: Bool) {
    page = result.page
    let listings = rates.sorted(result.listings)
    let estimate = rates.estimate(listings)
    let market = rates.market(listings)
    var unit = market
    if let reference, let value = reference.divine {
      apply(reference, rates: rates, market: market)
      unit = rates.unit(for: value, market: market)
      if let market, market != unit, let estimate, rates.unit(for: estimate, market: market) == market {
        // The reference is too small for the market's currency, so bridge the two.
        equivalent = "≈ \(format(divine: value, rates: rates, unit: market))"
        unit = market
      }
      if let estimate, listings.count >= 3, estimate > value * 3 || estimate * 3 < value {
        listNote = "目前上架價約 \(format(divine: estimate, rates: rates, unit: unit))，與 poe.ninja 參考價差距較大"
      }
    } else if let estimate {
      let chosen = rates.unit(for: estimate, market: market)
      unit = chosen
      if isSimilar {
        price = "約 \(format(divine: estimate, rates: rates, unit: chosen))"
        priceNote = "最低 \(min(5, listings.count)) 件的中位數 · 共 \(result.total >= 10000 ? "10000+" : "\(result.total)") 件上架"
      }
    }
    rows = listings.prefix(6).map { listing in
      var converted: String?
      if let unit, listing.currency != unit, let value = rates.value(listing) {
        converted = "≈ \(format(divine: value, rates: rates, unit: unit))"
      }
      return Row(id: listing.id, left: "\(number(listing.amount)) \(currencyName(listing.currency))",
                 converted: converted, right: age(listing.indexed))
    }
    if rows.isEmpty { status = "目前沒有可直接購買的上架物品。" }
    else { priceNote = priceNote ?? "共 \(result.total >= 10000 ? "10000+" : "\(result.total)") 件上架" }
  }

  private func apply(_ quote: Quote, rates: Rates, market: String? = nil, own: String? = nil) {
    guard let value = quote.divine else { return }
    let others = ["chaos", "exalted"].filter { rates.divine[$0] != nil }
    if own == "Divine Orb", let first = others.first {
      price = format(divine: value, rates: rates, unit: first)
      equivalent = others.dropFirst().first.map { "≈ \(format(divine: value, rates: rates, unit: $0))" }
    } else {
      var preferred = market ?? quote.market
      // Never price a chaos or exalted orb in itself.
      let itself = ["Chaos Orb": "chaos", "Exalted Orb": "exalted"][own ?? ""]
      if preferred == itself { preferred = nil }
      var unit = rates.unit(for: value, market: preferred)
      if unit == itself { unit = others.first { $0 != itself } ?? "divine" }
      price = format(divine: value, rates: rates, unit: unit)
      let other = others.first { $0 != unit && $0 != itself }
      equivalent = other.flatMap { id in
        // Only add a second currency when the amount is meaningful in it.
        rates.amount(value, in: id) >= 0.5 ? "≈ \(format(divine: value, rates: rates, unit: id))" : nil
      }
    }
    change = quote.change
    priceNote = ["poe.ninja 參考價", quote.count.map { "\($0) 件上架" }].compactMap { $0 }.joined(separator: " · ")
  }

  private func format(divine value: Double?, rates: Rates, unit: String? = nil) -> String {
    guard let value else { return "—" }
    let unit = unit ?? rates.unit(for: value)
    return "\(number(rates.amount(value, in: unit))) \(currencyName(unit))"
  }

  private func number(_ value: Double) -> String {
    let digits = value >= 100 ? 0 : (value >= 10 ? 1 : 2)
    return value.formatted(.number.precision(.fractionLength(0...digits)))
  }

  private func currencyName(_ id: String) -> String {
    let english = [
      "divine": "Divine Orb", "exalted": "Exalted Orb", "chaos": "Chaos Orb", "alch": "Orb of Alchemy",
      "annul": "Orb of Annulment", "regal": "Regal Orb", "vaal": "Vaal Orb", "aug": "Orb of Augmentation",
      "transmute": "Orb of Transmutation", "mirror": "Mirror of Kalandra", "chance": "Orb of Chance",
    ][id]
    return english.flatMap { dictionary.chineseName(forBase: $0) } ?? id
  }

  private func age(_ date: Date?) -> String {
    guard let date else { return "" }
    let minutes = max(0, Int(-date.timeIntervalSinceNow / 60))
    if minutes < 1 { return "剛剛" }
    if minutes < 60 { return "\(minutes) 分鐘前" }
    if minutes < 1440 { return "\(minutes / 60) 小時前" }
    return "\(minutes / 1440) 天前"
  }
}

struct PriceView: View {
  @ObservedObject var model: PriceModel
  let close: () -> Void
  let layout: () -> Void
  var releaseFocus: () -> Void = {}
  @FocusState private var searching: Bool

  private let gold = Color(red: 0.91, green: 0.78, blue: 0.51)
  private var suggestions: [ItemName] { model.dictionary.search(model.query, limit: 7) }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("輸入物品名稱", text: $model.query)
          .textFieldStyle(.plain)
          .focused($searching)
          .onSubmit { if let first = suggestions.first { model.select(first) } }
        Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .help(model.gamepadModeEnabled ? "關閉（Esc / 手把 B）" : "關閉（Esc）")
          .accessibilityLabel("關閉")
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.08)))

      if !model.query.isEmpty {
        if suggestions.isEmpty { Text("找不到符合的物品").foregroundStyle(.secondary) }
        ForEach(suggestions, id: \.self) { name in
          Button { model.select(name) } label: {
            HStack {
              Text(name.zh).foregroundStyle(name.isUnique ? Color.orange : .primary)
              Spacer()
              Text(name.en).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      } else {
        details
      }
    }
    .font(.system(size: 13))
    .padding(14)
    .frame(width: 350, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.09, green: 0.09, blue: 0.1).opacity(0.97)))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(gold.opacity(model.gamepadEditing ? 0.75 : 0.35)))
    .environment(\.colorScheme, .dark)
    .onChange(of: model.focusSearch) { _ in searching = true }
    .background(GeometryReader { proxy in
      Color.clear.onChange(of: proxy.size) { _ in layout() }
    })
  }

  @ViewBuilder private var details: some View {
    if !model.title.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        Text(model.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(gold)
        if !model.subtitle.isEmpty {
          Text(model.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
        }
      }
    }
    if let price = model.price {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(price).font(.system(size: 24, weight: .bold)).monospacedDigit()
        if let change = model.change {
          Text("7 天 \(change >= 0 ? "+" : "")\(change.formatted(.number.precision(.fractionLength(0))))%")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(change >= 0 ? .green : .red)
        }
      }
    }
    if let equivalent = model.equivalent {
      Text(equivalent).foregroundStyle(.secondary).monospacedDigit()
    }
    if let note = model.priceNote {
      Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
    }
    if let title = model.listTitle {
      Divider()
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 12, weight: .medium))
        if let note = model.listNote {
          Text(note).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
      }
      .foregroundStyle(.secondary)
      ForEach(model.rows) { row in
        HStack(spacing: 6) {
          Text(row.left).monospacedDigit()
          if let converted = row.converted {
            Text(converted).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
          }
          Spacer()
          Text(row.right).font(.system(size: 11)).foregroundStyle(.secondary)
        }
      }
    }
    if !model.conditions.isEmpty { advanced }
    if model.loading {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("查價中…").foregroundStyle(.secondary)
      }
    }
    if let status = model.status {
      Text(status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    if model.needsAccessibility || model.page != nil || !model.conditions.isEmpty {
      HStack(spacing: 8) {
        if model.needsAccessibility {
          control("開啟輔助使用設定", prominent: true) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
              NSWorkspace.shared.open(url)
            }
          }
          control("顯示程式位置") {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
          }
        }
        if let page = model.page {
          control("在瀏覽器開啟官方市集") { NSWorkspace.shared.open(page) }
        }
        if !model.conditions.isEmpty {
          Spacer()
          if model.gamepadModeEnabled && !model.showAdvanced && model.gamepadConnected && !model.openedFromGamepad {
            Text("推右搖桿進階")
              .font(.system(size: 11))
              .foregroundStyle(gold.opacity(0.8))
              .lineLimit(1)
          }
          control(model.showAdvanced ? "收合進階" : "進階", icon: model.showAdvanced ? "chevron.up" : "chevron.down") {
            if model.showAdvanced { releaseFocus() }
            model.showAdvanced.toggle()
          }
        }
      }
    }
    if model.gamepadModeEnabled && model.openedFromGamepad && !model.showAdvanced {
      if !model.conditions.isEmpty {
        Text("推右搖桿進階 · 左搖桿回遊戲 · B 關閉")
          .font(.system(size: 11))
          .foregroundStyle(gold.opacity(0.85))
      } else if !model.loading {
        Text("左搖桿／十字鍵回遊戲 · B 關閉")
          .font(.system(size: 11))
          .foregroundStyle(gold.opacity(0.85))
      }
    }
  }

  private func control(_ title: String, icon: String? = nil, prominent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(title)
        if let icon { Image(systemName: icon).font(.system(size: 9, weight: .bold)) }
      }
      .font(.system(size: 12, weight: prominent ? .semibold : .regular))
      .foregroundStyle(prominent ? Color.black : Color.primary)
      .padding(.horizontal, 9)
      .padding(.vertical, 4)
      .background(RoundedRectangle(cornerRadius: 6).fill(prominent ? gold : Color.white.opacity(0.12)))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
  }

  @ViewBuilder private var advanced: some View {
    if model.showAdvanced {
      let count = model.conditions.filter(\.selected).count
      let invalid = model.conditions.contains { $0.selected && $0.isInvalid }
      let blocked = count == 0 || invalid || model.loading
      Divider()
      VStack(alignment: .leading, spacing: 8) {
        if model.gamepadEditing {
          VStack(alignment: .leading, spacing: 3) {
            HStack {
              Text("手把編輯模式").font(.system(size: 12, weight: .semibold)).foregroundStyle(gold)
              Spacer()
              Text("B 關閉").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text("右搖桿選 · A勾/搜尋 · RB直接搜 · RT調容錯 · 左搖桿回遊戲")
              .font(.system(size: 11))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        } else if model.gamepadModeEnabled && (model.gamepadConnected || model.openedFromGamepad) {
          VStack(alignment: .leading, spacing: 2) {
            Text("勾選搜尋條件，點數值可修改").font(.system(size: 12, weight: .medium))
            Text("推右搖桿或按 R3 進入手把編輯")
              .font(.system(size: 11))
              .foregroundStyle(gold.opacity(0.85))
          }
          .foregroundStyle(.secondary)
        } else {
          HStack {
            Text("勾選搜尋條件，點數值可修改").font(.system(size: 12, weight: .medium))
            Spacer()
            Text("需用滑鼠操作").font(.system(size: 11))
          }
          .foregroundStyle(.secondary)
        }
        // Leave room for the results above so the panel fits on the screen.
        let room = min(230, max(110, (NSScreen.main?.visibleFrame.height ?? 800) - 480))
        if CGFloat(model.conditions.count) * 26 > room {
          ScrollViewReader { proxy in
            ScrollView { conditionList.padding(.trailing, 8) }
              .frame(height: room)
              .onAppear {
                guard model.gamepadEditing, let id = model.focusedConditionID else { return }
                proxy.scrollTo(id)
              }
              .onChange(of: model.focusedConditionID) { id in
                guard model.gamepadEditing, let id else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                  proxy.scrollTo(id)
                }
              }
              .onChange(of: model.gamepadEditing) { editing in
                guard editing, let id = model.focusedConditionID else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                  proxy.scrollTo(id)
                }
              }
          }
        } else {
          conditionList
        }
        if model.maxSlack > 0 {
          Button { model.toggleSlack() } label: {
            HStack(spacing: 7) {
              checkbox(model.customSlack > 0)
              Text(model.customSlack > 0 ? "允許少符合 \(model.customSlack) 項詞綴" : "全部符合（0 項可缺）")
                .foregroundStyle(.secondary)
              Spacer()
              if model.gamepadEditing {
                Text("RT 切換 · Y −")
                  .font(.system(size: 10))
                  .foregroundStyle(.secondary)
              }
            }
            .font(.system(size: 12))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusable(false)
        }
        let searchFocused = model.gamepadEditing && model.isSearchButtonFocused
        HStack(spacing: 8) {
          control("用所選 \(count) 項條件搜尋", prominent: true, action: submit)
            .disabled(blocked)
            .opacity(blocked ? 0.45 : 1)
            .padding(2)
            .overlay(
              RoundedRectangle(cornerRadius: 8)
                .strokeBorder(searchFocused ? Color.white.opacity(0.95) : Color.clear, lineWidth: 2)
            )
            .shadow(color: searchFocused ? gold.opacity(0.65) : .clear, radius: 5)
          if searchFocused && !blocked {
            Text("按 A 搜尋")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(gold)
          }
          if invalid { Text("請輸入數字").font(.system(size: 11)).foregroundStyle(.red) }
        }
      }
    }
  }

  private func submit() {
    guard !model.loading, model.conditions.contains(where: \.selected),
          !model.conditions.contains(where: { $0.selected && $0.isInvalid }) else { return }
    releaseFocus()
    Task { await model.searchSelected() }
  }

  private func checkbox(_ on: Bool) -> some View {
    Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? gold : Color.secondary)
  }

  private var conditionList: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(model.conditions.enumerated()), id: \.element.id) { index, condition in
        let focused = model.gamepadEditing && model.focusedConditionIndex == index
        HStack(spacing: 4) {
          Button { model.toggle(condition.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
              checkbox(condition.selected)
              Text(condition.label)
                .foregroundStyle(condition.selected ? Color.primary : Color.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 4)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusable(false)
          .accessibilityAddTraits(condition.selected ? .isSelected : [])
          if condition.isEditable {
            Text(condition.exact ? "=" : (condition.shownAsMaximum ? "≤" : "≥")).font(.system(size: 11)).foregroundStyle(.secondary)
            BoundField(text: condition.shownBound, label: condition.label, dimmed: !condition.selected,
                       onChange: { model.edit(condition.id, $0) }, onSubmit: submit)
              .frame(width: 48, height: 15)
              .padding(.horizontal, 4)
              .padding(.vertical, 2)
              .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.1)))
              .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(condition.isInvalid ? Color.red : .clear))
          }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 5).fill(focused ? gold.opacity(0.16) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? gold.opacity(0.75) : .clear, lineWidth: 1))
        .id(condition.id)
      }
    }
  }
}

/// A text field that may take keyboard focus from the game when clicked.
private final class BoundTextField: NSTextField {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct BoundField: NSViewRepresentable {
  let text: String
  let label: String
  let dimmed: Bool
  let onChange: (String) -> Void
  let onSubmit: () -> Void

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: BoundField
    init(_ parent: BoundField) { self.parent = parent }
    func controlTextDidChange(_ note: Notification) {
      if let field = note.object as? NSTextField { parent.onChange(field.stringValue) }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
      parent.onSubmit()
      return true
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> BoundTextField {
    let field = BoundTextField(string: text)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.alignment = .right
    field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    field.placeholderString = "不限"
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.setAccessibilityLabel(label)
    field.delegate = context.coordinator
    return field
  }

  func updateNSView(_ field: BoundTextField, context: Context) {
    context.coordinator.parent = self
    if field.stringValue != text { field.stringValue = text }
    field.textColor = dimmed ? .secondaryLabelColor : .labelColor
  }
}

/// Lets the first click reach the controls while the game keeps keyboard focus.
private final class PriceHostingView: NSHostingView<PriceView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PricePanel: NSPanel {
  var onCancel: (() -> Void)?
  /// Only text fields may take keyboard focus from the game.
  var wantsKey = false
  override var canBecomeKey: Bool { wantsKey }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      let point = event.locationInWindow
      if point.y > frame.height - 50, point.x < frame.width - 45 {
        wantsKey = true
      } else if let field = Self.boundField(at: point, in: contentView) {
        wantsKey = true
        if !isKeyWindow { makeKey() }
        if field.currentEditor() == nil {
          makeFirstResponder(field)
          field.currentEditor()?.selectAll(nil)
          return
        }
      }
    }
    super.sendEvent(event)
  }

  private static func boundField(at point: NSPoint, in view: NSView?) -> BoundTextField? {
    guard let view, !view.isHidden else { return nil }
    if let field = view as? BoundTextField {
      // Include the padding drawn around the field.
      let area = field.convert(field.bounds, to: nil).insetBy(dx: -4, dy: -2)
      if let clip = field.enclosingScrollView, !clip.convert(clip.bounds, to: nil).contains(point) { return nil }
      return area.contains(point) ? field : nil
    }
    for child in view.subviews {
      if let field = boundField(at: point, in: child) { return field }
    }
    return nil
  }
  override var canBecomeMain: Bool { false }
  override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class PriceCheckController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
  private static var shared: PriceCheckController?
  private var model: PriceModel!
  private var panel: PricePanel!
  private var hosting: NSHostingView<PriceView>!
  private var statusItem: NSStatusItem!
  private var handler: EventHandlerRef?
  private var escapeKey: EventHotKeyRef?
  private var hideTimer: Timer?
  private var leagues: [String] = []
  private var anchor = NSPoint.zero
  private var clipboardTimer: Timer?
  private var clipboardCount = 0
  private var lastTick = Date()
  private var copyKeyDown = false
  private var hold = CopyHold()
  private var pendingCopy: (pressed: Date, control: Bool)?
  private let launchOptions = PriceCheckLaunchOptions.parse(arguments: CommandLine.arguments)
  private var gamepadHold = GamepadHold()
  private var gamepadHoldTimer: Timer?
  private var gamepadEdit = GamepadAdvancedEditor()
  private var gamepadEditTimer: Timer?
  private var enteringGamepadEdit = false
  private var enteringGamepadFocus = false
  private var focusReturnGeneration = 0
  private var pendingGamepadTrigger: Date?
  private var gamepadWantsAdvanced = false
  private var sendingSyntheticCopy = false
  private var panelFromGamepad = false
  private var accessibilityPrompted = false
  private var activity: NSObjectProtocol?

  func applicationDidFinishLaunching(_ notification: Notification) {
    Self.shared = self
    guard let url = Bundle.main.url(forResource: "names", withExtension: "json"),
          let dictionary = try? ItemDictionary(url: url) else {
      let alert = NSAlert()
      alert.messageText = "找不到物品名稱對照表"
      alert.informativeText = "請重新安裝 PoE2 查價。"
      alert.runModal()
      NSApp.terminate(nil)
      return
    }
    model = PriceModel(dictionary: dictionary)
    model.gamepadModeEnabled = launchOptions.gamepadModeEnabled
    model.onAdvancedClosed = { [weak self] in self?.resetGamepadEditMode() }
    model.onLookupFinished = { [weak self] in self?.completePendingGamepadEdit() }
    buildPanel()
    buildMenu()
    installHandler()
    if launchOptions.gamepadModeEnabled {
      setupGamepads()
    }

    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(appDidResignActive), name: NSApplication.didResignActiveNotification, object: nil)
    frontAppChanged()
    PriceLog.write("started, gamepadMode \(launchOptions.gamepadModeEnabled), key state access \(CGPreflightListenEventAccess())")
    if launchOptions.fromLauncher {
      center.addObserver(self, selector: #selector(appTerminated), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    Task {
      await loadLeague()
      if let index = CommandLine.arguments.firstIndex(of: "--demo"), CommandLine.arguments.count > index + 2 {
        await demo(input: CommandLine.arguments[index + 1], output: CommandLine.arguments[index + 2])
      } else {
        try? await model.client.loadPrices()
      }
    }
  }

  /// Quits once both the launcher and the game are closed. The delay covers the launcher
  /// restarting after an update and the game still starting up.
  @objc private func appTerminated() {
    Task {
      try? await Task.sleep(nanoseconds: 30_000_000_000)
      let inUse = NSWorkspace.shared.runningApplications.contains {
        isGame($0) || $0.bundleIdentifier == launcherBundleID
      }
      if !inUse { NSApp.terminate(nil) }
    }
  }

  @objc private func turnOff() {
    // Also clears the launcher's checkbox, in case the launcher is not running.
    let domain = launcherBundleID as CFString
    CFPreferencesSetAppValue("priceCheck.enabled" as CFString, kCFBooleanFalse, domain)
    CFPreferencesAppSynchronize(domain)
    NSApp.terminate(nil)
  }

  // MARK: Leagues

  private func loadLeague() async {
    leagues = (try? await model.client.leagues()) ?? leagues
    let saved = UserDefaults.standard.string(forKey: "league")
    let league = saved.flatMap { leagues.isEmpty || leagues.contains($0) ? $0 : nil } ?? leagues.first ?? "Standard"
    await model.client.setLeague(league)
  }

  @objc private func chooseLeague(_ sender: NSMenuItem) {
    guard let league = sender.representedObject as? String else { return }
    UserDefaults.standard.set(league, forKey: "league")
    Task {
      await model.client.setLeague(league)
      try? await model.client.loadPrices()
    }
  }

  // MARK: Menu

  private func buildMenu() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.button?.title = "價"
    statusItem.button?.toolTip = "PoE2 查價"
    let menu = NSMenu()
    menu.delegate = self
    statusItem.menu = menu
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let hint = NSMenuItem(title: "遊戲中指著物品按 ⌃ Control + C", action: nil, keyEquivalent: "")
    hint.isEnabled = false
    menu.addItem(hint)
    if launchOptions.gamepadModeEnabled {
      let gamepadHint = NSMenuItem(title: "手把：長按 L3 查價/進階，右搖桿/R3 編輯（B 關閉）", action: nil, keyEquivalent: "")
      gamepadHint.isEnabled = false
      menu.addItem(gamepadHint)
    }
    menu.addItem(item("搜尋物品價格…", #selector(openSearch)))
    menu.addItem(.separator())

    let league = NSMenuItem(title: "聯盟", action: nil, keyEquivalent: "")
    let leagueMenu = NSMenu()
    let selected = UserDefaults.standard.string(forKey: "league") ?? leagues.first
    for name in leagues {
      let entry = item(name, #selector(chooseLeague(_:)))
      entry.representedObject = name
      entry.state = name == selected ? .on : .off
      leagueMenu.addItem(entry)
    }
    league.submenu = leagueMenu
    menu.addItem(league)

    menu.addItem(.separator())
    menu.addItem(item("關閉查價", #selector(turnOff)))
  }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
    entry.target = self
    return entry
  }

  // MARK: Hotkeys

  private func installHandler() {
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          PriceCheckController.shared?.hide()
        }
      }
      return noErr
    }, 1, &type, nil, &handler)
  }

  private func register(_ key: Int, _ modifiers: Int, id: UInt32) -> EventHotKeyRef? {
    var reference: EventHotKeyRef?
    let result = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x504F4550, id: id),
                                     GetApplicationEventTarget(), 0, &reference)
    return result == noErr ? reference : nil
  }

  private func release(_ key: inout EventHotKeyRef?) {
    if let key { UnregisterEventHotKey(key) }
    key = nil
  }

  @objc private func frontAppChanged() {
    syncFrontmostState(reason: "frontAppChanged")
  }

  private func syncFrontmostState(reason: String) {
    let front = NSWorkspace.shared.frontmostApplication
    let inGame = isGame(front)
    let isSelfFront = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    let inGamepadPanel = launchOptions.gamepadModeEnabled && panel.isVisible && panelFromGamepad && (NSApp.isActive || isSelfFront)
    let hadTimer = clipboardTimer != nil
    watchClipboard(inGame, preserveGamepadHold: inGamepadPanel)
    updateGamepadHoldTimer()
    updateEscape()
    if reason == "frontAppChanged" || hadTimer != (clipboardTimer != nil) {
      PriceLog.write("\(reason): front=\(front?.bundleIdentifier ?? "-") inGame=\(inGame) appActive=\(NSApp.isActive) panelVisible=\(panel.isVisible) clipboardTimer=\(clipboardTimer != nil)")
    }
  }

  private func updateEscape() {
    let wanted = panel.isVisible && !panel.isKeyWindow && isGame(NSWorkspace.shared.frontmostApplication)
    if wanted, escapeKey == nil { escapeKey = register(kVK_Escape, 0, id: 2) }
    if !wanted { release(&escapeKey) }
  }

  @objc private func appDidBecomeActive() {
    updateGamepadHoldTimer()
    updateEscape()
  }

  @objc private func appDidResignActive() {
    exitGamepadEditMode(returnToGame: false)
    updateGamepadHoldTimer()
  }

  // MARK: Gamepad

  private func setupGamepads() {
    GCController.shouldMonitorBackgroundEvents = true
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(gamepadConnected(_:)), name: .GCControllerDidConnect, object: nil)
    center.addObserver(self, selector: #selector(gamepadDisconnected(_:)), name: .GCControllerDidDisconnect, object: nil)
    for controller in GCController.controllers() {
      attachGamepad(controller)
    }
    updateGamepadAvailability()
  }

  @objc private func gamepadConnected(_ notification: Notification) {
    guard let controller = notification.object as? GCController else { return }
    attachGamepad(controller)
    updateGamepadAvailability()
    handleGamepadL3Change()
  }

  @objc private func gamepadDisconnected(_ notification: Notification) {
    if let controller = notification.object as? GCController {
      PriceLog.write("gamepad disconnected: \(controller.vendorName ?? "unknown")")
    }
    updateGamepadAvailability()
    handleGamepadL3Change()
  }

  private func updateGamepadAvailability() {
    model.gamepadConnected = GCController.controllers().contains { $0.extendedGamepad != nil }
  }

  private func attachGamepad(_ controller: GCController) {
    controller.handlerQueue = .main
    guard let gamepad = controller.extendedGamepad else { return }
    PriceLog.write("gamepad connected: \(controller.vendorName ?? "unknown")")
    gamepad.leftThumbstickButton?.pressedChangedHandler = { [weak self] _, _, _ in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadL3Change()
        }
      }
    }
    gamepad.rightThumbstickButton?.pressedChangedHandler = { [weak self] _, _, pressed in
      guard pressed else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadR3Pressed()
        }
      }
    }
    gamepad.rightThumbstick.valueChangedHandler = { [weak self] _, _, yValue in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadRightStick(y: Double(yValue))
        }
      }
    }
    gamepad.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in
      guard pressed else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadButtonA()
        }
      }
    }
    gamepad.rightShoulder.pressedChangedHandler = { [weak self] _, _, pressed in
      guard pressed else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadRightShoulder()
        }
      }
    }
    gamepad.rightTrigger.valueChangedHandler = { [weak self] _, value, pressed in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadRightTrigger(value: Double(value), pressed: pressed)
        }
      }
    }
    gamepad.buttonX.pressedChangedHandler = { [weak self] _, _, pressed in
      guard pressed else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadButtonX()
        }
      }
    }
    gamepad.buttonY.pressedChangedHandler = { [weak self] _, _, pressed in
      guard pressed else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadButtonY()
        }
      }
    }
    gamepad.buttonB.pressedChangedHandler = { [weak self] _, _, pressed in
      guard pressed else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadButtonB()
        }
      }
    }
    gamepad.leftThumbstick.valueChangedHandler = { [weak self] _, xValue, yValue in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadLeftStick(x: Double(xValue), y: Double(yValue))
        }
      }
    }
    gamepad.dpad.valueChangedHandler = { [weak self] dpad, _, _ in
      let up = dpad.up.isPressed
      let down = dpad.down.isPressed
      let left = dpad.left.isPressed
      let right = dpad.right.isPressed
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self?.handleGamepadDPad(up: up, down: down, left: left, right: right)
        }
      }
    }
  }

  private func anyL3Pressed() -> Bool {
    GCController.controllers().contains { $0.extendedGamepad?.leftThumbstickButton?.isPressed == true }
  }

  private func activeRightStickY() -> Double {
    var best = 0.0
    for controller in GCController.controllers() {
      guard let y = controller.extendedGamepad?.rightThumbstick.yAxis.value else { continue }
      if abs(Double(y)) > abs(best) { best = Double(y) }
    }
    return best
  }

  private func anyRightTriggerPressed() -> Bool {
    GCController.controllers().contains { controller in
      guard let rt = controller.extendedGamepad?.rightTrigger else { return false }
      return rt.isPressed || Double(rt.value) >= GamepadAdvancedEditor.triggerPressThreshold
    }
  }

  private var hasGamepadPanelFocus: Bool {
    launchOptions.gamepadModeEnabled
      && panel.isVisible
      && panelFromGamepad
      && (NSApp.isActive || panel.isKeyWindow)
  }

  private var hasGamepadFocusContext: Bool {
    launchOptions.gamepadModeEnabled
      && panel.isVisible
      && !model.needsAccessibility
      && (gamepadEdit.isEditing || isGame(NSWorkspace.shared.frontmostApplication) || NSApp.isActive || panel.isKeyWindow)
  }

  private var canUseGamepadEdit: Bool {
    guard hasGamepadFocusContext else { return false }
    if gamepadEdit.isEditing {
      return model.showAdvanced && !model.conditions.isEmpty
    }
    return !model.conditions.isEmpty || model.loading
  }

  private func handleGamepadL3Change() {
    guard launchOptions.gamepadModeEnabled else { return }
    let inGame = isGame(NSWorkspace.shared.frontmostApplication)
    if inGame && clipboardTimer == nil {
      watchClipboard(true)
      PriceLog.write("handleGamepadL3Change: restored clipboardTimer while PoE 2 is frontmost")
    }
    let stage2Allowed = inGame || hasGamepadPanelFocus
    switch gamepadHold.updateEvent(
      pressed: anyL3Pressed(),
      active: inGame,
      canCompleteStage2: stage2Allowed,
      now: Date()
    ) {
    case .none:
      break
    case .triggerPriceCheck:
      triggerGamepadPriceCheck()
    case .openAdvanced:
      triggerGamepadAdvanced()
    }
    updateGamepadHoldTimer()
  }

  private func updateGamepadHoldTimer() {
    let inGame = isGame(NSWorkspace.shared.frontmostApplication)
    let needsTimer = GamepadHoldTimerPolicy.needsHoldTimer(
      gamepadModeEnabled: launchOptions.gamepadModeEnabled,
      inGame: inGame,
      hasGamepadPanelFocus: hasGamepadPanelFocus,
      clipboardTimerActive: clipboardTimer != nil,
      isHolding: gamepadHold.isHolding,
      hasFiredAdvanced: gamepadHold.hasFiredAdvanced
    )
    if needsTimer {
      guard gamepadHoldTimer == nil else { return }
      let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.handleGamepadL3Change()
        }
      }
      timer.tolerance = 0.01
      RunLoop.main.add(timer, forMode: .common)
      gamepadHoldTimer = timer
    } else {
      stopGamepadHoldTimer()
    }
  }

  private func stopGamepadHoldTimer() {
    gamepadHoldTimer?.invalidate()
    gamepadHoldTimer = nil
  }

  private func handleGamepadR3Pressed() {
    guard launchOptions.gamepadModeEnabled else { return }
    let action = gamepadEdit.pressR3(
      eligible: canUseGamepadEdit,
      conditionCount: model.conditions.count,
      loading: model.loading,
      rightTriggerCurrentlyPressed: anyRightTriggerPressed()
    )
    executeGamepadAdvancedAction(action)
  }

  private func handleGamepadRightStick(y: Double) {
    guard launchOptions.gamepadModeEnabled else { return }
    let action = gamepadEdit.updateRightStick(
      y: y,
      eligible: canUseGamepadEdit,
      conditionCount: model.conditions.count,
      loading: model.loading,
      now: Date(),
      rightTriggerCurrentlyPressed: anyRightTriggerPressed()
    )
    executeGamepadAdvancedAction(action)
  }

  private func completePendingGamepadEdit() {
    guard launchOptions.gamepadModeEnabled else { return }
    let eligible = GamepadAdvancedEditor.canActivate(
      panelVisible: panel.isVisible,
      needsAccessibility: model.needsAccessibility,
      conditionCount: model.conditions.count,
      appOrGameFocused: isGame(NSWorkspace.shared.frontmostApplication) || NSApp.isActive || panel.isKeyWindow
    )
    if gamepadEdit.wantsEditAfterLoad {
      let action = gamepadEdit.completePendingEnter(
        eligible: eligible,
        conditionCount: model.conditions.count,
        rightTriggerCurrentlyPressed: anyRightTriggerPressed()
      )
      executeGamepadAdvancedAction(action)
      return
    }
    if panelFromGamepad && model.showAdvanced && eligible && !gamepadEdit.isEditing {
      let action = gamepadEdit.enterImmediate(
        conditionCount: model.conditions.count,
        rightTriggerCurrentlyPressed: anyRightTriggerPressed()
      )
      executeGamepadAdvancedAction(action)
    }
  }

  private func handleGamepadButtonA() {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.pressA(conditionCount: model.conditions.count))
  }

  private func handleGamepadRightShoulder() {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.pressRB())
  }

  private func handleGamepadRightTrigger(value: Double, pressed: Bool) {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.updateRightTrigger(value: value, pressed: pressed))
  }

  private func handleGamepadButtonX() {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.pressX())
  }

  private func handleGamepadButtonY() {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.pressY())
  }

  private func handleGamepadLeftStick(x: Double, y: Double) {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.updateLeftStick(x: x, y: y, panelFocused: hasGamepadPanelFocus))
  }

  private func handleGamepadDPad(up: Bool, down: Bool, left: Bool, right: Bool) {
    guard launchOptions.gamepadModeEnabled else { return }
    executeGamepadAdvancedAction(gamepadEdit.pressDPad(up: up, down: down, left: left, right: right, panelFocused: hasGamepadPanelFocus))
  }

  private func executeGamepadAdvancedAction(_ action: GamepadAdvancedAction) {
    switch action {
    case .none:
      break
    case .queueEnterOnLoad:
      let result = model.openAdvanced()
      PriceLog.write("gamepad R-side edit queued while lookup is loading (\(result))")
    case .entered(let index):
      enterGamepadEditMode(index: index)
    case .moved(let index):
      model.focusedConditionIndex = index
    case .toggleSelected(let index):
      model.focusedConditionIndex = index
      model.toggleFocusedCondition()
    case .adjustSlack(let delta):
      model.adjustSlack(delta)
      PriceLog.write("gamepad slack adjusted to \(model.customSlack)/\(model.maxSlack)")
    case .cycleSlack:
      model.cycleSlack()
      PriceLog.write("gamepad slack cycled to \(model.customSlack)/\(model.maxSlack)")
    case .search:
      guard !model.loading,
            model.conditions.contains(where: \.selected),
            !model.conditions.contains(where: { $0.selected && $0.isInvalid }) else { return }
      PriceLog.write("gamepad triggered custom search (slack \(model.customSlack))")
      Task { await model.searchSelected() }
    case .returnToGame:
      exitGamepadEditMode(returnToGame: true)
    case .closePanel:
      PriceLog.write("gamepad B pressed in edit mode, hiding panel and returning to PoE 2")
      let shouldActivate = GamepadFocusReturnPolicy.shouldActivateGame(
        appIsActive: NSApp.isActive,
        panelIsKey: panel.isKeyWindow,
        gameIsFrontmost: isGame(NSWorkspace.shared.frontmostApplication)
      )
      hide()
      if shouldActivate {
        activateGame(keepPanelVisible: false)
      }
    }
  }

  private func grabGamepadPanelFocus() {
    focusReturnGeneration += 1
    enteringGamepadFocus = true
    defer { enteringGamepadFocus = false }
    NSApp.activate(ignoringOtherApps: true)
    panel.wantsKey = true
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(nil)
    updateGamepadHoldTimer()
    PriceLog.write("gamepad panel grabbed focus on present")
  }

  private func enterGamepadEditMode(index: Int) {
    focusReturnGeneration += 1
    enteringGamepadEdit = true
    defer { enteringGamepadEdit = false }
    let openedFromCompact = !model.showAdvanced
    if openedFromCompact {
      model.showAdvanced = true
    }
    model.focusedConditionIndex = index
    model.gamepadEditing = true
    NSApp.activate(ignoringOtherApps: true)
    panel.wantsKey = true
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(nil)
    startGamepadEditTimer()
    updateEscape()
    PriceLog.write("gamepad edit mode entered (row \(index)\(openedFromCompact ? ", auto-opened advanced" : ""))")
  }

  private func exitGamepadEditMode(returnToGame: Bool) {
    guard !enteringGamepadEdit && !enteringGamepadFocus else { return }
    let wasEditing = gamepadEdit.isEditing || model.gamepadEditing
    let hadPanelFocus = hasGamepadPanelFocus
    gamepadEdit.exitEditMode()
    stopGamepadEditTimer()
    model.gamepadEditing = false
    if returnToGame {
      let front = NSWorkspace.shared.frontmostApplication
      if wasEditing {
        PriceLog.write("gamepad edit mode exited, returning focus to PoE 2 (appActive=\(NSApp.isActive), panelKey=\(panel.isKeyWindow), front=\(front?.bundleIdentifier ?? "-"))")
      } else if hadPanelFocus {
        PriceLog.write("gamepad L-side input detected, returning focus to PoE 2 (appActive=\(NSApp.isActive), panelKey=\(panel.isKeyWindow), front=\(front?.bundleIdentifier ?? "-"))")
      }
      returnFocusToGame(keepPanelVisible: true)
    } else if wasEditing {
      PriceLog.write("gamepad edit mode exited")
    }
  }

  /// Hands active-app and keyboard focus back to PoE 2 without calling `orderOut`/`orderFrontRegardless`
  /// before activation (which can leave an accessory app stuck as frontmost on macOS 14+/27.3).
  private func returnFocusToGame(keepPanelVisible: Bool) {
    panel.wantsKey = false
    panel.makeFirstResponder(nil)
    if !keepPanelVisible {
      panel.orderOut(nil)
    }
    let shouldActivate = GamepadFocusReturnPolicy.shouldActivateGame(
      appIsActive: NSApp.isActive,
      panelIsKey: panel.isKeyWindow,
      gameIsFrontmost: isGame(NSWorkspace.shared.frontmostApplication)
    )
    if shouldActivate {
      activateGame(keepPanelVisible: keepPanelVisible)
    } else {
      syncFrontmostState(reason: "returnFocusToGameAlreadyInGame")
    }
    updateEscape()
  }

  private func resetGamepadEditMode() {
    gamepadEdit.reset()
    stopGamepadEditTimer()
    model.gamepadEditing = false
    model.focusedConditionIndex = 0
  }

  private func startGamepadEditTimer() {
    guard gamepadEditTimer == nil else { return }
    let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.gamepadEdit.isEditing else {
          self?.stopGamepadEditTimer()
          return
        }
        self.handleGamepadRightStick(y: self.activeRightStickY())
      }
    }
    timer.tolerance = 0.01
    RunLoop.main.add(timer, forMode: .common)
    gamepadEditTimer = timer
  }

  private func stopGamepadEditTimer() {
    gamepadEditTimer?.invalidate()
    gamepadEditTimer = nil
  }

  private func activateGame(keepPanelVisible: Bool = false) {
    guard let game = NSWorkspace.shared.runningApplications.first(where: isGame) else { return }
    focusReturnGeneration += 1
    let gen = focusReturnGeneration
    var activated = false
    if #available(macOS 14.0, *) {
      if NSApp.isActive {
        NSApp.yieldActivation(to: game)
        activated = game.activate(from: NSRunningApplication.current, options: [.activateAllWindows])
      }
      if !activated {
        activated = game.activate(options: [.activateAllWindows])
      }
    } else {
      activated = game.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    }
    if NSApp.isActive {
      NSApp.deactivate()
    }
    let frontAfter = NSWorkspace.shared.frontmostApplication
    PriceLog.write("activateGame: target pid=\(game.processIdentifier) ok=\(activated) keepPanel=\(keepPanelVisible) appActive=\(NSApp.isActive) frontAfter=\(frontAfter?.bundleIdentifier ?? "-")")
    syncFrontmostState(reason: "activateGame")

    // Verify shortly after yielding that macOS actually transferred frontmost status and
    // restarted clipboard/L3 monitoring; retry once if WindowServer left us active.
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 80_000_000)
      guard let self, self.focusReturnGeneration == gen else { return }
      let front = NSWorkspace.shared.frontmostApplication
      if !isGame(front) && (NSApp.isActive || front?.processIdentifier == ProcessInfo.processInfo.processIdentifier) {
        if !keepPanelVisible {
          self.panel.orderOut(nil)
        } else if self.panel.isKeyWindow {
          self.panel.wantsKey = false
          self.panel.orderOut(nil)
          self.panel.orderFrontRegardless()
        }
        let retried: Bool
        if #available(macOS 14.0, *) {
          NSApp.yieldActivation(to: game)
          retried = game.activate(from: NSRunningApplication.current, options: [.activateAllWindows])
            || game.activate(options: [.activateAllWindows])
        } else {
          retried = game.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
        if NSApp.isActive { NSApp.deactivate() }
        PriceLog.write("postActivateGame retry: ok=\(retried) appActive=\(NSApp.isActive) front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
        try? await Task.sleep(nanoseconds: 60_000_000)
        guard self.focusReturnGeneration == gen else { return }
      }
      self.syncFrontmostState(reason: "postActivateGame")
    }
  }

  private func handleGamepadButtonB() {
    guard launchOptions.gamepadModeEnabled, panel.isVisible else { return }
    if gamepadEdit.isEditing {
      executeGamepadAdvancedAction(gamepadEdit.pressB())
      return
    }
    guard panelFromGamepad || isGame(NSWorkspace.shared.frontmostApplication) || NSApp.isActive else { return }
    let shouldActivate = GamepadFocusReturnPolicy.shouldActivateGame(
      appIsActive: NSApp.isActive,
      panelIsKey: panel.isKeyWindow,
      gameIsFrontmost: isGame(NSWorkspace.shared.frontmostApplication)
    )
    PriceLog.write("gamepad B pressed, hiding panel (shouldActivate=\(shouldActivate))")
    hide()
    if shouldActivate {
      activateGame(keepPanelVisible: false)
    }
  }

  private func checkGamepadEventPermission() -> GamepadEventPermission {
    let targetTrusted: Bool?
    if #available(macOS 27.3, *) {
      let targetKey = kAXTrustedCheckOptionTargetBundleIdentifier as String
      targetTrusted = AXIsProcessTrustedWithOptions([targetKey: gameBundleID] as CFDictionary)
    } else {
      targetTrusted = nil
    }
    return GamepadEventPermission(
      axTrusted: AXIsProcessTrusted(),
      postEventAllowed: CGPreflightPostEventAccess(),
      targetTrusted: targetTrusted
    )
  }

  private func triggerGamepadPriceCheck() {
    guard let game = NSWorkspace.shared.frontmostApplication, isGame(game) else { return }
    let permission = checkGamepadEventPermission()
    guard permission.canPostEvents else {
      handleMissingAccessibility(permission)
      return
    }
    let methods = GamepadEventDelivery.plan(for: permission)
    PriceLog.write("gamepad L3 long press triggered (ax: \(permission.axTrusted), postEvent: \(permission.postEventAllowed), target: \(permission.targetTrusted.map(String.init) ?? "n/a"), pid: \(game.processIdentifier)), sending Control+C via \(methods.map(\.rawValue).joined(separator: " -> "))")
    pendingGamepadTrigger = Date()
    gamepadWantsAdvanced = false
    pendingCopy = nil
    hold = CopyHold()
    sendControlC(to: game.processIdentifier, methods: methods)
  }

  private func triggerGamepadAdvanced() {
    let inGameOrGamepadPanel = isGame(NSWorkspace.shared.frontmostApplication) || hasGamepadPanelFocus
    guard inGameOrGamepadPanel else { return }
    guard !model.needsAccessibility else { return }
    if pendingGamepadTrigger != nil {
      gamepadWantsAdvanced = true
      PriceLog.write("gamepad L3 sustained hold detected, waiting for copy")
      return
    }
    guard panel.isVisible else { return }
    let result = model.openAdvanced()
    PriceLog.write("gamepad L3 sustained hold detected, \(result)")
    if result == "opened", panelFromGamepad, !model.conditions.isEmpty, !gamepadEdit.isEditing {
      let action = gamepadEdit.enterImmediate(
        conditionCount: model.conditions.count,
        rightTriggerCurrentlyPressed: anyRightTriggerPressed()
      )
      executeGamepadAdvancedAction(action)
    }
  }

  private func handleMissingAccessibility(_ permission: GamepadEventPermission) {
    let shouldPrompt = !accessibilityPrompted
    accessibilityPrompted = true
    PriceLog.write("gamepad L3 long press needs accessibility (ax: \(permission.axTrusted), postEvent: \(permission.postEventAllowed), target: \(permission.targetTrusted.map(String.init) ?? "n/a"), prompt: \(shouldPrompt))")
    if shouldPrompt {
      if #available(macOS 27.3, *) {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let targetKey = kAXTrustedCheckOptionTargetBundleIdentifier as String
        _ = AXIsProcessTrustedWithOptions([
          promptKey: true,
          targetKey: gameBundleID,
        ] as CFDictionary)
      } else if !permission.postEventAllowed {
        _ = CGRequestPostEventAccess()
      } else if !permission.axTrusted {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
      }
    }
    model.reset()
    model.title = "需要「輔助使用」權限"
    if permission.likelyStaleEntry {
      model.status = "手把長按 L3 尚無法送出 ⌃ Control + C（系統可能仍留有舊版簽章紀錄）。\n請開啟「系統設定 → 輔助使用」，將舊的「PoE2 查價」按「−」移除，再點「顯示程式位置」把「PoE2 查價」拖進列表開啟，最後重開查價器。"
    } else {
      model.status = "手把長按 L3 需要「輔助使用」權限才能自動送出 ⌃ Control + C。\n請在「系統設定 → 隱私權與安全性 → 輔助使用」開啟「PoE2 查價」（或允許控制 Path of Exile 2），再重新開啟查價器。"
    }
    model.needsAccessibility = true
    present(fromGamepad: true)
  }

  private func sendControlC(to gamePid: pid_t, methods: [GamepadEventDelivery]) {
    guard !sendingSyntheticCopy else { return }
    sendingSyntheticCopy = true
    let baselineCount = NSPasteboard.general.changeCount
    Task { @MainActor in
      defer { sendingSyntheticCopy = false }
      for (index, method) in methods.enumerated() {
        if index > 0 {
          guard pendingGamepadTrigger != nil,
                NSPasteboard.general.changeCount == baselineCount,
                isGame(NSWorkspace.shared.frontmostApplication) else {
            return
          }
          PriceLog.write("gamepad L3 Control+C retrying via \(method.rawValue) (pid \(gamePid))")
        }
        guard let source = CGEventSource(stateID: .privateState),
              let ctrlDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Control), keyDown: true),
              let cDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let cUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false),
              let ctrlUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Control), keyDown: false) else {
          PriceLog.write("failed to create synthetic Control+C events")
          return
        }
        ctrlDown.flags.insert(.maskControl)
        cDown.flags.insert(.maskControl)
        cUp.flags.insert(.maskControl)
        ctrlUp.flags.remove(.maskControl)

        let post: (CGEvent) -> Void = { event in
          switch method {
          case .sessionTap: event.post(tap: .cgSessionEventTap)
          case .processPid: event.postToPid(gamePid)
          case .hidTap: event.post(tap: .cghidEventTap)
          }
        }
        post(ctrlDown)
        try? await Task.sleep(nanoseconds: 15_000_000)
        post(cDown)
        try? await Task.sleep(nanoseconds: 30_000_000)
        post(cUp)
        try? await Task.sleep(nanoseconds: 15_000_000)
        post(ctrlUp)

        if index + 1 < methods.count {
          for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if NSPasteboard.general.changeCount != baselineCount || pendingGamepadTrigger == nil {
              PriceLog.write("gamepad L3 Control+C succeeded via \(method.rawValue)")
              return
            }
          }
        }
      }
    }
  }

  // MARK: Price check

  /// Shows the price when the player copies an item with the game's own ⌃C.
  /// This needs no permission.
  private func watchClipboard(_ inGame: Bool, preserveGamepadHold: Bool = false) {
    if !inGame {
      clipboardTimer?.invalidate()
      clipboardTimer = nil
      pendingCopy = nil
      hold = CopyHold()
      if !preserveGamepadHold {
        pendingGamepadTrigger = nil
        gamepadWantsAdvanced = false
        if launchOptions.gamepadModeEnabled {
          gamepadHold.reset(currentlyPressed: anyL3Pressed())
        }
      }
      if let activity { ProcessInfo.processInfo.endActivity(activity) }
      activity = nil
    } else if clipboardTimer == nil {
      // Without this, macOS slows the timers of a background app and copies are noticed seconds late.
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for copied items")
      clipboardCount = NSPasteboard.general.changeCount
      lastTick = Date()
      if launchOptions.gamepadModeEnabled {
        gamepadHold.reset(currentlyPressed: anyL3Pressed())
      }
      let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.checkClipboard() }
      }
      timer.tolerance = 0.01
      RunLoop.main.add(timer, forMode: .common)
      clipboardTimer = timer
    }
  }

  private func checkClipboard() {
    let gap = -lastTick.timeIntervalSinceNow
    lastTick = Date()
    if gap > 0.5 { PriceLog.write("clipboard check was \(Int(gap * 1000)) ms late") }
    if launchOptions.gamepadModeEnabled {
      handleGamepadL3Change()
    }
    let pasteboard = NSPasteboard.general
    let count = pasteboard.changeCount
    if pendingGamepadTrigger != nil || sendingSyntheticCopy {
      pendingCopy = nil
      copyKeyDown = false
      if let trigger = pendingGamepadTrigger, !sendingSyntheticCopy, count == clipboardCount, Date().timeIntervalSince(trigger) > 1.1 {
        pendingGamepadTrigger = nil
        gamepadWantsAdvanced = false
        PriceLog.write("gamepad L3 long press, game copied nothing")
        model.reset()
        model.status = "遊戲沒有複製到物品。請先選取物品，再長按手把 L3。"
        present(fromGamepad: true)
      }
    } else {
      checkCopyKey(copied: count != clipboardCount)
    }
    if hold.isActive {
      if hold.update(keySample(), now: Date()) {
        PriceLog.write("Control+C long press detected, \(model.openAdvanced())")
      }
      if let report = hold.report { PriceLog.write(report) }
    }
    // The new text can arrive a moment after the count changes, so try again on the next tick.
    guard count != clipboardCount, let text = pasteboard.string(forType: .string) else { return }
    clipboardCount = count
    let now = Date()
    let fromGamepad = pendingGamepadTrigger.map { now.timeIntervalSince($0) <= 1.5 } ?? false
    let openAdvancedFromGamepad = fromGamepad && gamepadWantsAdvanced
    pendingGamepadTrigger = nil
    gamepadWantsAdvanced = false
    let item = model.dictionary.parse(text).flatMap { $0.fromGame ? $0 : nil }
    // Holding the keys can make the game copy the same item again.
    if item != nil, !panel.isKeyWindow {
      if fromGamepad {
        hold = CopyHold()
      } else {
        let repeated = hold.isRepeat(text, keys: keySample(), now: now)
        if let report = hold.report { PriceLog.write(report) }
        if repeated { return }
      }
    }
    log(text, item)
    guard let item else { return }
    Task { await display(item, at: NSEvent.mouseLocation, fromGamepad: fromGamepad, openAdvanced: openAdvancedFromGamepad, started: now) }
  }

  private func keySample() -> KeySample {
    let state = CGEventSourceStateID.combinedSessionState
    let control = CGEventSource.flagsState(state).contains(.maskControl)
      || CGEventSource.flagsState(.hidSystemState).contains(.maskControl)
    return KeySample(control: control, c: CGEventSource.keyState(state, key: CGKeyCode(kVK_ANSI_C)),
                     presses: CGEventSource.counterForEventType(state, eventType: .keyDown),
                     releases: CGEventSource.counterForEventType(state, eventType: .keyUp))
  }

  /// Says so when the copy shortcut was pressed but the game copied nothing.
  private func checkCopyKey(copied: Bool) {
    if copied { pendingCopy = nil }
    let flags = CGEventSource.flagsState(.combinedSessionState)
    let control = flags.contains(.maskControl)
    let down = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_ANSI_C))
      && (control || flags.contains(.maskCommand))
    if down, !copyKeyDown, !copied, !panel.isKeyWindow { pendingCopy = (Date(), control) }
    copyKeyDown = down
    guard let pending = pendingCopy, -pending.pressed.timeIntervalSinceNow > 0.7 else { return }
    pendingCopy = nil
    PriceLog.write("\(pending.control ? "Control" : "Command")+C pressed, game copied nothing")
    model.reset()
    model.status = pending.control
      ? "遊戲沒有複製到物品。請確認滑鼠停在物品上，再按一次 ⌃ Control + C。"
      : "遊戲沒有複製到物品。請改按 ⌃ Control + C（不是 ⌘ Command）。"
    present(at: NSEvent.mouseLocation)
  }

  private func display(_ item: ParsedItem, at mouse: NSPoint, fromGamepad: Bool = false, openAdvanced: Bool = false, started: Date) async {
    model.reset()
    let lookup = Task { await model.show(item, openAdvanced: openAdvanced, fromGamepad: fromGamepad) }
    await Task.yield()
    present(at: mouse, fromGamepad: fromGamepad)
    await lookup.value
    PriceLog.write("shown\(fromGamepad ? " (gamepad)" : "") after \(milliseconds(since: started)) ms, rows \(model.rows.count), price \(model.price ?? "-"), status \(model.status ?? "-")\(model.listNote.map { ", \($0)" } ?? "")\(model.rows.isEmpty ? "" : ", listings " + model.rows.map(\.left).joined(separator: " / "))")
  }

  private func milliseconds(since date: Date) -> Int { Int(-date.timeIntervalSinceNow * 1000) }

  private func log(_ text: String, _ item: ParsedItem?) {
    // Only item text is written. Anything else on the clipboard stays private.
    guard let item else {
      PriceLog.write("copied text is not an item")
      return
    }
    PriceLog.write("copied \(item.unique?.en ?? "-") / \(item.base?.en ?? "-"), class \(item.itemClass ?? "-"), modifiers \(item.stats.count)\n\(text)")
  }

  // MARK: Panel

  private func buildPanel() {
    panel = PricePanel(contentRect: NSRect(x: 0, y: 0, width: 350, height: 120),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isFloatingPanel = true
    panel.level = .statusBar
    panel.hidesOnDeactivate = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.delegate = self
    panel.onCancel = { [weak self] in
      guard let self else { return }
      let shouldActivate = GamepadFocusReturnPolicy.shouldActivateGame(
        appIsActive: NSApp.isActive,
        panelIsKey: self.panel.isKeyWindow,
        gameIsFrontmost: isGame(NSWorkspace.shared.frontmostApplication)
      ) && (self.gamepadEdit.isEditing || self.panelFromGamepad)
      self.hide()
      if shouldActivate { self.activateGame(keepPanelVisible: false) }
    }
    hosting = PriceHostingView(rootView: PriceView(
      model: model,
      close: { [weak self] in
        guard let self else { return }
        let shouldActivate = GamepadFocusReturnPolicy.shouldActivateGame(
          appIsActive: NSApp.isActive,
          panelIsKey: self.panel.isKeyWindow,
          gameIsFrontmost: isGame(NSWorkspace.shared.frontmostApplication)
        ) && (self.gamepadEdit.isEditing || self.panelFromGamepad)
        self.hide()
        if shouldActivate { self.activateGame(keepPanelVisible: false) }
      },
      layout: { [weak self] in DispatchQueue.main.async { self?.fitPanel() } },
      releaseFocus: { [weak self] in DispatchQueue.main.async { self?.releaseFocus() } }))
    panel.contentView = hosting
  }

  private func present(at mouse: NSPoint? = nil, fromGamepad: Bool = false) {
    panelFromGamepad = fromGamepad
    model.openedFromGamepad = fromGamepad
    if let mouse, !fromGamepad {
      anchor = NSPoint(x: mouse.x + 24, y: mouse.y + 40)
    }
    hosting.layoutSubtreeIfNeeded()
    fitPanel(place: true)
    if GamepadPanelFocusPolicy.shouldGrabFocusOnPresent(fromGamepad: fromGamepad, gamepadModeEnabled: launchOptions.gamepadModeEnabled) {
      grabGamepadPanelFocus()
    } else {
      panel.orderFrontRegardless()
    }
    updateEscape()
    scheduleHide()
  }

  private func gameScreen() -> NSScreen? {
    NSScreen.main ?? panel.screen ?? NSScreen.screens.first
  }

  private func fitPanel(place: Bool = false) {
    let size = hosting.fittingSize
    guard size.width > 0, size.height > 0 else { return }
    if place, panelFromGamepad {
      let screen = gameScreen() ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
      if let area = screen?.visibleFrame {
        let frame = GamepadPanelLayout.frame(for: size, in: area)
        anchor = NSPoint(x: frame.minX, y: frame.maxY)
        panel.setFrame(frame, display: true)
        return
      }
    }
    let top = place ? anchor : NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    var frame = NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height)
    let screen = (panelFromGamepad ? (gameScreen() ?? panel.screen) : NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) }) ?? panel.screen ?? NSScreen.main
    if let area = screen?.visibleFrame {
      if place, !panelFromGamepad, frame.maxX > area.maxX { frame.origin.x = anchor.x - 48 - size.width }
      frame.origin.x = min(max(frame.minX, area.minX + 8), area.maxX - size.width - 8)
      frame.origin.y = min(max(frame.minY, area.minY + 8), area.maxY - size.height - 8)
    }
    panel.setFrame(frame, display: true)
  }

  private func scheduleHide() {
    hideTimer?.invalidate()
    hideTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.panel.isVisible else { return }
        if self.panel.isKeyWindow || self.model.loading || self.model.showAdvanced || self.panel.frame.contains(NSEvent.mouseLocation) {
          self.scheduleHide()
        } else {
          self.hide()
        }
      }
    }
  }

  private func focusSearch() {
    panel.wantsKey = true
    panel.makeKeyAndOrderFront(nil)
    model.focusSearch += 1
    updateEscape()
  }

  /// Gives keyboard focus back to the game and leaves the panel on screen.
  private func releaseFocus() {
    panel.wantsKey = false
    guard panel.isKeyWindow else { return }
    panel.makeFirstResponder(nil)
    // A non-activating panel only lets go of focus when it is ordered out.
    panel.orderOut(nil)
    panel.orderFrontRegardless()
    updateEscape()
  }

  @objc private func openSearch() {
    model.reset()
    present(at: NSEvent.mouseLocation)
    focusSearch()
  }

  func hide() {
    hideTimer?.invalidate()
    stopGamepadHoldTimer()
    resetGamepadEditMode()
    panel.orderOut(nil)
    panel.wantsKey = false
    panelFromGamepad = false
    gamepadWantsAdvanced = false
    model.reset()
    syncFrontmostState(reason: "hide")
    let front = NSWorkspace.shared.frontmostApplication
    PriceLog.write("hide: front=\(front?.bundleIdentifier ?? "-") inGame=\(isGame(front)) appActive=\(NSApp.isActive) clipboardTimer=\(clipboardTimer != nil)")
  }

  func windowDidBecomeKey(_ notification: Notification) { updateEscape() }
  func windowDidResignKey(_ notification: Notification) {
    panel.wantsKey = false
    exitGamepadEditMode(returnToGame: false)
    updateEscape()
  }

  // MARK: Demo

  /// Renders the panel for a saved item text to a PNG, for checking the layout without the game.
  private func demo(input: String, output: String) async {
    let text = (try? String(contentsOfFile: input, encoding: .utf8)) ?? ""
    present(at: NSPoint(x: 300, y: 600))
    if let item = model.dictionary.parse(text) {
      await model.show(item)
    } else {
      model.query = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    try? await Task.sleep(nanoseconds: 700_000_000)
    fitPanel()
    hosting.layoutSubtreeIfNeeded()
    if let image = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
      hosting.cacheDisplay(in: hosting.bounds, to: image)
      try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
    }
    NSApp.terminate(nil)
  }
}

@main
struct PriceCheckMain {
  @MainActor static func main() {
    let app = NSApplication.shared
    let controller = PriceCheckController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    // Provides ⌘V, ⌘A and so on in the search field.
    let menu = NSMenu()
    let edit = NSMenuItem()
    edit.submenu = NSMenu(title: "編輯")
    edit.submenu?.addItem(withTitle: "剪下", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.submenu?.addItem(withTitle: "拷貝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.submenu?.addItem(withTitle: "貼上", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.submenu?.addItem(withTitle: "全選", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    menu.addItem(edit)
    app.mainMenu = menu
    withExtendedLifetime(controller) { app.run() }
  }
}
