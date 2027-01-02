import AppKit
import SwiftUI

/// Starts and stops the price checker bundled in Contents/Helpers.
/// It is a separate menu bar app because only that kind of app can reliably float over a full-screen game.
@MainActor
final class PriceCheckHelper: ObservableObject {
  static let shared = PriceCheckHelper()
  private static let bundleID = "local.poe2.zh-hant.launcher.pricecheck"
  private static let enabledKey = "priceCheck.enabled"
  private static let gamepadModeKey = "priceCheck.gamepadModeEnabled"

  @Published private(set) var enabled = UserDefaults.standard.bool(forKey: PriceCheckHelper.enabledKey)
  @Published private(set) var gamepadModeEnabled = UserDefaults.standard.bool(forKey: PriceCheckHelper.gamepadModeKey)
  @Published var showingGamepadGuide = false
  @Published private(set) var errorMessage: String?
  private var operation = 0
  private var exitWatcher: DispatchSourceProcess?

  var appURL: URL {
    Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/PoE2 查價.app", isDirectory: true)
  }

  /// Resolves past macOS App Translocation so Finder reveals the real `PoE2 查價.app` on disk.
  var resolvedAppURL: URL {
    let bundle = Bundle.main.bundleURL
    let base = bundle.path.contains("/AppTranslocation/")
      ? (AppTranslocation.originalURL(of: bundle) ?? bundle)
      : bundle
    let candidate = base.appendingPathComponent("Contents/Helpers/PoE2 查價.app", isDirectory: true)
    return FileManager.default.fileExists(atPath: candidate.path) ? candidate : appURL
  }

  var isAvailable: Bool { FileManager.default.fileExists(atPath: appURL.path) }

  static func launchArguments(gamepadModeEnabled: Bool) -> [String] {
    ["--from-launcher", gamepadModeEnabled ? "--gamepad-mode" : "--no-gamepad"]
  }

  func start() {
    guard isAvailable else { return }
    // Restart a running copy so it matches this launcher after an update.
    if enabled { apply(true) }
  }

  func setEnabled(_ value: Bool) {
    save(value)
    apply(value)
  }

  func setGamepadModeEnabled(_ value: Bool) {
    saveGamepadMode(value)
    if value {
      if !enabled {
        save(true)
      }
      apply(true)
    } else if enabled {
      apply(true)
    }
  }

  private func save(_ value: Bool) {
    enabled = value
    UserDefaults.standard.set(value, forKey: Self.enabledKey)
  }

  private func saveGamepadMode(_ value: Bool) {
    gamepadModeEnabled = value
    UserDefaults.standard.set(value, forKey: Self.gamepadModeKey)
  }

  /// Clears the checkbox when the price checker is closed from its own menu.
  /// NSWorkspace sends no termination notification for menu bar apps, so watch the process.
  private func watch(_ pid: pid_t) {
    let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
    source.setEventHandler {
      MainActor.assumeIsolated {
        PriceCheckHelper.shared.stopWatching()
        PriceCheckHelper.shared.save(false)
      }
    }
    exitWatcher = source
    source.resume()
  }

  private func stopWatching() {
    exitWatcher?.cancel()
    exitWatcher = nil
  }

  private func apply(_ value: Bool) {
    errorMessage = nil
    operation += 1
    let current = operation
    let arguments = Self.launchArguments(gamepadModeEnabled: gamepadModeEnabled)
    stopWatching()
    Task {
      await stopRunningCopies()
      guard operation == current else { return }
      if value {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = arguments
        do {
          let app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
          guard operation == current else { return }
          watch(app.processIdentifier)
        } catch {
          guard operation == current else { return }
          save(false)
          errorMessage = "無法開啟查價：\(error.localizedDescription)"
        }
      }
    }
  }

