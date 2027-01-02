import AppKit
import Foundation

struct GameInstall: Equatable {
  enum Edition: String {
    case standalone
    case steam

    var label: String { self == .steam ? "Steam 版" : "官網版" }
  }

  let edition: Edition
  let path: String

  var label: String { edition.label }

  /// The default standalone install keeps the original command line.
  var arguments: [String] {
    if edition == .standalone && path == GameInstallFinder.defaultStandalone {
      return []
    }
    return ["--edition", edition.rawValue, "--game-dir", path]
  }
}

enum GameInstallFinder {
  static let steamAppID = "2694490"

  static var home = FileManager.default.homeDirectoryForCurrentUser.path

  static var defaultStandalone: String { home + "/Library/Application Support/Path of Exile 2" }

  private static func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: path)
  }

  private static func resolved(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().path
  }

  /// Values of `"key" "value"` pairs in a Steam VDF file.
  static func vdfValues(_ key: String, in text: String) -> [String] {
    let pattern = "\"\(key)\"\\s+\"((?:[^\"\\\\]|\\\\.)*)\""
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
    let ns = text as NSString
    return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
      ns.substring(with: $0.range(at: 1))
        .replacingOccurrences(of: "\\\"", with: "\"")
        .replacingOccurrences(of: "\\\\", with: "\\")
    }
  }

  private static func read(_ path: String) -> String? {
    try? String(contentsOfFile: path, encoding: .utf8)
  }

  static func steamLibraries() -> [String] {
    let root = home + "/Library/Application Support/Steam"
    var libraries = [root]
    for file in [root + "/steamapps/libraryfolders.vdf", root + "/config/libraryfolders.vdf"] {
      guard let text = read(file) else { continue }
      // Current format uses "path"; the legacy format maps numbers to paths.
      libraries += (vdfValues("path", in: text) + vdfValues("[0-9]+", in: text)).filter { $0.hasPrefix("/") }
    }
    var seen = Set<String>()
    return libraries.filter { seen.insert(resolved($0)).inserted }
  }

  /// The folder named by the Steam manifest of a steamapps directory.
  private static func manifestInstall(steamapps: String) -> String? {
    guard let text = read(steamapps + "/appmanifest_\(steamAppID).acf") else { return nil }
    let folder = vdfValues("installdir", in: text).first ?? "Path of Exile 2"
    guard !folder.isEmpty, !folder.contains("/"), folder != ".", folder != ".." else { return nil }
    return steamapps + "/common/" + folder
  }

  private static func hasStandalone(_ dir: String) -> Bool {
    exists(dir + "/Path of Exile 2.app/Contents/Info.plist") && exists(dir + "/Content.ggpk")
  }

  private static func hasSteam(_ dir: String) -> Bool {
    exists(dir + "/PathOfExileClient.app/Contents/Info.plist") && exists(dir + "/Bundles2/_.index.bin")
  }

  static func detect() -> [GameInstall] {
    var found: [GameInstall] = []
    // Keep recognising a damaged default install so the original error messages still appear.
    let standalone = defaultStandalone
    if exists(standalone + "/Path of Exile 2.app") || exists(standalone + "/Content.ggpk") {
      found.append(GameInstall(edition: .standalone, path: standalone))
    }
    var seen = Set<String>()
    for library in steamLibraries() {
      let steamapps = library + "/steamapps"
      var dir: String?
      if let listed = manifestInstall(steamapps: steamapps), exists(listed) {
        // Also listed while Steam is still downloading; apply.mjs explains that.
        dir = listed
      } else if hasSteam(steamapps + "/common/Path of Exile 2") {
        dir = steamapps + "/common/Path of Exile 2"
      }
      if let dir, seen.insert(resolved(dir)).inserted {
        found.append(GameInstall(edition: .steam, path: dir))
      }
    }
    return found
  }

  /// Validates a folder the user picked. Picking the .app or Bundles2 inside it also works.
  static func inspect(_ picked: String) -> GameInstall? {
    var dir = (picked as NSString).standardizingPath
    let name = (dir as NSString).lastPathComponent
    if ["Path of Exile 2.app", "PathOfExileClient.app", "Bundles2"].contains(name) {
      dir = (dir as NSString).deletingLastPathComponent
    }
    if hasStandalone(dir) {
      let isDefault = resolved(dir) == resolved(defaultStandalone)
      return GameInstall(edition: .standalone, path: isDefault ? defaultStandalone : dir)
    }
    if hasSteam(dir) { return GameInstall(edition: .steam, path: dir) }
    return nil
  }

  enum Decision: Equatable {
    case selected(GameInstall)
    case ask
    case none
  }

  static func decide(found: [GameInstall], remembered: GameInstall?) -> Decision {
    if let remembered {
      if let match = found.first(where: { $0.edition == remembered.edition && resolved($0.path) == resolved(remembered.path) }) {
        return .selected(match)
      }
      if let custom = inspect(remembered.path), custom.edition == remembered.edition {
        return .selected(custom)
      }
    }
    switch found.count {
    case 0: return .none
    case 1: return .selected(found[0])
    default: return .ask
    }
  }

  static func defaultSteamAppPath(home: String = GameInstallFinder.home) -> String {
    home + "/Library/Application Support/Steam/steamapps/common/Path of Exile 2/PathOfExileClient.app"
  }

  static func defaultStandaloneAppPath(home: String = GameInstallFinder.home) -> String {
    home + "/Library/Application Support/Path of Exile 2/Path of Exile 2.app"
  }

  static let applicationsStandaloneAppPath = "/Applications/Path of Exile 2.app"

  /// Resolves the exact Path of Exile 2 `.app` path(s) to show in the gamepad Accessibility setup guide.
  static func resolveGamepadGamePaths(
    installs: [GameInstall],
    current: GameInstall?,
    home: String = GameInstallFinder.home,
    fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
  ) -> GamepadGamePathResolution {
    let defaultSteamApp = defaultSteamAppPath(home: home)
    let defaultStandaloneApp = defaultStandaloneAppPath(home: home)

    let steamInstall = (current?.edition == .steam ? current : nil)
      ?? installs.first(where: { $0.edition == .steam })
    let standaloneInstall = (current?.edition == .standalone ? current : nil)
      ?? installs.first(where: { $0.edition == .standalone })

    let steamCandidate: (path: String, exists: Bool)? = {
      if let steamInstall {
        let app = steamInstall.path + "/PathOfExileClient.app"
        return (app, fileExists(app))
      }
      if fileExists(defaultSteamApp) {
        return (defaultSteamApp, true)
      }
      return nil
    }()

    let standaloneCandidate: (path: String, exists: Bool, note: String?)? = {
      let hasApplicationsApp = fileExists(applicationsStandaloneAppPath)
      if let standaloneInstall {
        let installApp = standaloneInstall.path + "/Path of Exile 2.app"
        if fileExists(installApp) {
          let note = hasApplicationsApp && installApp != applicationsStandaloneAppPath
            ? "以本啟動器開啟官網版時，實際執行的是上方主程式；若曾直接從 /Applications 開啟，系統也可能會列出 /Applications/Path of Exile 2.app。"
            : nil
          return (installApp, true, note)
        }
        if hasApplicationsApp {
          return (applicationsStandaloneAppPath, true, nil)
        }
        return (installApp, false, nil)
      }
      if fileExists(defaultStandaloneApp) {
        let note = hasApplicationsApp
          ? "以本啟動器開啟官網版時，實際執行的是上方主程式；若曾直接從 /Applications 開啟，系統也可能會列出 /Applications/Path of Exile 2.app。"
          : nil
        return (defaultStandaloneApp, true, note)
      }
      if hasApplicationsApp {
        return (applicationsStandaloneAppPath, true, nil)
      }
      return nil
    }()

    let steamNote = "請務必選擇 Steam 資料夾內的 PathOfExileClient.app，不要選 Steam.app 或 /Applications/Path of Exile 2.app。"

    switch (steamCandidate, standaloneCandidate) {
    case let (steam?, nil):
      let entry = GameAppPathEntry(
        edition: .steam,
        appPath: steam.path,
        exists: steam.exists,
        isPrimary: true,
        alternatePathNote: steamNote
      )
      return GamepadGamePathResolution(summary: .steamOnly, entries: [entry])

    case let (nil, standalone?):
      let entry = GameAppPathEntry(
        edition: .standalone,
        appPath: standalone.path,
        exists: standalone.exists,
        isPrimary: true,
        alternatePathNote: standalone.note
      )
      return GamepadGamePathResolution(summary: .standaloneOnly, entries: [entry])

    case let (steam?, standalone?):
      let primary = current?.edition
      let steamEntry = GameAppPathEntry(
        edition: .steam,
        appPath: steam.path,
        exists: steam.exists,
        isPrimary: primary == .steam,
        alternatePathNote: steamNote
      )
      let standaloneEntry = GameAppPathEntry(
        edition: .standalone,
        appPath: standalone.path,
        exists: standalone.exists,
        isPrimary: primary == .standalone,
        alternatePathNote: standalone.note
      )
      let ordered = primary == .standalone ? [standaloneEntry, steamEntry] : [steamEntry, standaloneEntry]
      return GamepadGamePathResolution(summary: .both(primary: primary), entries: ordered)

    case (nil, nil):
      let steamDefault = GameAppPathEntry(
        edition: .steam,
        appPath: defaultSteamApp,
        exists: false,
        isPrimary: false,
        alternatePathNote: steamNote
      )
      let standaloneDefault = GameAppPathEntry(
        edition: .standalone,
        appPath: defaultStandaloneApp,
        exists: false,
        isPrimary: false,
        alternatePathNote: "官網版也可能位於 /Applications/Path of Exile 2.app。"
      )
      return GamepadGamePathResolution(summary: .neither, entries: [steamDefault, standaloneDefault])
    }
  }
}

