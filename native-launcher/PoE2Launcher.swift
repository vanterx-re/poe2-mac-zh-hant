import AppKit
import SwiftUI

// Native window UI for PoE2 一鍵繁中 — no browser, no local HTTP server.
// Resolves tool root as the folder that contains this .app, then runs:
//   runtime/node apply.mjs --restore | --play

@main
struct PoE2LauncherApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

  var body: some Scene {
    WindowGroup {
      ContentView()
        .frame(minWidth: 480, idealWidth: 520, minHeight: 800, idealHeight: 860)
    }
    .windowStyle(.titleBar)
    .windowResizability(.contentSize)
    .defaultSize(width: 520, height: 860)
    .commands {
      CommandGroup(replacing: .newItem) {}
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    MainActor.assumeIsolated {
      ChineseInputHelper.shared.start()
      PriceCheckHelper.shared.start()
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    MainActor.assumeIsolated {
      !ChineseInputHelper.shared.enabled
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      return MainActor.assumeIsolated {
        !ChineseInputHelper.shared.reopenLauncher()
      }
    }
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    MainActor.assumeIsolated {
      ChineseInputHelper.shared.shutdown()
    }
    if let directory = LauncherUpdater.downloadDirectory {
      try? FileManager.default.removeItem(at: directory)
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    LauncherUpdater.installationInProgress ? .terminateCancel : .terminateNow
  }
}

enum LauncherAction: String {
  case restore
  case diagnose
  case play
  case playOptimized
  case playJapaneseFull
  case playJapaneseFullOptimized
  case playCustom
  case playJapaneseFullCustom

  var flag: String {
    arguments.joined(separator: " ")
  }

  var arguments: [String] {
    switch self {
    case .restore: return ["--restore"]
    case .diagnose: return ["--launcher"]
    case .play: return ["--play"]
    case .playOptimized: return ["--play", "--optimize-effects"]
    case .playJapaneseFull: return ["--play", "--mode", "japanese-slot"]
    case .playJapaneseFullOptimized: return ["--play", "--mode", "japanese-slot", "--optimize-effects"]
    case .playCustom: return ["--play"]
    case .playJapaneseFullCustom: return ["--play", "--mode", "japanese-slot"]
    }
  }

  var label: String {
    switch self {
    case .restore: return "還原原版（更新遊戲用）"
    case .diagnose: return "檢查遊戲檔案"
    case .play: return "蓋英文中文化（市集英文）"
    case .playOptimized: return "蓋英文中文化＋特效優化（市集英文）"
    case .playJapaneseFull: return "蓋日文全中文化（市集日文）"
    case .playJapaneseFullOptimized: return "蓋日文全中文化＋特效優化（市集日文）"
    case .playCustom: return "蓋英文中文化＋自訂特效優化（市集英文）"
    case .playJapaneseFullCustom: return "蓋日文全中文化＋自訂特效優化（市集日文）"
    }
  }
}

struct CustomEffectOption: Identifiable {
  let id: String
  let title: String
  let detail: String

  static let scene: [CustomEffectOption] = [
    .init(id: "delirium", title: "關閉譫妄迷霧", detail: "移除譫妄的迷霧、灰階畫面與灰燼，保留指示方向的效果。"),
    .init(id: "blood", title: "減少血跡噴濺", detail: "大幅減少擊中與死亡時的血跡噴濺。"),
    .init(id: "bloom", title: "關閉泛光（Bloom）", detail: "強制移除畫面中的泛光效果。"),
    .init(id: "environment", title: "關閉環境微粒與天氣", detail: "移除飄浮灰塵、雨雪、火焰與餘燼等環境效果。"),
    .init(id: "darkness", title: "關閉地城暗角與暗霧（Darkness）", detail: "移除畫面邊緣的暗角，以及遮蔽地城視野的霧。"),
  ]

  static let additional: [CustomEffectOption] = [
    .init(id: "cosmetics", title: "減少外觀特效", detail: "精簡外觀道具、技能外觀與裝備上的粒子效果。"),
    .init(id: "trails", title: "減少技能拖尾與裝飾模型", detail: "縮短技能拖尾，隱藏部分裝飾模型，保留主要技能形狀。"),
    .init(id: "hits", title: "減少命中閃光與碎屑", detail: "減少擊中時的閃光、火花與碎屑，保留少量命中效果。"),
    .init(id: "distortion", title: "關閉畫面扭曲與模糊", detail: "關閉畫面扭曲、景深模糊與放射狀模糊。"),
    .init(id: "league", title: "減少裂隙、深淵等玩法的環境裝飾", detail: "減少裂隙、深淵等玩法的背景粒子，保留範圍與危險提示。"),
    .init(id: "character", title: "減少角色增益與日常小效果", detail: "精簡增益、升級與水花效果，並關閉腳步粒子。"),
    .init(id: "moderate", title: "溫和減少技能裝飾粒子", detail: "適度減少煙霧、火花與碎屑，保留技能主體和範圍提示。"),
    .init(id: "decals", title: "減少玩家技能的地面痕跡", detail: "減少燒焦、刮痕等裝飾痕跡，保留怪物的攻擊提示。"),
    .init(id: "vegetation", title: "減少場景裝飾草地與小植物", detail: "隱藏部分不影響通行的草地、花朵與落葉。"),
    .init(id: "wind", title: "關閉玩家技能的風場效果", detail: "關閉玩家技能使周圍草地與裝飾物晃動的效果。"),
    .init(id: "lights", title: "減少場景裝飾火光的動態光源", detail: "移除小蠟燭的微弱光源，縮小火把、火盆等裝飾光源的範圍；保留角色與怪物攻擊的照明。"),
  ]

  static let scenePreset = scene + additional.filter { ["distortion", "league", "vegetation", "lights"].contains($0.id) }
  static let all = scene + additional
  static let allIDs = all.map(\.id) + ["basic", "skills"]
}

struct SavedCustomOptimization {
  let japanese: Bool
  let options: [String]

  static func load() -> SavedCustomOptimization? {
    let defaults = UserDefaults.standard
    guard let saved = defaults.string(forKey: "customOptimization.options") else { return nil }
    let values = Set(saved.split(separator: ",").map(String.init))
    let options = (CustomEffectOption.allIDs).filter { values.contains($0) }
    guard !options.isEmpty, !(values.contains("basic") && values.contains("skills")) else { return nil }
    return SavedCustomOptimization(
      japanese: defaults.bool(forKey: "customOptimization.japanese"),
      options: options
    )
  }

  func save() {
    UserDefaults.standard.set(options.joined(separator: ","), forKey: "customOptimization.options")
    UserDefaults.standard.set(japanese, forKey: "customOptimization.japanese")
  }

  var action: LauncherAction {
    japanese ? .playJapaneseFullCustom : .playCustom
  }
}

enum RunState: Equatable {
  case idle
  case running(String)
  case ok(String)
  case err(String)
}

struct LogLine: Identifiable, Equatable {
  let id = UUID()
  let text: String
  let isError: Bool
}

@MainActor
final class LauncherModel: ObservableObject {
  @Published var status: RunState = .idle
  @Published var lines: [LogLine] = []
  @Published private(set) var isRunning = false
  @Published var showingCustom = false
  @Published var savedCustom = SavedCustomOptimization.load()
  let game = GameInstallModel()

  func saveCustom(_ settings: SavedCustomOptimization) {
    settings.save()
    savedCustom = settings
  }

  func runSavedCustom() {
    guard !isRunning else { return }
    guard let settings = savedCustom else {
      showingCustom = true
      return
    }
    run(settings.action, customOptions: settings.options)
  }

  private var process: Process?
  private let maxLines = 400

  private var isTranslocated: Bool {
    Bundle.main.bundlePath.contains("/AppTranslocation/")
  }

  private func isToolRoot(_ dir: URL) -> Bool {
    let apply = dir.appendingPathComponent("apply.mjs")
    let node = dir.appendingPathComponent("runtime/node")
    return FileManager.default.fileExists(atPath: apply.path)
      && FileManager.default.fileExists(atPath: node.path)
  }

  private var rememberedToolRoot: URL? {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("PoE2ZhHantLauncher", isDirectory: true)
      .appendingPathComponent("tool-root.txt")
    guard let support,
          let text = try? String(contentsOf: support, encoding: .utf8) else { return nil }
    let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !path.isEmpty else { return nil }
    let url = URL(fileURLWithPath: path, isDirectory: true)
    return isToolRoot(url) ? url : nil
  }

  private func rememberToolRoot(_ root: URL) {
    guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
      return
    }
    let dir = base.appendingPathComponent("PoE2ZhHantLauncher", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("tool-root.txt")
    try? root.path.write(to: file, atomically: true, encoding: .utf8)
  }

  private func promptForToolRoot() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "請選擇含 apply.mjs 與 runtime/node 的工具資料夾（解壓後的完整資料夾）"
    panel.prompt = "選擇"
    guard panel.runModal() == .OK, let url = panel.url, isToolRoot(url) else { return nil }
    rememberToolRoot(url)
    return url
  }

  private var toolRoot: URL? {
    if let env = ProcessInfo.processInfo.environment["POE2_ZH_TOOL_ROOT"], !env.isEmpty {
      let candidate = URL(fileURLWithPath: env, isDirectory: true)
      if isToolRoot(candidate) { return candidate }
    }
    if let remembered = rememberedToolRoot {
      // An older copy remembered by another launcher cannot handle Steam.
      let parent = Bundle.main.bundleURL.deletingLastPathComponent()
      let marker = "lib/steam.mjs"
      if !FileManager.default.fileExists(atPath: remembered.appendingPathComponent(marker).path),
         Bundle.main.bundleURL.pathExtension == "app", isToolRoot(parent),
         FileManager.default.fileExists(atPath: parent.appendingPathComponent(marker).path) {
        return parent
      }
      return remembered
    }

    // Prefer: folder containing PoE2一鍵繁中啟動器.app (fails under App Translocation)
    let bundleURL = Bundle.main.bundleURL
    if bundleURL.pathExtension == "app" {
      let candidate = bundleURL.deletingLastPathComponent()
      if isToolRoot(candidate) { return candidate }
    }
    // Dev / swiftc without bundle: walk up from executable
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    var dir = exe.deletingLastPathComponent()
    for _ in 0..<8 {
      if isToolRoot(dir) { return dir }
      dir = dir.deletingLastPathComponent()
    }
    return nil
  }

  func rootForUpdate(prompt: Bool = false) -> URL? {
    if let env = ProcessInfo.processInfo.environment["POE2_ZH_TOOL_ROOT"], !env.isEmpty {
      let candidate = URL(fileURLWithPath: env, isDirectory: true)
      if isToolRoot(candidate) { return candidate }
    }
    let bundle = Bundle.main.bundleURL
    if bundle.pathExtension == "app" && !isTranslocated {
      let parent = bundle.deletingLastPathComponent()
      if isToolRoot(parent) { return parent }
    }
    if let root = toolRoot { return root }
    return prompt ? promptForToolRoot() : nil
  }

  func rememberUpdatedRoot(_ root: URL) {
    rememberToolRoot(root)
  }

  func setUpdateStatus(_ text: String) {
    isRunning = true
    status = .running(text)
  }

  func finishUpdateWithError() {
    isRunning = false
    status = .err("更新失敗")
  }

  func appendUpdateLog(_ text: String, error: Bool = false) {
    append(text, isError: error)
  }

  func clearQuarantine(at root: URL) {
    let names = [
      "啟動器.command",
      "檢查遊戲檔案.command",
      "runtime/node",
      "lib/ggpk-fileops",
      "PoE2一鍵繁中啟動器.app",
    ]
    for name in names {
      let path = root.appendingPathComponent(name).path
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
      task.arguments = ["-dr", "com.apple.quarantine", path]
      task.standardOutput = FileHandle.nullDevice
      task.standardError = FileHandle.nullDevice
      try? task.run()
      task.waitUntilExit()
    }
  }

  func ensureExecutable(_ url: URL) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/chmod")
    task.arguments = ["u+x", url.path]
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try? task.run()
    task.waitUntilExit()
  }

  func diagnoseOtherDirectory() {
    guard !isRunning, !LauncherUpdater.shared.isUpdating else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "請選擇含有 Content.ggpk 或 Bundles2 的遊戲資料夾"
    panel.prompt = "檢查"
    panel.directoryURL = URL(fileURLWithPath: "/Volumes", isDirectory: true)
    if panel.runModal() == .OK, let url = panel.url {
      run(.diagnose, diagnosticDirectory: url.path)
    }
  }

  func copyLog() {
    let text = lines.map(\.text).joined(separator: "\n")
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  func run(_ action: LauncherAction, customOptions: [String] = [], diagnosticDirectory: String? = nil) {
    guard !isRunning, !LauncherUpdater.shared.isUpdating else { return }
    let isCustom = action == .playCustom || action == .playJapaneseFullCustom
    if isCustom && customOptions.isEmpty { return }
    var target = diagnosticDirectory
    var editionArguments: [String] = []
    if target == nil {
      guard let install = game.require() else { return }
      if action == .diagnose {
        if !install.arguments.isEmpty { target = install.path }
      } else {
        editionArguments = install.arguments
      }
    }
    let arguments = action.arguments + (isCustom ? ["--custom-effects", customOptions.joined(separator: ",")] : [])
      + (action == .diagnose ? target.map { [$0] } ?? [] : editionArguments)

    var root = toolRoot
    if root == nil {
      if isTranslocated {
        lines = [
          LogLine(
            text: "偵測到 macOS App Translocation（從「下載項目」直接開 .app 時常見）。請改雙擊「啟動器.command」，或手動選擇工具資料夾。",
            isError: true
          ),
        ]
      } else {
        lines = [LogLine(text: "找不到工具資料夾（apply.mjs / runtime/node）。", isError: true)]
      }
      root = promptForToolRoot()
    }

    guard let root else {
      lines.append(LogLine(text: "未選擇有效工具資料夾。請使用完整 Release ZIP 解壓後的資料夾（需含 runtime/node）。", isError: true))
      status = .err("缺少工具檔案")
      return
    }
    rememberToolRoot(root)

    let nodeURL = root.appendingPathComponent("runtime/node")
    let applyURL = root.appendingPathComponent(action == .diagnose ? "檢查遊戲檔案.command" : "apply.mjs")
    let helperURL = root.appendingPathComponent("lib/ggpk-fileops")
    ensureExecutable(nodeURL)
    ensureExecutable(helperURL)
    ensureExecutable(Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/PoE2Launcher"))

    guard FileManager.default.fileExists(atPath: nodeURL.path),
          FileManager.default.fileExists(atPath: applyURL.path) else {
      lines = [
        LogLine(
          text: "缺少 runtime/node 或 \(applyURL.lastPathComponent)。GitHub「Source code」ZIP 不含執行檔；請改下載 Releases 的完整 PoE2-Mac-ZhHant.zip。",
          isError: true
        ),
      ]
      status = .err("缺少程式檔案")
      return
    }
    guard FileManager.default.isExecutableFile(atPath: nodeURL.path) else {
      lines = [LogLine(text: "runtime/node 沒有執行權限。請雙擊「啟動器.command」或在終端機對該檔執行 chmod u+x。", isError: true)]
      status = .err("沒有執行權限")
      return
    }

    clearQuarantine(at: root)

    lines = []
    isRunning = true
    status = .running(action.label)
    if action == .diagnose {
      append("—— 開始：\(action.label) ——", isError: false)
    } else {
      append("—— 開始：\(action.label)（apply.mjs \(arguments.joined(separator: " "))）——", isError: false)
    }

    let process = Process()
    if action == .diagnose {
      process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    } else {
      process.executableURL = nodeURL
    }
    process.arguments = [applyURL.path] + arguments
    process.currentDirectoryURL = root
    var env = ProcessInfo.processInfo.environment
    if action == .diagnose {
      env["POE2_DIAGNOSTIC_TOOL_ROOT"] = root.path
    }
    if env["LANG"] == nil || env["LANG"]?.isEmpty == true {
      env["LANG"] = "zh_TW.UTF-8"
    }
    process.environment = env

    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    process.standardInput = FileHandle.nullDevice

    let handle = pipe.fileHandleForReading
    handle.readabilityHandler = { [weak self] fileHandle in
      let data = fileHandle.availableData
      if data.isEmpty {
        fileHandle.readabilityHandler = nil
        return
      }
      guard let text = String(data: data, encoding: .utf8) else { return }
      Task { @MainActor in
        self?.ingestChunk(text)
      }
    }

    process.terminationHandler = { [weak self] proc in
      Task { @MainActor in
        self?.finish(action: action, exitCode: Int(proc.terminationStatus))
      }
    }

    self.process = process
    do {
      try process.run()
    } catch {
      handle.readabilityHandler = nil
      self.process = nil
      isRunning = false
      append("無法啟動：\(error.localizedDescription)", isError: true)
      status = .err("無法啟動")
    }
  }

  private var leftover = ""

  private func ingestChunk(_ text: String) {
    leftover += text
    let parts = leftover.split(separator: "\n", omittingEmptySubsequences: false)
    if let last = parts.last, !leftover.hasSuffix("\n") {
      leftover = String(last)
      for part in parts.dropLast() {
        let line = String(part).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        if !line.isEmpty { append(line, isError: false) }
      }
    } else {
      leftover = ""
      for part in parts {
        let line = String(part).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        if !line.isEmpty { append(line, isError: false) }
      }
    }
  }

  private func finish(action: LauncherAction, exitCode: Int) {
    if !leftover.isEmpty {
      append(leftover.trimmingCharacters(in: CharacterSet(charactersIn: "\r")), isError: exitCode != 0)
      leftover = ""
    }
    process = nil
    isRunning = false
    if exitCode == 0 {
      append("—— 完成：\(action.label) ——", isError: false)
      status = .ok("完成：\(action.label)")
    } else if action == .diagnose && exitCode == 2 {
      append("—— 檢查完成：發現有問題的檔案 ——", isError: true)
      status = .err("檢查完成：發現有問題的檔案")
    } else {
      append("—— 結束（代碼 \(exitCode)）：\(action.label) ——", isError: true)
      status = .err("失敗：\(action.label)（代碼 \(exitCode)）")
    }
  }

  private func append(_ text: String, isError: Bool) {
    let diagnosticError = text.hasPrefix("[有問題]") || text.hasPrefix("有問題的檔案：") || text.hasPrefix("檢查失敗：")
    lines.append(LogLine(text: text, isError: isError || diagnosticError))
    if lines.count > maxLines {
      lines.removeFirst(lines.count - maxLines)
    }
  }
}

struct ContentView: View {
  @StateObject private var model = LauncherModel()
  @ObservedObject private var updater = LauncherUpdater.shared

  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)
  private let inkSoft = Color(red: 0x2a / 255, green: 0x53 / 255, blue: 0x4a / 255)
  private let jade = Color(red: 0x1f / 255, green: 0x6b / 255, blue: 0x5a / 255)
  private let jadeBright = Color(red: 0x2a / 255, green: 0x8f / 255, blue: 0x76 / 255)
  private let brass = Color(red: 0xb8 / 255, green: 0x89 / 255, blue: 0x3d / 255)
  private let brassDeep = Color(red: 0x8f / 255, green: 0x6a / 255, blue: 0x2a / 255)
  private let mist = Color(red: 0xe8 / 255, green: 0xf0 / 255, blue: 0xea / 255)
  private let mistDeep = Color(red: 0xc5 / 255, green: 0xd6 / 255, blue: 0xcb / 255)
  private let danger = Color(red: 0x8a / 255, green: 0x4a / 255, blue: 0x3a / 255)

  var body: some View {
    ZStack {
      background
      VStack(spacing: 12) {
        brand
        GameInstallRow(game: model.game, disabled: model.isRunning || updater.isUpdating)
        actions
        if ChineseInputHelper.isAvailable {
          ChineseInputControls()
        }
        if PriceCheckHelper.shared.isAvailable {
          PriceCheckControls()
        }
        statusRow
        logPanel
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 20)
    }
    .overlay(alignment: .topTrailing) {
      updateButton
        .padding(.top, 16)
        .padding(.trailing, 16)
    }
    .overlay(alignment: .topLeading) {
      diagnosticButton
        .padding(.top, 16)
        .padding(.leading, 16)
    }
    .onAppear {
      updater.checkOnStartup(model)
      DispatchQueue.main.async {
        ChineseInputHelper.shared.rememberMainWindow()
        model.game.askOnFirstLaunch()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      if !model.isRunning { model.game.refresh() }
    }
    .sheet(isPresented: $model.showingCustom) {
      CustomOptimizationView(save: { settings in
        model.saveCustom(settings)
        model.showingCustom = false
      }, apply: { settings in
        model.saveCustom(settings)
        model.showingCustom = false
        model.run(settings.action, customOptions: settings.options)
      }, cancel: {
        model.showingCustom = false
      })
    }
  }

  private var background: some View {
    LinearGradient(
      colors: [
        Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255),
        mist,
        mistDeep,
      ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
    .ignoresSafeArea()
    .overlay {
      RadialGradient(
        colors: [jadeBright.opacity(0.18), .clear],
        center: .topLeading,
        startRadius: 20,
        endRadius: 420
      )
      .ignoresSafeArea()
    }
    .overlay {
      RadialGradient(
        colors: [brass.opacity(0.12), .clear],
        center: .topTrailing,
        startRadius: 10,
        endRadius: 360
      )
      .ignoresSafeArea()
    }
  }

  private var diagnosticButton: some View {
    let disabled = model.isRunning || updater.isUpdating
    return Button {
      let actions = DiagnosticMenuActions(model: model)
      let menu = NSMenu()
      let defaultItem = NSMenuItem(title: "檢查遊戲檔案", action: #selector(DiagnosticMenuActions.checkDefault), keyEquivalent: "")
      let otherItem = NSMenuItem(title: "檢查其他資料夾…", action: #selector(DiagnosticMenuActions.checkOther), keyEquivalent: "")
      defaultItem.target = actions
      otherItem.target = actions
      menu.addItem(defaultItem)
      menu.addItem(otherItem)
      defer { withExtendedLifetime(actions) {} }
      menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "checkmark.shield")
        Text("檢查遊戲檔案")
        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .semibold))
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(jade)
      .padding(.horizontal, 11)
      .padding(.vertical, 6)
      .background(Capsule().fill(Color.white.opacity(0.75)))
      .overlay(Capsule().stroke(jade.opacity(0.3), lineWidth: 1))
      .opacity(disabled ? 0.6 : 1)
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .help("檢查目前的遊戲檔與備份，或選擇其他遊戲資料夾")
  }

  private var updateButton: some View {
    let highlighted = updater.available != nil
    let disabled = model.isRunning || updater.phase != .idle
    return Button {
      updater.manualCheck(model)
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "arrow.triangle.2.circlepath")
        Text(updater.buttonTitle)
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(highlighted ? Color.white : jade)
      .padding(.horizontal, 11)
      .padding(.vertical, 6)
      .background(
        Capsule().fill(highlighted ? jade : Color.white.opacity(0.75))
      )
      .overlay(
        Capsule().stroke(jade.opacity(highlighted ? 0 : 0.3), lineWidth: 1)
      )
      .opacity(disabled ? 0.6 : 1)
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .help("檢查並安裝啟動器的新版本")
  }

  private var brand: some View {
    VStack(spacing: 10) {
      Circle()
        .fill(
          LinearGradient(colors: [jadeBright, jade], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .frame(width: 48, height: 48)
        .overlay(
          Circle().stroke(brass.opacity(0.55), lineWidth: 1.5)
        )
        .shadow(color: jade.opacity(0.28), radius: 10, y: 4)

      Text("PoE2 一鍵繁中")
        .font(.system(size: 34, weight: .bold, design: .serif))
        .foregroundStyle(ink)
        .multilineTextAlignment(.center)

      Text("mac os 專用")
        .font(.system(size: 12, weight: .semibold, design: .serif).italic())
        .tracking(3)
        .foregroundStyle(brassDeep)

    }
  }

  private func actionLabel(_ action: LauncherAction) -> some View {
    Text(action.label)
      .font(.system(size: 15, weight: .bold))
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 11)
  }

  private var actions: some View {
    VStack(spacing: 9) {
      Button {
        model.run(.restore)
      } label: {
        actionLabel(.restore)
      }
      .buttonStyle(RestoreButtonStyle(ink: ink, disabled: model.isRunning))
      .disabled(model.isRunning)

      Button {
        model.run(.play)
      } label: {
        actionLabel(.play)
      }
      .buttonStyle(PlayButtonStyle(brass: brass, brassDeep: brassDeep, disabled: model.isRunning))
      .disabled(model.isRunning)

      Button {
        model.run(.playOptimized)
      } label: {
        actionLabel(.playOptimized)
      }
      .buttonStyle(PlayButtonStyle(brass: brass, brassDeep: brassDeep, disabled: model.isRunning))
      .disabled(model.isRunning)
      .help("套用繁中，並減少部分技能的裝飾性粒子特效；保留主要技能與範圍提示。")

      Button {
        model.run(.playJapaneseFull)
      } label: {
        actionLabel(.playJapaneseFull)
      }
      .buttonStyle(PlayButtonStyle(brass: brass, brassDeep: brassDeep, disabled: model.isRunning))
      .disabled(model.isRunning)
      .help("將日文版替換為繁體中文，物品名稱也會顯示中文。")

      Button {
        model.run(.playJapaneseFullOptimized)
      } label: {
        actionLabel(.playJapaneseFullOptimized)
      }
      .buttonStyle(PlayButtonStyle(brass: brass, brassDeep: brassDeep, disabled: model.isRunning))
      .disabled(model.isRunning)
      .help("將日文版替換為繁體中文，物品名稱也會顯示中文，並減少部分技能的裝飾性粒子特效。")

      Button {
        model.showingCustom = true
      } label: {
        Text("自訂特效優化…")
          .font(.system(size: 15, weight: .bold))
          .lineLimit(1)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 11)
      }
      .buttonStyle(RestoreButtonStyle(ink: ink, disabled: model.isRunning))
      .disabled(model.isRunning)
      .help("選擇中文化方式，以及要關閉或減少的畫面特效。")

      Button {
        model.runSavedCustom()
      } label: {
        Text(savedCustomLabel)
          .font(.system(size: 15, weight: .bold))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 11)
      }
      .buttonStyle(PlayButtonStyle(brass: brass, brassDeep: brassDeep, disabled: model.isRunning))
      .disabled(model.isRunning)
      .help(savedCustomHelp)
    }
  }

  private var savedCustomLabel: String {
    guard let settings = model.savedCustom else { return "自訂中文化＋特效優化" }
    return settings.japanese
      ? "自訂中文化＋特效優化（市集日文）"
      : "自訂中文化＋特效優化（市集英文）"
  }

  private var savedCustomHelp: String {
    guard let settings = model.savedCustom else {
      return "先選擇並儲存自訂特效，之後可直接使用這個按鈕啟動遊戲。"
    }
    let names = settings.options.map { id -> String in
      if id == "basic" { return "基本技能特效優化" }
      if id == "skills" { return "技能粒子只保留主要輪廓" }
      return CustomEffectOption.all.first(where: { $0.id == id })?.title ?? id
    }
    return "使用已儲存的設定啟動遊戲：" + names.joined(separator: "、")
  }

  private var statusRow: some View {
    HStack(spacing: 8) {
      Circle()
        .fill(statusColor)
        .frame(width: 8, height: 8)
        .shadow(color: statusColor.opacity(0.45), radius: model.isRunning ? 4 : 0)
      Text(statusText)
        .font(.system(size: 13))
        .foregroundStyle(inkSoft)
    }
  }

  private var statusText: String {
    switch model.status {
    case .idle: return "就緒 — 請選擇一項操作"
    case .running(let label): return "執行中：\(label)"
    case .ok(let text): return text
    case .err(let text): return text
    }
  }

  private var statusColor: Color {
    switch model.status {
    case .idle: return mistDeep
    case .running: return brass
    case .ok: return jade
    case .err: return danger
    }
  }

  private var logPanel: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 14) {
        Text("執行日誌")
          .font(.system(size: 11, weight: .semibold))
          .tracking(1.5)
          .foregroundStyle(inkSoft)
        Spacer()
        Button {
          model.copyLog()
        } label: {
          Label("複製日誌", systemImage: "doc.on.doc")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(ink.opacity(0.3), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.lines.isEmpty)
        .opacity(model.lines.isEmpty ? 0.55 : 1)
      }

      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 3) {
            if model.lines.isEmpty {
              Text("尚未執行。日誌會顯示在這裡。")
                .foregroundStyle(inkSoft.opacity(0.7))
            }
            ForEach(model.lines) { line in
              Text(line.text)
                .foregroundStyle(line.isError ? danger : ink)
                .id(line.id)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .font(.system(size: 11, design: .monospaced))
          .textSelection(.enabled)
          .padding(12)
        }
        .frame(minHeight: 120, idealHeight: 180, maxHeight: 280)
        .background(ink.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(ink.opacity(0.12), lineWidth: 1)
        )
        .onChange(of: model.lines.count) { _ in
          if let last = model.lines.last {
            withAnimation(.easeOut(duration: 0.15)) {
              proxy.scrollTo(last.id, anchor: .bottom)
            }
          }
        }
      }
    }
  }

}