  private func stopRunningCopies() async {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
    for app in running { app.terminate() }
    for _ in 0..<20 where running.contains(where: { !$0.isTerminated }) {
      try? await Task.sleep(nanoseconds: 100_000_000)
    }
    for app in running where !app.isTerminated { app.forceTerminate() }
    for _ in 0..<10 where running.contains(where: { !$0.isTerminated }) {
      try? await Task.sleep(nanoseconds: 100_000_000)
    }
  }
}

struct PriceCheckControls: View {
  @ObservedObject private var helper = PriceCheckHelper.shared
  @ObservedObject var game: GameInstallModel

  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)
  private let jade = Color(red: 0x1f / 255, green: 0x6b / 255, blue: 0x5a / 255)
  private let brass = Color(red: 0xb8 / 255, green: 0x89 / 255, blue: 0x3d / 255)
  private let brassDeep = Color(red: 0x8f / 255, green: 0x6a / 255, blue: 0x2a / 255)

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Toggle(isOn: Binding(get: { helper.enabled }, set: { helper.setEnabled($0) })) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("開啟遊戲內查價")
              .font(.system(size: 14, weight: .semibold))
            Text("測試中")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(jade)
              .padding(.horizontal, 7)
              .padding(.vertical, 1)
              .background(Capsule().fill(jade.opacity(0.12)))
          }
          .fixedSize()
          Text("滑鼠停在物品上按 ⌃ Control + C，旁邊會顯示價格。")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
          if let error = helper.errorMessage {
            Text(error)
              .font(.system(size: 12))
              .foregroundStyle(Color(red: 0x8a / 255, green: 0x4a / 255, blue: 0x3a / 255))
          }
        }
        .padding(.leading, 4)
      }
      .toggleStyle(.checkbox)

      Divider()
        .opacity(0.55)

      HStack(alignment: .top, spacing: 8) {
        Toggle(isOn: Binding(
          get: { helper.gamepadModeEnabled },
          set: { enabled in
            helper.setGamepadModeEnabled(enabled)
            if enabled {
              game.refresh()
              helper.showingGamepadGuide = true
            }
          }
        )) {
          VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text("開啟遊戲查價手把模式")
                .font(.system(size: 14, weight: .semibold))
              Text("需輔助使用權限")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(brassDeep)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(Capsule().fill(brass.opacity(0.15)))
            }
            .fixedSize()
            Text("長按手把 L3 查價與進階篩選，推右搖桿／按 R3 編輯條件，左搖桿回遊戲。")
              .font(.system(size: 12))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.leading, 4)
        }
        .toggleStyle(.checkbox)

        Spacer(minLength: 4)

        if helper.gamepadModeEnabled {
          Button {
            game.refresh()
            helper.showingGamepadGuide = true
          } label: {
            Text("權限與設定說明")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(jade)
              .padding(.horizontal, 9)
              .padding(.vertical, 4)
              .background(Capsule().fill(Color.white.opacity(0.85)))
              .overlay(Capsule().stroke(jade.opacity(0.35), lineWidth: 1))
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .help("檢視輔助使用權限設定方式與 Path of Exile 2 主程式路徑")
        }
      }
    }
    .foregroundStyle(ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255)))
    .environment(\.colorScheme, .light)
    .sheet(isPresented: $helper.showingGamepadGuide) {
      GamepadPriceCheckGuideView(
        resolution: GameInstallFinder.resolveGamepadGamePaths(installs: game.installs, current: game.current),
        priceCheckAppURL: helper.resolvedAppURL,
        close: { helper.showingGamepadGuide = false }
      )
    }
  }
}

@MainActor
private final class GamepadGuideState: ObservableObject {
  @Published var selectedEdition: GameInstall.Edition
  @Published var copiedPath = false
  private var copyFeedbackTask: Task<Void, Never>?

  init(initialEdition: GameInstall.Edition) {
    self.selectedEdition = initialEdition
  }

