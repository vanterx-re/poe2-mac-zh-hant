import AppKit
import ApplicationServices
import Carbon
import SwiftUI

private final class ChineseInputPanel: NSPanel {
  var onOpenChat: (() -> Void)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    if event.type == .keyDown, modifiers == .command,
       event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
      if !event.isARepeat { onOpenChat?() }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

@MainActor
private func canPasteIntoGame() -> Bool {
  if #available(macOS 27.3, *) {
    let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
    let options = [key: "com.GGG.PathOfExile2"] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
  }
  return AXIsProcessTrusted()
}

@MainActor
final class ChineseInputHelper: NSObject, ObservableObject, NSTextFieldDelegate, NSWindowDelegate {
  static let shared = ChineseInputHelper()
  // Temporarily disabled because pasting into the game is unreliable.
  static let isAvailable = false
  static let hotKeyLabel = "⌃ Control + ⌥ Option + Z"

  @Published private(set) var enabled = false
  @Published private(set) var errorMessage: String?
  @Published private(set) var accessibilityTrusted = canPasteIntoGame()
  private var permissionTimer: Timer?
  @Published var useControlPaste = UserDefaults.standard.bool(forKey: "chineseInput.useControlPaste") {
    didSet { UserDefaults.standard.set(useControlPaste, forKey: "chineseInput.useControlPaste") }
  }

  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var statusItem: NSStatusItem?
  private var mainWindow: NSWindow?

  private var panel: ChineseInputPanel?
  private let field = NSTextField()
  private let message = NSTextField(wrappingLabelWithString: "")
  private let permissionButton = NSButton(title: "授權自動貼上", target: nil, action: nil)
  private var targetGame: NSRunningApplication?
  private var previousApp: NSRunningApplication?
  private var pending = false
  private var operation = 0
  private var selectRetainedText = false

  private let defaultMessage = "Enter：貼到目前欄位　⌘ Command + Enter：開啟聊天並貼上　Esc：取消\n貼上後不會自動送出聊天訊息。遊戲游標已在聊天欄時，請使用原本的「貼到遊戲」。"

  func refreshAccessibility() {
    let current = canPasteIntoGame()
    if accessibilityTrusted != current { accessibilityTrusted = current }
  }

  func start() {
    guard Self.isAvailable else {
      UserDefaults.standard.set(false, forKey: "chineseInput.enabled")
      return
    }
    if UserDefaults.standard.bool(forKey: "chineseInput.enabled") {
      setEnabled(true)
    }
  }