struct GameInstallRow: View {
  @ObservedObject var game: GameInstallModel
  let disabled: Bool

  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)
  private let jade = Color(red: 0x1f / 255, green: 0x6b / 255, blue: 0x5a / 255)
  private let danger = Color(red: 0x8a / 255, green: 0x4a / 255, blue: 0x3a / 255)

  private var text: String {
    if let current = game.current { return "目前版本：\(current.label)" }
    return game.installs.isEmpty ? "找不到 Path of Exile 2" : "請選擇遊戲版本"
  }

  private var missing: Bool { game.current == nil && game.installs.isEmpty }

  var body: some View {
    HStack(spacing: 8) {
      Text(text)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(missing ? danger : ink)
        .lineLimit(1)
        .help(game.current?.path ?? "")
      Button {
        game.refresh()
        if missing {
          game.pickFolder(missing: true)
        } else {
          GameInstallMenu(model: game).show()
        }
      } label: {
        HStack(spacing: 4) {
          Text(missing ? "選擇資料夾…" : game.current == nil ? "選擇" : "切換")
          if !missing {
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
          }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(jade)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.75)))
        .overlay(Capsule().stroke(jade.opacity(0.3), lineWidth: 1))
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .disabled(disabled)
      .opacity(disabled ? 0.6 : 1)
      .help("切換獨立版或 Steam 版，或選擇其他遊戲資料夾")
    }
  }
}

