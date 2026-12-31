import AppKit
import Carbon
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
  @Published var page: URL?
  @Published var query = ""
  @Published var focusSearch = 0
  @Published var conditions: [TradeQuery.Condition] = []
  @Published var showAdvanced = false
  private var wantsAdvanced = false
  private let slackPreference = SlackPreference()
  @Published private(set) var allowSlack = SlackPreference().allowed
  func toggleSlack() {
    allowSlack.toggle()
    slackPreference.allowed = allowSlack
  }
  private(set) var slack = 0
  private var searched: (item: ParsedItem, looseness: Int)?

  let dictionary: ItemDictionary
  let client = PriceClient()
  private var generation = 0

  init(dictionary: ItemDictionary) { self.dictionary = dictionary }

  func reset() {
    generation += 1
    title = ""; subtitle = ""; price = nil; equivalent = nil; priceNote = nil; change = nil
    listTitle = nil; listNote = nil; rows = []; status = nil; loading = false; page = nil; query = ""
    conditions = []; showAdvanced = false; wantsAdvanced = false; searched = nil; slack = 0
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
  }

  func edit(_ id: String, _ text: String) {
    guard let index = conditions.firstIndex(where: { $0.id == id }) else { return }
    conditions[index].edit(text)
  }

  /// Runs one search with the conditions the player picked.
  func searchSelected() async {
    guard !loading, let searched,
          let search = TradeQuery.custom(searched.item, conditions: conditions, looseness: searched.looseness, slack: allowSlack ? slack : 0) else { return }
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

  func show(_ item: ParsedItem) async {
    reset()
    let current = generation
    let name = item.unique ?? item.base
    title = item.unique?.zh ?? (item.rarity == .rare ? item.title : item.base?.zh ?? item.title)
    subtitle = [item.unique?.en, item.base?.en].compactMap { $0 }.joined(separator: " · ")
    guard name != nil || !item.stats.isEmpty else {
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
    if let unique = item.unique {
      let known = dictionary.uniqueBases[unique.en] ?? []
      let base = item.base?.en ?? (known.count == 1 ? known[0] : nil)
      reference = await client.quote(unique: unique.en, base: base, corrupted: item.corrupted)
      guard current == generation else { return }
      if let reference { apply(reference, rates: rates) }
      query = TradeQuery.named(unique.en, base: base)
      listTitle = "目前上架最低價"
    } else if item.rarity == .unique, let base = item.base {
      let quotes = await client.uniqueQuotes(base: base.en)
      let chinese = Dictionary(dictionary.names.filter(\.isUnique).map { ($0.en, $0.zh) }, uniquingKeysWith: { a, _ in a })
      let found = quotes.prefix(8).enumerated().map { index, entry in
        Row(id: "\(index)", left: chinese[entry.name] ?? entry.name, right: format(divine: entry.quote.divine, rates: rates))
      }
      guard current == generation else { return }
      listTitle = "未鑑定，這個基底可能是"
      rows = found
      if found.isEmpty { status = "找不到使用這個基底的傳奇物品價格。" }
    } else if item.unidentified, item.rarity == .rare || item.rarity == .magic, let search = TradeQuery.unidentified(item) {
      query = search
      listTitle = "未鑑定同款最低價" + (item.unidentifiedTier.map { "（階級 \($0) 以上）" } ?? "")
    } else if item.rarity == .rare || (item.rarity == .magic && (!item.stats.isEmpty || item.isWaystone)) || (item.isWaystone && item.fromGame) {
      if let similar = TradeQuery.similar(item, allowSlack: allowSlack) {
        query = similar.query
        isSimilar = true
        automatic = similar
        listTitle = item.isWaystone ? "類似換界石最低價" : "類似裝備最低價"
        listNote = similar.summary
      } else if item.isWaystone, let base = item.base {
        query = TradeQuery.named(nil, base: base.en)
        listTitle = "同名物品最低價"
      } else {
        status = "讀不到可搜尋的詞綴。稀有裝備的價格由詞綴決定，無法只用名稱查價。"
      }
    } else if let base = item.base {
      if let quote = await client.quote(currency: base.en) {
        guard current == generation else { return }
        apply(quote, rates: rates, own: base.en)
      } else {
        query = TradeQuery.named(nil, base: base.en)
        let gem = item.itemClass == "Skill Gems" || item.itemClass == "Support Gems"
        listTitle = gem ? "同名寶石最低價（不分等級）" : "同名物品最低價"
      }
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
      showAdvanced = wantsAdvanced
      if showAdvanced { PriceLog.write("advanced section opened after lookup") }
    }
    if let automatic {
      searched = (item, automatic.looseness)
      conditions = automatic.conditions
      slack = automatic.slack
      showAdvanced = wantsAdvanced && !conditions.isEmpty
      if showAdvanced { PriceLog.write("advanced section opened after lookup") }
    }
    if price == nil, rows.isEmpty, status == nil, problems.isEmpty { status = "查不到這個物品的價格。" }
    if !problems.isEmpty { status = problems.joined(separator: "\n") }
    loading = false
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
          .help("關閉（Esc）")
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
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(gold.opacity(0.35)))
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
    if model.page != nil || !model.conditions.isEmpty {
      HStack(spacing: 8) {
        if let page = model.page {
          control("在瀏覽器開啟官方市集") { NSWorkspace.shared.open(page) }
        }
        if !model.conditions.isEmpty {
          Spacer()
          control(model.showAdvanced ? "收合進階" : "進階", icon: model.showAdvanced ? "chevron.up" : "chevron.down") {
            if model.showAdvanced { releaseFocus() }
            model.showAdvanced.toggle()
          }
        }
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
        HStack {
          Text("勾選搜尋條件，點數值可修改").font(.system(size: 12, weight: .medium))
          Spacer()
          Text("需用滑鼠操作").font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
        // Leave room for the results above so the panel fits on the screen.
        let room = min(230, max(110, (NSScreen.main?.visibleFrame.height ?? 800) - 480))
        if CGFloat(model.conditions.count) * 25 > room {
          ScrollView { conditionList.padding(.trailing, 8) }.frame(height: room)
        } else {
          conditionList
        }
        if model.slack > 0 {
          Button { model.toggleSlack() } label: {
            HStack(spacing: 7) {
              checkbox(model.allowSlack)
              Text("允許少符合 \(model.slack) 項詞綴").foregroundStyle(.secondary)
              Spacer()
            }
            .font(.system(size: 12))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusable(false)
        }
        HStack(spacing: 8) {
          control("用所選 \(count) 項條件搜尋", prominent: true, action: submit)
            .disabled(blocked)
            .opacity(blocked ? 0.45 : 1)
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
      ForEach(model.conditions) { condition in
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
    buildPanel()
    buildMenu()
    installHandler()

    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    frontAppChanged()
    PriceLog.write("started, key state access \(CGPreflightListenEventAccess())")
    if CommandLine.arguments.contains("--from-launcher") {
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
    watchClipboard(isGame(NSWorkspace.shared.frontmostApplication))
    updateEscape()
  }

  private func updateEscape() {
    let wanted = panel.isVisible && !panel.isKeyWindow && isGame(NSWorkspace.shared.frontmostApplication)
    if wanted, escapeKey == nil { escapeKey = register(kVK_Escape, 0, id: 2) }
    if !wanted { release(&escapeKey) }
  }

  // MARK: Price check

  /// Shows the price when the player copies an item with the game's own ⌃C.
  /// This needs no permission.
  private func watchClipboard(_ inGame: Bool) {
    if !inGame {
      clipboardTimer?.invalidate()
      clipboardTimer = nil
      pendingCopy = nil
      hold = CopyHold()
      if let activity { ProcessInfo.processInfo.endActivity(activity) }
      activity = nil
    } else if clipboardTimer == nil {
      // Without this, macOS slows the timers of a background app and copies are noticed seconds late.
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for copied items")
      clipboardCount = NSPasteboard.general.changeCount
      lastTick = Date()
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
    let pasteboard = NSPasteboard.general
    let count = pasteboard.changeCount
    checkCopyKey(copied: count != clipboardCount)
    if hold.isActive {
      if hold.update(keySample(), now: Date()) {
        PriceLog.write("Control+C long press detected, \(model.openAdvanced())")
      }
      if let report = hold.report { PriceLog.write(report) }
    }
    // The new text can arrive a moment after the count changes, so try again on the next tick.
    guard count != clipboardCount, let text = pasteboard.string(forType: .string) else { return }
    clipboardCount = count
    let item = model.dictionary.parse(text).flatMap { $0.fromGame ? $0 : nil }
    // Holding the keys can make the game copy the same item again.
    if item != nil, !panel.isKeyWindow {
      let repeated = hold.isRepeat(text, keys: keySample(), now: Date())
      if let report = hold.report { PriceLog.write(report) }
      if repeated { return }
    }
    log(text, item)
    guard let item else { return }
    Task { await display(item, at: NSEvent.mouseLocation, started: Date()) }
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

  private func display(_ item: ParsedItem, at mouse: NSPoint, started: Date) async {
    model.reset()
    let lookup = Task { await model.show(item) }
    await Task.yield()
    present(at: mouse)
    await lookup.value
    PriceLog.write("shown after \(milliseconds(since: started)) ms, rows \(model.rows.count), price \(model.price ?? "-"), status \(model.status ?? "-")\(model.listNote.map { ", \($0)" } ?? "")\(model.rows.isEmpty ? "" : ", listings " + model.rows.map(\.left).joined(separator: " / "))")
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
    panel.onCancel = { [weak self] in self?.hide() }
    hosting = PriceHostingView(rootView: PriceView(
      model: model,
      close: { [weak self] in self?.hide() },
      layout: { [weak self] in DispatchQueue.main.async { self?.fitPanel() } },
      releaseFocus: { [weak self] in DispatchQueue.main.async { self?.releaseFocus() } }))
    panel.contentView = hosting
  }

  private func present(at mouse: NSPoint) {
    anchor = NSPoint(x: mouse.x + 24, y: mouse.y + 40)
    hosting.layoutSubtreeIfNeeded()
    fitPanel(place: true)
    panel.orderFrontRegardless()
    updateEscape()
    scheduleHide()
  }

  private func fitPanel(place: Bool = false) {
    let size = hosting.fittingSize
    guard size.width > 0, size.height > 0 else { return }
    let top = place ? anchor : NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    var frame = NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height)
    let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? panel.screen ?? NSScreen.main
    if let area = screen?.visibleFrame {
      if place, frame.maxX > area.maxX { frame.origin.x = anchor.x - 48 - size.width }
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
    guard panel.isKeyWindow else { return }
    panel.makeFirstResponder(nil)
    panel.wantsKey = false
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
    panel.orderOut(nil)
    panel.wantsKey = false
    model.reset()
    updateEscape()
  }

  func windowDidBecomeKey(_ notification: Notification) { updateEscape() }
  func windowDidResignKey(_ notification: Notification) { panel.wantsKey = false; updateEscape() }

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
