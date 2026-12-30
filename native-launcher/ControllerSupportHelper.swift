import AppKit
import Foundation
import SwiftUI

@MainActor
final class ControllerSupportHelper: ObservableObject {
  static let shared = ControllerSupportHelper()
  private static let enabledKey = "controllerSupport.enabled"

  @Published private(set) var enabled: Bool
  @Published var busy = false
  @Published var errorMessage: String?

  private init() {
    enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
  }

  func setEnabled(_ on: Bool, model: LauncherModel) {
    guard !busy, !model.isRunning else { return }
  guard on != enabled else { return }
    busy = true
    errorMessage = nil
    defer { busy = false }

    guard let root = model.rootForUpdate() else {
      errorMessage = "找不到工具資料夾，無法設定手把支援。"
      return
    }
    let node = root.appendingPathComponent("runtime/node")
    let apply = root.appendingPathComponent("apply.mjs")
    guard FileManager.default.isExecutableFile(atPath: node.path) else {
      errorMessage = "缺少 runtime/node。"
      return
    }

    let process = Process()
    process.executableURL = node
    process.arguments = [apply.path, "--controller", on ? "on" : "off"]
    process.currentDirectoryURL = root
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
      try process.run()
      process.waitUntilExit()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      let text = String(data: data, encoding: .utf8) ?? ""
      if process.terminationStatus == 0 {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on {
          model.appendUpdateLog("[手把] \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        } else {
          model.appendUpdateLog("[手把] 已關閉")
        }
      } else {
        errorMessage = text.split(separator: "\n").last.map(String.init) ?? "設定失敗（代碼 \(process.terminationStatus)）"
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

struct ControllerSupportControls: View {
  @ObservedObject private var helper = ControllerSupportHelper.shared
  @ObservedObject var model: LauncherModel
  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)
  private let jade = Color(red: 0x1f / 255, green: 0x6b / 255, blue: 0x5a / 255)

  var body: some View {
    Toggle(isOn: Binding(
      get: { helper.enabled },
      set: { helper.setEnabled($0, model: model) }
    )) {
      VStack(alignment: .leading, spacing: 2) {
        Text("開啟遊戲手把支援")
          .font(.system(size: 14, weight: .semibold))
        Text("Steam 版與官網版皆可用。開啟後，從 Steam 直接啟動也會載入手把模組；不會修改遊戲本體檔案。")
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
    .disabled(helper.busy || model.isRunning)
    .foregroundStyle(ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255)))
    .environment(\.colorScheme, .light)
  }
}