struct GameAppPathEntry: Equatable, Identifiable {
  let edition: GameInstall.Edition
  let appPath: String
  let exists: Bool
  let isPrimary: Bool
  let alternatePathNote: String?

  var id: String { "\(edition.rawValue):\(appPath)" }
  var editionTitle: String { edition == .steam ? "Steam 版" : "官網版（獨立版）" }
}

struct GamepadGamePathResolution: Equatable {
  enum DetectionSummary: Equatable {
    case steamOnly
    case standaloneOnly
    case both(primary: GameInstall.Edition?)
    case neither
  }

  let summary: DetectionSummary
  let entries: [GameAppPathEntry]

  var primaryEntry: GameAppPathEntry? {
    entries.first(where: \.isPrimary) ?? entries.first
  }

  var headline: String {
    switch summary {
    case .steamOnly:
      return "偵測到 Steam 版"
    case .standaloneOnly:
      return "偵測到官網版（獨立版）"
    case .both(let primary):
      if let primary {
        return "同時偵測到 Steam 版與官網版（目前版本：\(primary.label)）"
      }
      return "同時偵測到 Steam 版與官網版"
    case .neither:
      return "尚未偵測到 Path of Exile 2（顯示標準預設路徑）"
    }
  }
}

@MainActor
final class GameInstallModel: ObservableObject {
  private static let editionKey = "gameInstall.edition"
  private static let pathKey = "gameInstall.path"

