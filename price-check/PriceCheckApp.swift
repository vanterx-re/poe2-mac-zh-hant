import AppKit
import ApplicationServices
import Carbon
import SwiftUI

private let gameBundleID = "com.GGG.PathOfExile2"
private let launcherBundleID = "local.poe2.zh-hant.launcher"

private func isGame(_ app: NSRunningApplication?) -> Bool {
  guard let app, !app.isTerminated else { return false }
  return app.bundleIdentifier == gameBundleID || app.executableURL?.lastPathComponent == "Path of Exile 2"
}

@MainActor
private func canSendKeys() -> Bool {
  if #available(macOS 27.3, *) {
    let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
    return AXIsProcessTrustedWithOptions([key: gameBundleID] as CFDictionary)
  }
  return AXIsProcessTrusted()
}

struct HotKeyChoice {
  let id: String, label: String, key: Int, modifiers: Int
  static let all = [
    // Option switches the game to advanced item descriptions, so the default avoids it.
    // Command is also the copy modifier, so there is no need to wait for it to be released.
    HotKeyChoice(id: "command-d", label: "⌘ Command + D", key: kVK_ANSI_D, modifiers: cmdKey),
    HotKeyChoice(id: "command-e", label: "⌘ Command + E", key: kVK_ANSI_E, modifiers: cmdKey),
    HotKeyChoice(id: "option-d", label: "⌥ Option + D", key: kVK_ANSI_D, modifiers: optionKey),
  ]
  static var current: HotKeyChoice {
    let saved = UserDefaults.standard.string(forKey: "hotKey")
    return all.first { $0.id == saved } ?? all[0]
  }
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
    let right: String
  }

  @Published var title = ""
  @Published var subtitle = ""
  @Published var price: String?
  @Published var equivalent: String?
  @Published var priceNote: String?
  @Published var change: Double?
  @Published var listTitle: String?
  @Published var rows: [Row] = []
  @Published var status: String?
  @Published var loading = false
  @Published var needsPermission = false
  @Published var page: URL?
  @Published var query = ""
  @Published var focusSearch = 0

  let dictionary: ItemDictionary
  let client = PriceClient()
  private var generation = 0

  init(dictionary: ItemDictionary) { self.dictionary = dictionary }

  func reset() {
    generation += 1
    title = ""; subtitle = ""; price = nil; equivalent = nil; priceNote = nil; change = nil
    listTitle = nil; rows = []; status = nil; loading = false; page = nil; query = ""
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

    var query: [String: Any]?
    if let unique = item.unique {
      let known = dictionary.uniqueBases[unique.en] ?? []
      let base = item.base?.en ?? (known.count == 1 ? known[0] : nil)
      if let quote = await client.quote(unique: unique.en, base: base, corrupted: item.corrupted) {
        await apply(quote)
      }
      query = TradeQuery.named(unique.en, base: base)
      listTitle = "目前上架最低價"
    } else if item.rarity == .unique, let base = item.base {
      let quotes = await client.uniqueQuotes(base: base.en)
      let chinese = Dictionary(dictionary.names.filter(\.isUnique).map { ($0.en, $0.zh) }, uniquingKeysWith: { a, _ in a })
      var found: [Row] = []
      for (index, entry) in quotes.prefix(8).enumerated() {
        found.append(Row(id: "\(index)", left: chinese[entry.name] ?? entry.name,
                         right: await format(divine: entry.quote.divine)))
      }
      guard current == generation else { return }
      listTitle = "未鑑定，這個基底可能是"
      rows = found
      if found.isEmpty { status = "找不到使用這個基底的傳奇物品價格。" }
    } else if item.unidentified, item.rarity == .rare || item.rarity == .magic, let search = TradeQuery.unidentified(item) {
      query = search
      listTitle = "未鑑定同款最低價" + (item.unidentifiedTier.map { "（階級 \($0) 以上）" } ?? "")
    } else if item.rarity == .rare || (item.rarity == .magic && !item.stats.isEmpty) {
      if let similar = TradeQuery.similar(item) {
        query = similar.query
        listTitle = "類似裝備最低價（\(item.stats.count) 條詞綴中至少 \(similar.required) 條達八成）"
      } else {
        status = "讀不到可搜尋的詞綴。稀有裝備的價格由詞綴決定，無法只用名稱查價。"
      }
    } else if let base = item.base {
      if let quote = await client.quote(currency: base.en) {
        await apply(quote, isDivine: base.en == "Divine Orb")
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
        if result.listings.isEmpty, !item.unidentified, let wider = TradeQuery.similar(item, relaxed: true) {
          result = try await client.trade(wider.query)
          guard current == generation else { return }
          listTitle = "類似裝備最低價（\(item.stats.count) 條詞綴中至少 \(wider.required) 條達八成）"
        }
        guard current == generation else { return }
        page = result.page
        rows = result.listings.prefix(6).map { listing in
          Row(id: listing.id, left: "\(number(listing.amount)) \(currencyName(listing.currency))", right: age(listing.indexed))
        }
        if rows.isEmpty { status = "目前沒有可直接購買的上架物品。" }
        else { priceNote = priceNote ?? "共 \(result.total >= 10000 ? "10000+" : "\(result.total)") 件上架" }
      } catch is CancellationError {
      } catch {
        guard current == generation else { return }
        listTitle = nil
        problems.append(error.localizedDescription)
      }
    }
    if price == nil, rows.isEmpty, status == nil, problems.isEmpty { status = "查不到這個物品的價格。" }
    if !problems.isEmpty { status = problems.joined(separator: "\n") }
    loading = false
  }

  private func apply(_ quote: Quote, isDivine: Bool = false) async {
    guard let value = quote.divine else { return }
    let exalted = await client.exaltedPerDivine
    if isDivine, let exalted {
      price = "\(number(exalted)) 崇高石"
      let chaos = await client.chaosPerDivine
      equivalent = chaos.map { "≈ \(number($0)) 混沌石" }
    } else {
      price = await format(divine: value)
      equivalent = value >= 1 ? exalted.map { "≈ \(number(value * $0)) 崇高石" } : nil
    }
    change = quote.change
    priceNote = ["poe.ninja 參考價", quote.count.map { "\($0) 件上架" }].compactMap { $0 }.joined(separator: " · ")
  }

  private func format(divine value: Double?) async -> String {
    guard let value else { return "—" }
    if value >= 1 { return "\(number(value)) 神聖石" }
    if let rate = await client.exaltedPerDivine {
      return "\(number(value * rate)) 崇高石"
    }
    return "\(number(value)) 神聖石"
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
  let permission: () -> Void
  let layout: () -> Void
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
      Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
      ForEach(model.rows) { row in
        HStack {
          Text(row.left).monospacedDigit()
          Spacer()
          Text(row.right).font(.system(size: 11)).foregroundStyle(.secondary)
        }
      }
    }
    if model.loading {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("查價中…").foregroundStyle(.secondary)
      }
    }
    if let status = model.status {
      Text(status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    if model.needsPermission {
      Button("設定權限…", action: permission)
    }
    if let page = model.page {
      Button("在瀏覽器開啟官方市集") { NSWorkspace.shared.open(page) }
        .controlSize(.small)
    }
  }
}

