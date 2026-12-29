import AppKit
import SwiftUI

/// Starts and stops the price checker bundled in Contents/Helpers.
/// It is a separate menu bar app because only that kind of app can reliably float over a full-screen game.
@MainActor
final class PriceCheckHelper: ObservableObject {
  static let shared = PriceCheckHelper()
  private static let bundleID = "local.poe2.zh-hant.launcher.pricecheck"
  private static let enabledKey = "priceCheck.enabled"

  @Published private(set) var enabled = UserDefaults.standard.bool(forKey: PriceCheckHelper.enabledKey)
  @Published private(set) var errorMessage: String?
  private var operation = 0
  private var exitWatcher: DispatchSourceProcess?

  private var appURL: URL {
    Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/PoE2 查價.app", isDirectory: true)
  }

  var isAvailable: Bool { FileManager.default.fileExists(atPath: appURL.path) }

  func start() {
    guard isAvailable else { return }
    // Restart a running copy so it matches this launcher after an update.
    if enabled { apply(true) }
  }

  func setEnabled(_ value: Bool) {
    save(value)
    apply(value)
  }

  private func save(_ value: Bool) {
    enabled = value
    UserDefaults.standard.set(value, forKey: Self.enabledKey)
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
    stopWatching()
    Task {
      await stopRunningCopies()
      guard operation == current else { return }
      if value {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = ["--from-launcher"]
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
  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)
  private let jade = Color(red: 0x1f / 255, green: 0x6b / 255, blue: 0x5a / 255)

  var body: some View {
    Toggle(isOn: Binding(get: { helper.enabled }, set: { helper.setEnabled($0) })) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("開啟遊戲內查價")
            .font(.system(size: 14, weight: .semibold))
          Text("目前僅支援手把模式")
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
    .foregroundStyle(ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255)))
    .environment(\.colorScheme, .light)
  }
}