  @Published private(set) var installs: [GameInstall] = []
  @Published private(set) var current: GameInstall?
  private let defaults: UserDefaults
  private var asked = false
  private var prompting = false

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    refresh()
  }

  private var remembered: GameInstall? {
    guard let raw = defaults.string(forKey: Self.editionKey),
          let edition = GameInstall.Edition(rawValue: raw),
          let path = defaults.string(forKey: Self.pathKey) else { return nil }
    return GameInstall(edition: edition, path: path)
  }

  func refresh() {
    guard !prompting else { return }
    let found = GameInstallFinder.detect()
    if found != installs { installs = found }
    var next: GameInstall?
    if case .selected(let install) = GameInstallFinder.decide(found: found, remembered: remembered) {
      next = install
    }
    if next != current { current = next }
  }

  func select(_ install: GameInstall) {
    defaults.set(install.edition.rawValue, forKey: Self.editionKey)
    defaults.set(install.path, forKey: Self.pathKey)
    current = install
  }

  func title(for install: GameInstall) -> String {
    let duplicates = installs.filter { $0.edition == install.edition }.count > 1
    return duplicates ? "\(install.label)（\(install.path)）" : install.label
  }

  /// Asks once per launch when several installs exist and none was chosen.
  func askOnFirstLaunch() {
    guard !asked, current == nil, installs.count > 1 else { return }
    asked = true
    _ = choose()
  }

  /// Returns the install to use, asking the user when needed.
  func require() -> GameInstall? {
    refresh()
    if let current { return current }
    return installs.isEmpty ? pickFolder(missing: true) : choose()
  }

  private func choose() -> GameInstall? {
    prompting = true
    defer { prompting = false }
    let alert = NSAlert()
    alert.messageText = "要使用哪一個版本的 Path of Exile 2？"
    alert.informativeText = "這台 Mac 找到多個安裝。選擇後會記住，之後可以隨時按「切換」更改。"
    for install in installs { alert.addButton(withTitle: title(for: install)) }
    alert.addButton(withTitle: "稍後再選")
    let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    guard installs.indices.contains(index) else { return nil }
    select(installs[index])
    return installs[index]
  }

  @discardableResult
  func pickFolder(missing: Bool = false) -> GameInstall? {
    prompting = true
    defer { prompting = false }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "選擇"
    panel.message = (missing ? "找不到 Path of Exile 2。" : "")
      + "請選擇遊戲資料夾：官網版內有 Content.ggpk，Steam 版內有 Bundles2。"
    while panel.runModal() == .OK, let url = panel.url {
      if let install = GameInstallFinder.inspect(url.path) {
        select(install)
        return install
      }
      let alert = NSAlert()
      alert.messageText = "這個資料夾不是可用的 PoE 2 遊戲資料夾"
      alert.informativeText = "官網版需要「Path of Exile 2.app」和「Content.ggpk」。\nSteam 版需要「PathOfExileClient.app」和「Bundles2/_.index.bin」。"
      alert.addButton(withTitle: "重新選擇")
      alert.addButton(withTitle: "取消")
      if alert.runModal() != .alertFirstButtonReturn { break }
    }
    return nil
  }
}