@MainActor
private final class DiagnosticMenuActions: NSObject {
  private let model: LauncherModel

  init(model: LauncherModel) {
    self.model = model
  }

  @objc func checkDefault() {
    DispatchQueue.main.async { [model] in
      model.run(.diagnose)
    }
  }

  @objc func checkOther() {
    DispatchQueue.main.async { [model] in
      model.diagnoseOtherDirectory()
    }
  }
}

struct RestoreButtonStyle: ButtonStyle {
  let ink: Color
  let disabled: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(ink)
      .background(
        RoundedRectangle(cornerRadius: 999, style: .continuous)
          .fill(Color.white.opacity(0.45))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 999, style: .continuous)
          .stroke(ink.opacity(0.12), lineWidth: 1)
      )
      .shadow(color: ink.opacity(0.1), radius: configuration.isPressed ? 4 : 12, y: 6)
      .opacity(disabled ? 0.45 : 1)
      .scaleEffect(configuration.isPressed && !disabled ? 0.98 : 1)
      .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
  }
}

struct PlayButtonStyle: ButtonStyle {
  let brass: Color
  let brassDeep: Color
  let disabled: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(Color(red: 1, green: 0.97, blue: 0.92))
      .background(
        RoundedRectangle(cornerRadius: 999, style: .continuous)
          .fill(
            LinearGradient(
              colors: [brassDeep, brass, Color(red: 0xd4 / 255, green: 0xa8 / 255, blue: 0x4f / 255)],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
      )
      .shadow(color: brassDeep.opacity(0.3), radius: configuration.isPressed ? 4 : 12, y: 6)
      .opacity(disabled ? 0.45 : 1)
      .scaleEffect(configuration.isPressed && !disabled ? 0.98 : 1)
      .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
  }
}

final class CustomOptimizationDraft: ObservableObject {
  @Published var selected: Set<String>
  @Published var useJapanese: Bool