  func setEnabled(_ value: Bool) {
    if value && !Self.isAvailable { return }
    errorMessage = nil
    if value {
      guard registerHotKey() else {
        enabled = false
        UserDefaults.standard.set(false, forKey: "chineseInput.enabled")
        errorMessage = "無法註冊快捷鍵 \(Self.hotKeyLabel)，可能已被其他程式使用。"
        return
      }
      enabled = true
      installStatusItem()
      refreshAccessibility()
      permissionTimer?.invalidate()
      permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        MainActor.assumeIsolated {
          ChineseInputHelper.shared.refreshAccessibility()
        }
      }
    } else {
      unregisterHotKey()
      if panel?.isVisible == true { panel?.orderOut(nil) }
      operation += 1
      pending = false
      enabled = false
      permissionTimer?.invalidate()
      permissionTimer = nil
      if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
      statusItem = nil
    }
    UserDefaults.standard.set(enabled, forKey: "chineseInput.enabled")
  }

  func rememberMainWindow() {
    if let window = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) && $0.canBecomeMain }) {
      mainWindow = window
    }
  }

  private func registerHotKey() -> Bool {
    if hotKey != nil { return true }
    if handler == nil {
      var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            ChineseInputHelper.shared.handleHotKey()
          }
        }
        return noErr
      }, 1, &type, nil, &handler)
      guard result == noErr else { return false }
    }
    let id = EventHotKeyID(signature: OSType(0x504F4532), id: 1)
    let result = RegisterEventHotKey(
      UInt32(kVK_ANSI_Z), UInt32(controlKey | optionKey), id,
      GetApplicationEventTarget(), 0, &hotKey)
    if result != noErr {
      hotKey = nil
      return false
    }
    return true
  }

  private func unregisterHotKey() {
    if let hotKey { UnregisterEventHotKey(hotKey) }
    hotKey = nil
  }

  private func installStatusItem() {
    guard statusItem == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "中"
    item.button?.toolTip = "PoE 2 中文輸入輔助（\(Self.hotKeyLabel)）"
    let menu = NSMenu()
    let input = NSMenuItem(title: "開啟中文輸入框", action: #selector(openFromMenu), keyEquivalent: "")
    input.target = self
    menu.addItem(input)
    let launcher = NSMenuItem(title: "顯示啟動器", action: #selector(showLauncher), keyEquivalent: "")
    launcher.target = self
    menu.addItem(launcher)
    menu.addItem(.separator())
    let quit = NSMenuItem(title: "結束啟動器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    quit.target = NSApp
    menu.addItem(quit)
    item.menu = menu
    statusItem = item
  }

  @objc private func openFromMenu() {
    show()
  }

  @objc func showLauncher() {
    NSApp.activate(ignoringOtherApps: true)
    if let mainWindow {
      mainWindow.makeKeyAndOrderFront(nil)
    } else if let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain }) {
      window.makeKeyAndOrderFront(nil)
    }
  }

  func reopenLauncher() -> Bool {
    if let mainWindow {
      NSApp.activate(ignoringOtherApps: true)
      mainWindow.makeKeyAndOrderFront(nil)
      return true
    }
    return false
  }

  private func isGame(_ app: NSRunningApplication?) -> Bool {
    guard let app, !app.isTerminated else { return false }
    return app.bundleIdentifier == "com.GGG.PathOfExile2"
      || app.executableURL?.lastPathComponent == "Path of Exile 2"
  }

  private func runningGame() -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first(where: { isGame($0) })
  }

  private func handleHotKey() {
    guard enabled, !pending else { return }
    if panel?.isVisible == true {
      panel?.makeKeyAndOrderFront(nil)
      panel?.makeFirstResponder(field)
      return
    }
    let front = NSWorkspace.shared.frontmostApplication
    let own = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    guard isGame(front) || own else { return }
    show()
  }

  private func buildPanel() -> ChineseInputPanel {
    if let panel { return panel }
    let p = ChineseInputPanel(
      contentRect: NSRect(x: 0, y: 0, width: 620, height: 190),
      styleMask: [.titled, .closable, .nonactivatingPanel],
      backing: .buffered, defer: false)
    p.title = "PoE 2 中文輸入"
    p.appearance = NSAppearance(named: .aqua)
    p.isReleasedWhenClosed = false
    p.isFloatingPanel = true
    p.level = .statusBar
    p.hidesOnDeactivate = false
    p.becomesKeyOnlyIfNeeded = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    p.delegate = self
    p.onOpenChat = { [weak self] in self?.submit(openChat: true) }

    field.placeholderString = "在這裡輸入中文"
    field.font = .systemFont(ofSize: 18)
    field.delegate = self
    field.lineBreakMode = .byClipping
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.usesSingleLineMode = true

    message.font = .systemFont(ofSize: 12)
    message.textColor = .secondaryLabelColor
    message.maximumNumberOfLines = 3

    permissionButton.target = self
    permissionButton.action = #selector(requestPermission)
    permissionButton.bezelStyle = .rounded

    let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelAction))
    cancelButton.bezelStyle = .rounded
    let copyButton = NSButton(title: "複製", target: self, action: #selector(copyAction))
    copyButton.bezelStyle = .rounded
    let submitButton = NSButton(title: "貼到遊戲", target: self, action: #selector(submitAction))
    submitButton.bezelStyle = .rounded
    let chatButton = NSButton(title: "開啟聊天並貼上", target: self, action: #selector(openChatAction))
    chatButton.bezelStyle = .rounded
    chatButton.toolTip = "先按 Enter 開啟遊戲聊天輸入欄，向下捲動一次，再貼上文字（⌘ Command + Enter）。請在遊戲游標不在聊天欄時使用。"

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let buttons = NSStackView(views: [permissionButton, spacer, cancelButton, copyButton, submitButton, chatButton])
    buttons.orientation = .horizontal
    buttons.spacing = 8

    let stack = NSStackView(views: [field, message, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false

    let content = NSView()
    content.addSubview(stack)
    p.contentView = content
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
      field.widthAnchor.constraint(equalTo: stack.widthAnchor),
      message.widthAnchor.constraint(equalTo: stack.widthAnchor),
      message.heightAnchor.constraint(equalToConstant: 48),
      buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    panel = p
    return p
  }

  func show() {
    guard Self.isAvailable, !pending else { return }
    rememberMainWindow()
    let p = buildPanel()
    if p.isVisible {
      p.makeKeyAndOrderFront(nil)
      p.makeFirstResponder(field)
      return
    }

    let front = NSWorkspace.shared.frontmostApplication
    previousApp = front
    targetGame = isGame(front) ? front : runningGame()
    permissionButton.isHidden = canPasteIntoGame()
    if targetGame == nil {
      message.stringValue = "尚未偵測到遊戲。你可以先輸入中文，再按「複製」。"
    } else if !canPasteIntoGame() {
      message.stringValue = "自動貼上需要允許啟動器控制 Path of Exile 2。未授權時，可複製文字後回遊戲手動貼上。"
    } else {
      message.stringValue = defaultMessage
    }

    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
    if let screen {
      let area = screen.visibleFrame
      p.setFrameOrigin(NSPoint(
        x: area.midX - p.frame.width / 2,
        y: area.midY - p.frame.height / 2 + area.height * 0.12))
    }

    p.makeKeyAndOrderFront(nil)
    p.makeFirstResponder(field)
    if let editor = field.currentEditor() {
      let length = (field.stringValue as NSString).length
      editor.selectedRange = selectRetainedText
        ? NSRange(location: 0, length: length)
        : NSRange(location: length, length: 0)
    }
    selectRetainedText = false
    DispatchQueue.main.async { [weak self] in
      guard let self, let p = self.panel, p.isVisible else { return }
      if !p.isKeyWindow {
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(self.field)
      }
    }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) {
      if textView.hasMarkedText() { return false }
      if NSApp.currentEvent?.type == .keyDown && NSApp.currentEvent?.isARepeat == true { return true }
      submit()
      return true
    }
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      if textView.hasMarkedText() { return false }
      cancel()
      return true
    }
    return false
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    cancel()
    return false
  }

  private func currentText() -> String {
    let raw = field.currentEditor()?.string ?? field.stringValue
    return raw.components(separatedBy: .controlCharacters).joined(separator: " ")
  }

  func presentPermissionGuide() {
    guard !canPasteIntoGame() else { return }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.alertStyle = .informational
    if #available(macOS 27.3, *) {
      alert.messageText = "自動貼上需要控制 Path of Exile 2 的權限"
      alert.informativeText = "請開啟系統設定，在「隱私權與安全性 → 覆蓋系統與App防護」中允許「PoE2一鍵繁中啟動器」。\n\n選擇「選擇App」，只加入 Path of Exile 2，並將該遊戲設為「總是」。\n\n如果列表中沒有這個啟動器，請按「＋」新增，或將啟動器從 Finder 拖曳到列表中。"
    } else {
      alert.messageText = "自動貼上需要「輔助使用」權限"
      alert.informativeText = "請開啟系統設定，在「隱私權與安全性 → 輔助使用」中允許「PoE2一鍵繁中啟動器」。\n\n如果列表中沒有這個啟動器，請按「＋」新增，或將啟動器從 Finder 拖曳到列表中。授權後若仍未生效，請重新開啟啟動器。"
    }
    alert.addButton(withTitle: "開啟系統設定")
    alert.addButton(withTitle: "在 Finder 顯示啟動器")
    alert.addButton(withTitle: "稍後")
    alert.window.appearance = NSAppearance(named: .aqua)
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      openAccessibilitySettings()
    case .alertSecondButtonReturn:
      revealLauncher()
      openAccessibilitySettings()
    default:
      break
    }
  }

  func openAccessibilitySettings() {
    var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
    if #available(macOS 27.3, *) {
      options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = "com.GGG.PathOfExile2"
    }
    _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
       NSWorkspace.shared.open(url) {
      return
    }
    errorMessage = "請手動開啟「系統設定 → 隱私權與安全性」，並加入 PoE2一鍵繁中啟動器。"
  }

  func revealLauncher() {
    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
  }

  @objc private func requestPermission() {
    if let editor = field.currentEditor() {
      field.stringValue = editor.string
    }
    // Hide the floating panel so it does not cover System Settings.
    panel?.orderOut(nil)
    presentPermissionGuide()
  }

  @objc private func cancelAction() { cancel() }
  @objc private func submitAction() { submit() }
  @objc private func openChatAction() { submit(openChat: true) }

  @objc private func copyAction() {
    _ = copyCurrentInput()
  }

  // Shared by Copy, Enter, Paste to Game, and Open Chat and Paste.
  private func copyCurrentInput() -> String? {
    let text = currentText()
    guard !text.isEmpty else { return nil }
    guard copyPermanently(text) else {
      message.stringValue = "無法將文字複製到剪貼簿，請再試一次。"
      return nil
    }
    message.stringValue = "已複製。回到遊戲的輸入欄位後即可貼上。"
    return text
  }

  private func activate(_ app: NSRunningApplication?) {
    guard let app, !app.isTerminated else { return }
    if #available(macOS 14.0, *), NSApp.isActive {
      NSApp.yieldActivation(to: app)
      _ = app.activate(from: NSRunningApplication.current, options: [])
    } else {
      _ = app.activate(options: [])
    }
  }

  private func cancel() {
    if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
      editor.unmarkText()
    }
    field.stringValue = ""
    panel?.orderOut(nil)
    activate(targetGame ?? previousApp)
  }

  // Use the same clipboard writing method as the Copy button and retain the text
  // so the user can paste it manually if automatic pasting fails.
  @discardableResult
  private func copyPermanently(_ text: String) -> Bool {
    let pb = NSPasteboard.general
    pb.clearContents()
    return pb.setString(text, forType: .string)
  }

  private func submit(openChat: Bool = false) {
    guard !pending else { return }
    if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
    guard !currentText().trimmingCharacters(in: .whitespaces).isEmpty,
          let text = copyCurrentInput() else { return }

    guard let game = targetGame ?? runningGame(), !game.isTerminated else {
      message.stringValue = "找不到執行中的遊戲，文字已複製到剪貼簿。"
      return
    }
    guard canPasteIntoGame() else {
      permissionButton.isHidden = false
      message.stringValue = "尚未取得控制 Path of Exile 2 的權限，文字已複製。你可以關閉此視窗，回遊戲手動貼上，或授權後再按 Enter。"
      return
    }

    pending = true
    operation += 1
    let current = operation
    panel?.orderOut(nil)
    activate(game)

    Task { @MainActor [weak self] in
      guard let self else { return }
      var ready = false
      for _ in 0..<40 {
        guard self.operation == current else { return }
        if game.isTerminated { break }
        let front = NSWorkspace.shared.frontmostApplication
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        let enterDown = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Return))
          || CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_ANSI_KeypadEnter))
        if front?.processIdentifier == game.processIdentifier && flags.intersection(modifiers).isEmpty && !enterDown {
          ready = true
          break
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
      }

      // Give the game time to regain focus after the panel closes.
      try? await Task.sleep(nanoseconds: 350_000_000)
      guard self.operation == current else { return }
      guard ready, !game.isTerminated,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier,
            canPasteIntoGame() else {
        self.pending = false
        self.showFailure("無法切回遊戲或尚未取得權限，文字已複製到剪貼簿。")
        return
      }

      if openChat {
        let opened = await self.sendChatEnter(to: game)
        guard self.operation == current else { return }
        guard opened, !game.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier else {
          self.pending = false
          self.showFailure("無法開啟遊戲聊天欄，文字已複製到剪貼簿。")
          return
        }

        // Scrolling the chat window allows the game to accept the paste.
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard self.operation == current else { return }
        let scrolled = self.sendChatScroll(to: game)
        try? await Task.sleep(nanoseconds: 30_000_000)
        guard self.operation == current else { return }
        guard scrolled, !game.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier else {
          self.pending = false
          self.showFailure("無法捲動遊戲聊天視窗，文字已複製到剪貼簿。")
          return
        }
      }

      let sent = await self.sendPaste(to: game)
      guard self.operation == current else { return }
      // Keep the input available because sending the shortcut does not confirm
      // that the game inserted the text.
      self.field.stringValue = text
      if sent {
        self.selectRetainedText = true
      } else {
        self.showFailure("遊戲目前不在前景，文字已複製到剪貼簿。")
      }
      self.pending = false
    }
  }

  private func showFailure(_ text: String) {
    guard let panel else { return }
    message.stringValue = text
    permissionButton.isHidden = canPasteIntoGame()
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
  }

  private func sendChatEnter(to game: NSRunningApplication) async -> Bool {
    let source = CGEventSource(stateID: .privateState)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: false) else {
      return false
    }
    down.flags = []
    up.flags = []

    guard !game.isTerminated,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier else {
      return false
    }
    let direct = !CGPreflightPostEventAccess()
    let pid = game.processIdentifier
    func send(_ event: CGEvent) {
      if direct {
        event.postToPid(pid)
      } else {
        event.post(tap: .cghidEventTap)
      }
    }
    send(down)
    try? await Task.sleep(nanoseconds: 16_000_000)
    send(up)
    return true
  }

  private func sendChatScroll(to game: NSRunningApplication) -> Bool {
    let source = CGEventSource(stateID: .privateState)
    // A negative vertical delta scrolls down.
    guard let scroll = CGEvent(scrollWheelEvent2Source: source, units: .line,
                               wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0) else {
      return false
    }
    scroll.flags = []
    if let location = CGEvent(source: nil)?.location {
      scroll.location = location
    }
    guard !game.isTerminated,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier else {
      return false
    }
    if !CGPreflightPostEventAccess() {
      scroll.postToPid(game.processIdentifier)
    } else {
      scroll.post(tap: .cghidEventTap)
    }
    return true
  }

  private func sendPaste(to game: NSRunningApplication) async -> Bool {
    let control = useControlPaste
    let modifierKey = CGKeyCode(control ? kVK_Control : kVK_Command)
    let flag: CGEventFlags = control ? .maskControl : .maskCommand
    let source = CGEventSource(stateID: .privateState)

    guard let modDown = CGEvent(keyboardEventSource: source, virtualKey: modifierKey, keyDown: true),
          let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
          let modUp = CGEvent(keyboardEventSource: source, virtualKey: modifierKey, keyDown: false) else {
      return false
    }
    modDown.flags = flag
    down.flags = flag
    up.flags = flag
    modUp.flags = []

    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == game.processIdentifier else {
      return false
    }
    // App-specific permissions deliver keyboard events directly to the approved game.
    let direct = !CGPreflightPostEventAccess()
    let pid = game.processIdentifier
    func send(_ event: CGEvent) {
      if direct {
        event.postToPid(pid)
      } else {
        event.post(tap: .cghidEventTap)
      }
    }
    send(modDown)
    send(down)
    try? await Task.sleep(nanoseconds: 60_000_000)
    send(up)
    send(modUp)
    return true
  }

  func shutdown() {
    unregisterHotKey()
  }
}