@MainActor
final class GameInstallMenu: NSObject {
  private let model: GameInstallModel
  private let items: [GameInstall]

  init(model: GameInstallModel) {
    self.model = model
    self.items = model.installs
  }

  func show() {
    let menu = NSMenu()
    for (index, install) in items.enumerated() {
      let item = NSMenuItem(title: model.title(for: install), action: #selector(pick(_:)), keyEquivalent: "")
      item.target = self
      item.tag = index
      item.toolTip = install.path
      item.state = install == model.current ? .on : .off
      menu.addItem(item)
    }
    if let current = model.current, !items.contains(current) {
      let item = NSMenuItem(title: "\(current.label)（\(current.path)）", action: nil, keyEquivalent: "")
      item.state = .on
      menu.addItem(item)
    }
    if !menu.items.isEmpty { menu.addItem(.separator()) }
    let other = NSMenuItem(title: "選擇其他資料夾…", action: #selector(pickOther), keyEquivalent: "")
    other.target = self
    menu.addItem(other)
    let again = NSMenuItem(title: "重新偵測", action: #selector(redetect), keyEquivalent: "")
    again.target = self
    menu.addItem(again)
    withExtendedLifetime(self) {
      _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
  }

  @objc private func pick(_ sender: NSMenuItem) {
    model.select(items[sender.tag])
  }

  @objc private func pickOther() {
    DispatchQueue.main.async { [model] in model.pickFolder() }
  }

  @objc private func redetect() {
    DispatchQueue.main.async { [model] in model.refresh() }
  }
}