  func copy(_ path: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(path, forType: .string)
    copiedPath = true
    copyFeedbackTask?.cancel()
    copyFeedbackTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      guard !Task.isCancelled else { return }
      self?.copiedPath = false
    }
  }

  func resetCopyFeedback() {
    copyFeedbackTask?.cancel()
    copiedPath = false
  }
}

struct GamepadPriceCheckGuideView: View {
  let resolution: GamepadGamePathResolution
  let priceCheckAppURL: URL
  let close: () -> Void

  @StateObject private var state: GamepadGuideState

  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)
  private let inkSoft = Color(red: 0x2a / 255, green: 0x53 / 255, blue: 0x4a / 255)
  private let jade = Color(red: 0x1f / 255, green: 0x6b / 255, blue: 0x5a / 255)
  private let brass = Color(red: 0xb8 / 255, green: 0x89 / 255, blue: 0x3d / 255)
  private let brassDeep = Color(red: 0x8f / 255, green: 0x6a / 255, blue: 0x2a / 255)
  private let danger = Color(red: 0x8a / 255, green: 0x4a / 255, blue: 0x3a / 255)

  init(resolution: GamepadGamePathResolution, priceCheckAppURL: URL, close: @escaping () -> Void) {
    self.resolution = resolution
    self.priceCheckAppURL = priceCheckAppURL
    self.close = close
    let initial = resolution.primaryEntry?.edition ?? resolution.entries.first?.edition ?? .steam
    _state = StateObject(wrappedValue: GamepadGuideState(initialEdition: initial))
  }

  private var selectedEntry: GameAppPathEntry? {
    resolution.entries.first(where: { $0.edition == state.selectedEdition }) ?? resolution.entries.first
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text("遊戲查價手把模式 — 權限與設定說明")
          .font(.system(size: 20, weight: .bold, design: .serif))
          .foregroundStyle(ink)
        Spacer()
      }

      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          setupStepsCard
          gamePathCard
          controlsHintCard
        }
        .padding(.trailing, 4)
      }
      .frame(maxHeight: 540)

      HStack(spacing: 10) {
        actionButton("開啟輔助使用設定", icon: "gearshape", prominent: true) {
          if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
          }
        }
        actionButton("顯示 PoE2 查價 位置", icon: "folder") {
          NSWorkspace.shared.activateFileViewerSelecting([priceCheckAppURL])
        }
        Spacer()
        Button("完成", action: close)
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(22)
    .frame(width: 580)
    .background(Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255))
    .preferredColorScheme(.light)
    .onDisappear {
      state.resetCopyFeedback()
    }
  }

  private var setupStepsCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("設定步驟")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(jade)
      stepRow(1, "開啟「系統設定 → 隱私權與安全性 → 輔助使用」（可直接點左下角「開啟輔助使用設定」）。")
      stepRow(2, "將「PoE2 查價.app」加入輔助使用列表並開啟。可點下方「顯示 PoE2 查價 位置」直接拖進列表；若曾裝過舊版，建議先選取舊項目按「−」移除，再重新加入。")
      stepRow(3, "若 macOS（如 macOS 27.3+）詢問要允許「PoE2 查價」控制哪個 App，請選擇下方對應的 Path of Exile 2 主程式（建議選「永遠允許」）。由於 ~/Library 預設隱藏，可先點下方「複製遊戲路徑」，在選擇檔案／Finder 視窗按 ⌘ Command + ⇧ Shift + G（前往檔案夾），貼上（⌘V）並按 Enter／Return 即可直接選中該 .app（用「＋」加入 PoE2 查價.app 時也適用）。")
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.75)))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(ink.opacity(0.1), lineWidth: 1))
  }

  private func stepRow(_ number: Int, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Text("\(number)")
        .font(.system(size: 11, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: 19, height: 19)
        .background(Circle().fill(jade))
        .padding(.top, 1)
      Text(text)
        .font(.system(size: 12.5))
        .foregroundStyle(ink)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var gamePathCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: resolution.summary == .neither ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
          .foregroundStyle(resolution.summary == .neither ? brassDeep : jade)
        Text(resolution.headline)
          .font(.system(size: 13.5, weight: .bold))
          .foregroundStyle(ink)
      }

      if case .both = resolution.summary {
        Text("這台 Mac 同時裝有 Steam 版與官網版，請依您實際遊玩的版本選擇對應的遊戲主程式（預設已切換至啟動器目前使用的版本）：")
          .font(.system(size: 12))
          .foregroundStyle(inkSoft)
          .fixedSize(horizontal: false, vertical: true)
      } else if case .neither = resolution.summary {
        Text("以下為標準安裝路徑參考；若您將遊戲安裝在外接硬碟或其他位置，請改選該遊戲資料夾內的主程式。")
          .font(.system(size: 12))
          .foregroundStyle(inkSoft)
          .fixedSize(horizontal: false, vertical: true)
      }

      if resolution.entries.count > 1 {
        Picker("遊戲版本", selection: $state.selectedEdition) {
          ForEach(resolution.entries) { entry in
            Text(entry.isPrimary ? "\(entry.editionTitle)（目前主選）" : entry.editionTitle)
              .tag(entry.edition)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .onChange(of: state.selectedEdition) { _ in
          state.resetCopyFeedback()
        }
      }

      if let entry = selectedEntry {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 6) {
            Text("\(entry.editionTitle) 主程式路徑")
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(inkSoft)
            if !entry.exists {
              Text("尚未於此位置找到")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(danger)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(danger.opacity(0.12)))
            }
          }

          Text(entry.appPath)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(ink.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(ink.opacity(0.12), lineWidth: 1))

          if let note = entry.alternatePathNote {
            HStack(alignment: .top, spacing: 6) {
              Image(systemName: entry.edition == .steam ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(entry.edition == .steam ? brassDeep : jade)
                .padding(.top, 1)
              Text(note)
                .font(.system(size: 12))
                .foregroundStyle(entry.edition == .steam ? brassDeep : inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill((entry.edition == .steam ? brass : jade).opacity(0.1)))
          }

          HStack(spacing: 8) {
            actionButton("顯示遊戲主程式位置", icon: "magnifyingglass", disabled: !entry.exists) {
              NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.appPath)])
            }
            actionButton(state.copiedPath ? "已複製" : "複製遊戲路徑", icon: state.copiedPath ? "checkmark" : "doc.on.doc") {
              state.copy(entry.appPath)
            }
          }
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.75)))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(ink.opacity(0.1), lineWidth: 1))
  }

  private var controlsHintCard: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("手把操作方式")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(jade)
      Text("• 長按 L3：查價（持續壓著約 1 秒會自動展開進階篩選）")
      Text("• 推右搖桿／按 R3：進入條件編輯（A 勾選詞綴或移到底部按 A 搜尋、RB／X 直接搜尋、RT 切換／Y 減少允許少符合詞綴數）")
      Text("• 動左搖桿／十字鍵：立即將操作焦點切回遊戲（查價視窗保留顯示）")
      Text("• 按 B：關閉查價視窗並切回遊戲")
    }
    .font(.system(size: 12))
    .foregroundStyle(ink)
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.75)))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(ink.opacity(0.1), lineWidth: 1))
  }

  private func actionButton(
    _ title: String,
    icon: String,
    prominent: Bool = false,
    disabled: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: icon)
          .font(.system(size: 11, weight: .semibold))
        Text(title)
          .font(.system(size: 12, weight: .semibold))
      }
      .foregroundStyle(prominent ? Color.white : ink)
      .padding(.horizontal, 11)
      .padding(.vertical, 6)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(prominent ? jade : Color.white.opacity(0.9))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(prominent ? Color.clear : ink.opacity(0.22), lineWidth: 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1)
  }
}