struct ChineseInputControls: View {
  @ObservedObject private var helper = ChineseInputHelper.shared

  private let ink = Color(red: 0x14 / 255, green: 0x35 / 255, blue: 0x2f / 255)

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Toggle(isOn: Binding(
          get: { helper.enabled },
          set: { value in
            helper.rememberMainWindow()
            helper.setEnabled(value)
            if value && helper.enabled && !canPasteIntoGame() {
              DispatchQueue.main.async {
                helper.presentPermissionGuide()
                helper.refreshAccessibility()
              }
            }
          })) {
          Text("中文輸入輔助（試用）")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(ink)
        }
        .toggleStyle(.checkbox)
        Spacer()
        if helper.enabled {
          Button("開啟輸入框") { helper.show() }
            .controlSize(.small)
        }
      }
      if helper.enabled {
        HStack(spacing: 8) {
          Text("遊戲中按 \(ChineseInputHelper.hotKeyLabel)")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
          Spacer()
          Picker("貼上方式", selection: $helper.useControlPaste) {
            Text("⌘ Command + V").tag(false)
            Text("⌃ Control + V").tag(true)
          }
          .labelsHidden()
          .controlSize(.small)
          .fixedSize()
          .help("選擇遊戲使用的貼上快捷鍵")
        }
        if !helper.accessibilityTrusted {
          HStack(spacing: 8) {
            Text("自動貼上需要控制遊戲的權限")
              .font(.system(size: 12))
              .foregroundStyle(.secondary)
            Spacer()
            Button("設定權限…") {
              helper.presentPermissionGuide()
              helper.refreshAccessibility()
            }
            .controlSize(.small)
          }
        }
      }
      if let error = helper.errorMessage {
        Text(error)
          .font(.system(size: 12))
          .foregroundStyle(Color(red: 0x8a / 255, green: 0x4a / 255, blue: 0x3a / 255))
      }
    }
    .foregroundStyle(ink)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0xf4 / 255, green: 0xf7 / 255, blue: 0xf3 / 255)))
    .environment(\.colorScheme, .light)
    .onAppear { helper.refreshAccessibility() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      helper.refreshAccessibility()
    }
  }
}