  init() {
    let defaults = UserDefaults.standard
    let saved = defaults.string(forKey: "customOptimization.options")
      ?? "delirium,blood,bloom,environment,darkness,skills"
    let valid = Set(CustomEffectOption.allIDs)
    var values = Set(saved.split(separator: ",").map(String.init)).intersection(valid)
    if values.contains("basic") && values.contains("skills") { values.remove("basic") }
    selected = values
    useJapanese = defaults.bool(forKey: "customOptimization.japanese")
  }
}

struct CustomOptimizationView: View {
  let save: (SavedCustomOptimization) -> Void
  let apply: (SavedCustomOptimization) -> Void
  let cancel: () -> Void

  @StateObject private var draft = CustomOptimizationDraft()

  private var selected: Set<String> {
    get { draft.selected }
    nonmutating set { draft.selected = newValue }
  }

  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)

  private var orderedOptions: [String] {
    (CustomEffectOption.allIDs).filter { selected.contains($0) }
  }

  private func optionList(_ options: [CustomEffectOption]) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      ForEach(options) { option in
        Toggle(isOn: Binding(
          get: { selected.contains(option.id) },
          set: { enabled in
            if enabled { selected.insert(option.id) }
            else { selected.remove(option.id) }
          }
        )) {
          VStack(alignment: .leading, spacing: 2) {
            Text(option.title).font(.system(size: 14, weight: .semibold))
              .fixedSize(horizontal: false, vertical: true)
            Text(option.detail).font(.system(size: 12)).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .toggleStyle(.checkbox)
      }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }

  private var skillMode: Binding<String> {
    Binding(
      get: {
        if selected.contains("skills") { return "skills" }
        if selected.contains("basic") { return "basic" }
        return "none"
      },
      set: { value in
        selected.remove("skills")
        selected.remove("basic")
        if value != "none" { selected.insert(value) }
      }
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("自訂特效優化")
        .font(.system(size: 24, weight: .bold, design: .serif))
        .foregroundStyle(ink)

      Picker("中文化方式", selection: $draft.useJapanese) {
        Text("蓋英文中文化（市集英文）").tag(false)
        Text("蓋日文全中文化（市集日文）").tag(true)
      }
      .pickerStyle(.menu)

      HStack(spacing: 8) {
        Button("全部優化") {
          selected = Set(CustomEffectOption.all.map(\.id) + ["skills"])
        }
        Button("建議優化") {
          selected = Set(CustomEffectOption.scenePreset.map(\.id) + ["basic"])
        }
        Button("只優化場景") {
          selected = Set(CustomEffectOption.scenePreset.map(\.id))
        }
        Button("基本優化") {
          selected = ["basic"]
        }
        Button("全部取消") {
          selected = []
        }
      }

      Divider()

      HStack(alignment: .top, spacing: 24) {
        optionList(Array(CustomEffectOption.all.prefix(8)))
        optionList(Array(CustomEffectOption.all.dropFirst(8)))
      }

      Divider()

      VStack(alignment: .leading, spacing: 6) {
        Picker("技能粒子", selection: skillMode) {
          Text("保留原樣").tag("none")
          Text("基本優化").tag("basic")
          Text("只保留主要輪廓").tag("skills")
        }
        .pickerStyle(.segmented)
        Text("精簡技能粒子時，會保留主要技能形狀、範圍提示，以及怪物共用的技能特效。")
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      Text("套用時會從原始遊戲檔重新建立所選設定。要恢復全部原始畫面，可使用「還原原版（更新遊戲用）」。")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      HStack {
        if selected.isEmpty {
          Text("請至少選擇一項優化。")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("取消", action: cancel)
          .keyboardShortcut(.cancelAction)
        Button("儲存設定") {
          save(SavedCustomOptimization(japanese: draft.useJapanese, options: orderedOptions))
        }
        .disabled(selected.isEmpty)
        Button("套用並啟動遊戲") {
          apply(SavedCustomOptimization(japanese: draft.useJapanese, options: orderedOptions))
        }
        .keyboardShortcut(.defaultAction)
        .disabled(selected.isEmpty)
      }
    }
    .padding(24)
    .frame(width: 760)
    .background(Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255))
    .preferredColorScheme(.light)
  }
}