private final class PricePanel: NSPanel {
  var onCancel: (() -> Void)?
  override var canBecomeKey: Bool { true }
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
  private var priceKey: EventHotKeyRef?
  private var escapeKey: EventHotKeyRef?
  private var busy = false
  private var hideTimer: Timer?
  private var leagues: [String] = []
  private var anchor = NSPoint.zero
  private var clipboardTimer: Timer?
  private var clipboardCount = 0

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
    PriceLog.write("started, permission \(canSendKeys())")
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
    let hint = NSMenuItem(title: "遊戲中指著物品按 ⌘ Command + C", action: nil, keyEquivalent: "")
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

    let keys = NSMenuItem(title: "備用快捷鍵", action: nil, keyEquivalent: "")
    let keyMenu = NSMenu()
    for choice in HotKeyChoice.all {
      let entry = item(choice.label, #selector(chooseHotKey(_:)))
      entry.representedObject = choice.id
      entry.state = choice.id == HotKeyChoice.current.id ? .on : .off
      keyMenu.addItem(entry)
    }
    keys.submenu = keyMenu
    menu.addItem(keys)
    if !canSendKeys() { menu.addItem(item("設定權限…", #selector(showPermissionGuide))) }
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
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
      var id = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
      let pressed = id.id
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          if pressed == 1 { PriceCheckController.shared?.checkHoveredItem() }
          else { PriceCheckController.shared?.hide() }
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

  /// The shortcuts exist only while the game is in front, so other apps keep them.
  @objc private func frontAppChanged() {
    let inGame = isGame(NSWorkspace.shared.frontmostApplication)
    if inGame, priceKey == nil {
      let choice = HotKeyChoice.current
      priceKey = register(choice.key, choice.modifiers, id: 1)
      statusItem.button?.title = priceKey == nil ? "價!" : "價"
      statusItem.button?.toolTip = priceKey == nil ? "快捷鍵 \(choice.label) 已被其他程式使用，請換一組" : "PoE2 查價"
    } else if !inGame {
      release(&priceKey)
    }
    watchClipboard(inGame)
    updateEscape()
  }

  private func updateEscape() {
    let wanted = panel.isVisible && !panel.isKeyWindow && isGame(NSWorkspace.shared.frontmostApplication)
    if wanted, escapeKey == nil { escapeKey = register(kVK_Escape, 0, id: 2) }
    if !wanted { release(&escapeKey) }
  }

  @objc private func chooseHotKey(_ sender: NSMenuItem) {
    UserDefaults.standard.set(sender.representedObject as? String, forKey: "hotKey")
    release(&priceKey)
    frontAppChanged()
  }

  // MARK: Price check

  /// Shows the price when the player copies an item with the game's own ⌘C.
  /// This needs no permission and does not depend on the game accepting simulated keys.
  private func watchClipboard(_ inGame: Bool) {
    if !inGame {
      clipboardTimer?.invalidate()
      clipboardTimer = nil
    } else if clipboardTimer == nil {
      clipboardCount = NSPasteboard.general.changeCount
      clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.checkClipboard() }
      }
    }
  }

  private func checkClipboard() {
    let count = NSPasteboard.general.changeCount
    guard !busy, count != clipboardCount else { return }
    clipboardCount = count
    guard let text = NSPasteboard.general.string(forType: .string),
          let item = model.dictionary.parse(text), item.fromGame else { return }
    log(text, item, source: "clipboard", started: Date())
    Task { await display(item, at: NSEvent.mouseLocation, started: Date()) }
  }

  private func display(_ item: ParsedItem, at mouse: NSPoint, started: Date) async {
    model.reset()
    model.needsPermission = false
    let lookup = Task { await model.show(item) }
    await Task.yield()
    present(at: mouse)
    await lookup.value
    PriceLog.write("shown after \(milliseconds(since: started)) ms, rows \(model.rows.count), price \(model.price ?? "-"), status \(model.status ?? "-")")
  }

  private func checkHoveredItem() {
    guard !busy, let game = NSWorkspace.shared.frontmostApplication, isGame(game) else { return }
    busy = true
    let mouse = NSEvent.mouseLocation
    let started = Date()
    let wasVisible = panel.isVisible
    let allowed = canSendKeys()
    Task {
      // The game ignores keys while the search field has the keyboard.
      if panel.isKeyWindow {
        hide()
        try? await Task.sleep(nanoseconds: 150_000_000)
      }
      let text = allowed ? await copyItem(from: game) : nil
      clipboardCount = NSPasteboard.general.changeCount
      busy = false
      let item = text.flatMap { model.dictionary.parse($0) }
      log(text, item, source: "hotkey, permission \(allowed)", started: started)
      if let item {
        await display(item, at: mouse, started: started)
        return
      }
      if wasVisible {
        hide()
        return
      }
      model.reset()
      model.needsPermission = !allowed
      model.status = allowed
        ? "遊戲沒有回應。請把滑鼠停在物品上，直接按 ⌘ Command + C。"
        : "請把滑鼠停在物品上，直接按 ⌘ Command + C。若要使用 \(HotKeyChoice.current.label)，需要先設定權限。"
      present(at: mouse)
    }
  }

  private func milliseconds(since date: Date) -> Int { Int(-date.timeIntervalSinceNow * 1000) }

  private func log(_ text: String?, _ item: ParsedItem?, source: String, started: Date) {
    var line = "\(source): read \(milliseconds(since: started)) ms, copy key \(UserDefaults.standard.string(forKey: "copyKey") ?? "unknown")"
    if let item {
      line += ", item \(item.unique?.en ?? "-") / \(item.base?.en ?? "-"), class \(item.itemClass ?? "-"), modifiers \(item.stats.count)"
      // Item text is only logged when it was recognised, so other clipboard contents are never written.
      if let text { line += "\n\(text)" }
    } else {
      line += text == nil ? ", nothing copied" : ", copied text is not an item"
    }
    PriceLog.write(line)
  }

  /// Asks the game to copy the hovered item, then puts the user's own clipboard text back.
  private func copyItem(from game: NSRunningApplication) async -> String? {
    let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
    func held() -> CGEventFlags { CGEventSource.flagsState(.combinedSessionState).intersection(modifiers) }
    let known = UserDefaults.standard.string(forKey: "copyKey")
    // The native client uses Command. Control covers setups that keep the Windows shortcut.
    let attempts = known.map { [$0, $0] } ?? ["command", "control"]
    let pasteboard = NSPasteboard.general
    let previous = pasteboard.string(forType: .string)
    for name in attempts {
      let flag: CGEventFlags = name == "control" ? .maskControl : .maskCommand
      for _ in 0..<100 where !held().subtracting(flag).isEmpty {
        try? await Task.sleep(nanoseconds: 10_000_000)
      }
      let before = pasteboard.changeCount
      guard await sendCopy(name == "control" ? kVK_Control : kVK_Command, flag, pressModifier: !held().contains(flag), to: game) else { return nil }
      for _ in 0..<40 {
        if pasteboard.changeCount != before, let text = pasteboard.string(forType: .string) {
          UserDefaults.standard.set(name, forKey: "copyKey")
          if let previous, previous != text {
            pasteboard.clearContents()
            pasteboard.setString(previous, forType: .string)
          }
          return text
        }
        try? await Task.sleep(nanoseconds: 10_000_000)
      }
    }
    return nil
  }

  private func sendCopy(_ modifier: Int, _ flag: CGEventFlags, pressModifier: Bool, to game: NSRunningApplication) async -> Bool {
    let source = CGEventSource(stateID: .privateState)
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier,
          let modifierDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(modifier), keyDown: true),
          let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false),
          let modifierUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(modifier), keyDown: false) else {
      return false
    }
    for event in [modifierDown, down, up] { event.flags = flag }
    modifierUp.flags = []
    // App-specific permission only allows events sent directly to the approved game.
    let direct = !CGPreflightPostEventAccess()
    func send(_ event: CGEvent) {
      if direct { event.postToPid(game.processIdentifier) } else { event.post(tap: .cghidEventTap) }
    }
    if pressModifier { send(modifierDown) }
    send(down)
    try? await Task.sleep(nanoseconds: 60_000_000)
    send(up)
    if pressModifier { send(modifierUp) }
    return true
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
    hosting = NSHostingView(rootView: PriceView(
      model: model,
      close: { [weak self] in self?.hide() },
      permission: { [weak self] in self?.showPermissionGuide() },
      layout: { [weak self] in DispatchQueue.main.async { self?.fitPanel() } }))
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
        if self.panel.isKeyWindow || self.model.loading || self.panel.frame.contains(NSEvent.mouseLocation) {
          self.scheduleHide()
        } else {
          self.hide()
        }
      }
    }
  }

  private func focusSearch() {
    panel.makeKeyAndOrderFront(nil)
    model.focusSearch += 1
    updateEscape()
  }

  @objc private func openSearch() {
    model.reset()
    model.needsPermission = false
    present(at: NSEvent.mouseLocation)
    focusSearch()
  }

  func hide() {
    hideTimer?.invalidate()
    panel.orderOut(nil)
    model.reset()
    updateEscape()
  }

  func windowDidBecomeKey(_ notification: Notification) { updateEscape() }
  func windowDidResignKey(_ notification: Notification) { updateEscape() }

  // MARK: Permission

  @objc private func showPermissionGuide() {
    hide()
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    if #available(macOS 27.3, *) {
      alert.messageText = "自動讀取物品需要控制 Path of Exile 2 的權限"
      alert.informativeText = "請在「系統設定 → 隱私權與安全性 → 覆蓋系統與App防護」中允許「PoE2 查價」。\n\n選擇「選擇App」，只加入 Path of Exile 2，並設為「總是」。\n\n這個權限只用來在你按下快捷鍵時，對遊戲送出「複製物品」。"
    } else {
      alert.messageText = "自動讀取物品需要「輔助使用」權限"
      alert.informativeText = "請在「系統設定 → 隱私權與安全性 → 輔助使用」中允許「PoE2 查價」。\n\n這個權限只用來在你按下快捷鍵時，對遊戲送出「複製物品」。"
    }
    alert.addButton(withTitle: "開啟系統設定")
    alert.addButton(withTitle: "稍後")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
    if #available(macOS 27.3, *) {
      options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = gameBundleID
    }
    _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
      NSWorkspace.shared.open(url)
    }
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
