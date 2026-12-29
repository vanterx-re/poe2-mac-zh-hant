import AppKit
import CryptoKit
import Foundation
import SwiftUI

struct UpdateError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct LauncherVersion: Comparable, Equatable {
  let parts: [Int]

  var text: String { parts.map(String.init).joined(separator: ".") }

  static func parse(_ raw: String) -> LauncherVersion? {
    var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.hasPrefix("v") { value.removeFirst() }
    let suffix = "-english-slot-filter-safe"
    if value.hasSuffix(suffix) { value.removeLast(suffix.count) }
    let pieces = value.split(separator: ".", omittingEmptySubsequences: false)
    guard pieces.count == 3 else { return nil }
    var numbers: [Int] = []
    for piece in pieces {
      guard !piece.isEmpty, piece.count <= 9,
            piece.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
            let number = Int(piece) else { return nil }
      numbers.append(number)
    }
    return LauncherVersion(parts: numbers)
  }

  static func < (lhs: LauncherVersion, rhs: LauncherVersion) -> Bool {
    lhs.parts.lexicographicallyPrecedes(rhs.parts)
  }
}

struct GitHubRelease: Decodable {
  struct Asset: Decodable {
    let name: String
    let size: Int64
    let digest: String?
    let browser_download_url: String
    let state: String?
  }

  let tag_name: String
  let name: String?
  let draft: Bool
  let prerelease: Bool
  let assets: [Asset]
}

struct AvailableUpdate {
  let version: LauncherVersion
  let tag: String
  let title: String
  let url: URL
  let size: Int64
  let sha256: String
}

enum UpdateInstaller {
  static let repository = "vanterx-re/poe2-mac-zh-hant"
  static let appName = "PoE2一鍵繁中啟動器.app"
  static let packageFolder = "PoE2-一鍵繁中"
  static let assetName = "PoE2-Mac-ZhHant.zip"
  static let maxDownload: Int64 = 500 * 1024 * 1024

  static var fm: FileManager { FileManager.default }

  static func selectUpdate(from data: Data, current: LauncherVersion) throws -> AvailableUpdate? {
    let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
    var best: AvailableUpdate?
    for release in releases where !release.draft && !release.prerelease {
      guard let version = LauncherVersion.parse(release.tag_name), version > current else { continue }
      if let best, best.version >= version { continue }
      guard let asset = release.assets.first(where: { $0.name == assetName }),
            asset.state == nil || asset.state == "uploaded" else { continue }
      guard let url = URL(string: asset.browser_download_url),
            url.scheme == "https", url.host == "github.com",
            url.user == nil, url.password == nil, url.port == nil,
            url.query == nil, url.fragment == nil,
            url.path == "/\(repository)/releases/download/\(release.tag_name)/\(assetName)",
            asset.size > 0, asset.size <= maxDownload else {
        throw UpdateError("新版本的下載資訊無效，請稍後再試。")
      }
      guard let digest = asset.digest, digest.hasPrefix("sha256:") else {
        throw UpdateError("新版本缺少檔案校驗資訊，請稍後再試。")
      }
      let hash = String(digest.dropFirst(7)).lowercased()
      guard hash.count == 64, hash.utf8.allSatisfy({
        ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
      }) else {
        throw UpdateError("新版本的檔案校驗資訊無效。")
      }
      best = AvailableUpdate(
        version: version, tag: release.tag_name, title: release.name ?? "",
        url: url, size: asset.size, sha256: hash
      )
    }
    return best
  }

  static func installedVersion(at root: URL?) -> LauncherVersion? {
    if let root,
       let text = try? String(contentsOf: root.appendingPathComponent("VERSION.txt"), encoding: .utf8),
       let first = text.split(whereSeparator: \.isNewline).first,
       let version = LauncherVersion.parse(String(first)) {
      return version
    }
    if let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
      return LauncherVersion.parse(value)
    }
    return nil
  }

  static func type(of url: URL) -> mode_t? {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { return nil }
    return info.st_mode & S_IFMT
  }

  @discardableResult
  static func command(_ executable: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = URL(fileURLWithPath: "/tmp")
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    guard process.terminationStatus == 0 else {
      throw UpdateError("更新步驟失敗（\(URL(fileURLWithPath: executable).lastPathComponent)）：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    return output
  }

  static func checkRunningTools() throws {
    let output = try command("/bin/ps", ["-axww", "-o", "pid=,comm="])
    let commands = try command("/bin/ps", ["-axww", "-o", "pid=,args="])
    var executables: [String: String] = [:]
    func split(_ line: Substring) -> (String, String)? {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let index = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return nil }
      return (String(trimmed[..<index]), String(trimmed[index...]).trimmingCharacters(in: .whitespaces))
    }
    for line in output.split(separator: "\n") {
      if let (pid, name) = split(line) { executables[pid] = name }
    }
    for line in commands.split(separator: "\n") {
      guard let (pid, args) = split(line), let executable = executables[pid] else { continue }
      let name = URL(fileURLWithPath: executable).lastPathComponent
      if (name == "node" && args.contains("apply.mjs")) || name == "ggpk-fileops" {
        throw UpdateError("遊戲檔案正在處理中，請等處理完成後再更新。")
      }
    }
  }

  static func validatePath(_ path: String) throws {
    var value = path
    if value.hasSuffix("/") { value.removeLast() }
    let parts = value.components(separatedBy: "/")
    guard parts.first == packageFolder,
          !value.contains("\\"), !value.contains("\0"),
          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
      throw UpdateError("更新壓縮檔包含不安全的路徑。")
    }
    let relative = Array(parts.dropFirst())
    guard let top = relative.first else { return }
    if (top.hasPrefix(".") && top != ".gitignore") || top == "dist" {
      throw UpdateError("更新壓縮檔包含不允許的檔案：\(top)")
    }
    for part in relative {
      let lower = part.lowercased()
      if lower == ".git" || lower.contains(".ggpk") || lower == "poe2_production_config.ini"
          || lower.hasPrefix(".poe2-update") {
        throw UpdateError("更新壓縮檔包含不允許的檔案：\(part)")
      }
    }
  }

  static func verifyArchive(_ zip: URL, update: AvailableUpdate) throws {
    let attributes = try fm.attributesOfItem(atPath: zip.path)
    guard (attributes[.size] as? NSNumber)?.int64Value == update.size else {
      throw UpdateError("下載的更新檔大小不符，未變更任何檔案。")
    }
    let handle = try FileHandle(forReadingFrom: zip)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      hasher.update(data: chunk)
    }
    let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    guard hash == update.sha256 else {
      throw UpdateError("下載的更新檔校驗失敗，未變更任何檔案。請重新檢查更新。")
    }

    let data = try Data(contentsOf: zip, options: .mappedIfSafe)
    let invalid = UpdateError("更新壓縮檔格式無效。")
    guard data.count >= 22 else { throw invalid }
    func u16(_ offset: Int) -> Int {
      let i = data.startIndex + offset
      return Int(data[i]) | (Int(data[i + 1]) << 8)
    }
    func u32(_ offset: Int) -> Int {
      u16(offset) | (u16(offset + 2) << 16)
    }

    var end: Int?
    let minimum = max(0, data.count - 22 - 65535)
    for offset in stride(from: data.count - 22, through: minimum, by: -1) {
      if u32(offset) == 0x06054b50 && offset + 22 + u16(offset + 20) == data.count {
        end = offset
        break
      }
    }
    guard let end else { throw invalid }
    let count = u16(end + 10)
    let directorySize = u32(end + 12)
    let directoryOffset = u32(end + 16)
    guard u16(end + 4) == 0, u16(end + 6) == 0,
          u16(end + 8) == count, count < 65535,
          directoryOffset + directorySize <= end else { throw invalid }

    var cursor = directoryOffset
    var seen = Set<String>()
    var totalSize = 0
    for _ in 0..<count {
      guard cursor + 46 <= directoryOffset + directorySize,
            u32(cursor) == 0x02014b50 else { throw invalid }
      let flags = u16(cursor + 8)
      let nameLength = u16(cursor + 28)
      let extraLength = u16(cursor + 30)
      let commentLength = u16(cursor + 32)
      let next = cursor + 46 + nameLength + extraLength + commentLength
      guard next <= directoryOffset + directorySize, flags & 1 == 0 else { throw invalid }
      let start = data.startIndex + cursor + 46
      guard let name = String(data: data[start..<(start + nameLength)], encoding: .utf8) else {
        throw invalid
      }
      try validatePath(name)
      let normalized = name.precomposedStringWithCanonicalMapping.lowercased()
      let key = normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
      guard seen.insert(key).inserted else { throw invalid }
      let mode = (u32(cursor + 38) >> 16) & 0o170000
      guard mode == 0 || mode == 0o100000 || mode == 0o040000 else {
        throw UpdateError("更新壓縮檔包含不支援的檔案類型。")
      }
      totalSize += u32(cursor + 24)
      guard totalSize <= 1024 * 1024 * 1024 else { throw invalid }
      cursor = next
    }
  }

  struct Item {
    let relative: String
    let url: URL
    let isDirectory: Bool
  }

  static func walk(_ base: URL, prefix: String = "") throws -> [Item] {
    var result: [Item] = []
    for name in try fm.contentsOfDirectory(atPath: base.path).sorted() {
      let url = base.appendingPathComponent(name)
      let relative = prefix.isEmpty ? name : prefix + "/" + name
      guard let kind = type(of: url) else {
        throw UpdateError("無法讀取更新檔案：\(relative)")
      }
      if kind == S_IFDIR {
        result.append(Item(relative: relative, url: url, isDirectory: true))
        result += try walk(url, prefix: relative)
      } else if kind == S_IFREG {
        result.append(Item(relative: relative, url: url, isDirectory: false))
      } else {
        throw UpdateError("更新內容包含不支援的檔案：\(relative)")
      }
    }
    return result
  }

  static func prepare(zip: URL, work: URL, update: AvailableUpdate) throws -> URL {
    try verifyArchive(zip, update: update)
    let extracted = work.appendingPathComponent("extracted", isDirectory: true)
    try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
    try command("/usr/bin/ditto", ["-x", "-k", zip.path, extracted.path])
    guard try fm.contentsOfDirectory(atPath: extracted.path) == [packageFolder] else {
      throw UpdateError("更新壓縮檔的資料夾結構不正確。")
    }
    let package = extracted.appendingPathComponent(packageFolder, isDirectory: true)
    guard type(of: package) == S_IFDIR else {
      throw UpdateError("更新壓縮檔缺少工具資料夾。")
    }
    let items = try walk(package)
    for item in items {
      try validatePath(packageFolder + "/" + item.relative)
      _ = removexattr(item.url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
    }

    let required = [
      "VERSION.txt", "apply.mjs", "runtime/node", "lib/ggpk-fileops",
      "\(appName)/Contents/MacOS/PoE2Launcher", "\(appName)/Contents/Info.plist",
    ]
    for relative in required {
      guard type(of: package.appendingPathComponent(relative)) == S_IFREG else {
        throw UpdateError("更新內容缺少檔案：\(relative)")
      }
    }
    let versionText = try String(contentsOf: package.appendingPathComponent("VERSION.txt"), encoding: .utf8)
    guard let first = versionText.split(whereSeparator: \.isNewline).first,
          LauncherVersion.parse(String(first)) == update.version else {
      throw UpdateError("更新內容的版本與發布版本不一致。")
    }
    let app = package.appendingPathComponent(appName, isDirectory: true)
    let plistData = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
          plist["CFBundleIdentifier"] as? String == "local.poe2.zh-hant.launcher",
          let bundleVersion = plist["CFBundleShortVersionString"] as? String,
          LauncherVersion.parse(bundleVersion) == update.version else {
      throw UpdateError("更新內容中的啟動器版本或識別資訊不正確。")
    }

    let executables = [
      "runtime/node", "lib/ggpk-fileops", "\(appName)/Contents/MacOS/PoE2Launcher",
    ]
    for relative in executables {
      let url = package.appendingPathComponent(relative)
      if type(of: url) == S_IFREG {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
        try fm.setAttributes([.posixPermissions: permissions | 0o100], ofItemAtPath: url.path)
      }
    }
    try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    let node = package.appendingPathComponent("runtime/node").path
    try command(node, ["--check", package.appendingPathComponent("apply.mjs").path])
    for item in items where !item.isDirectory && item.relative.hasPrefix("lib/") && item.relative.hasSuffix(".mjs") {
      try command(node, ["--check", item.url.path])
    }
    return package
  }

  static func checkDestination(root: URL, relative: String, directory: Bool) throws {
    let parts = relative.components(separatedBy: "/")
    var current = root
    for (index, part) in parts.enumerated() {
      current.appendPathComponent(part)
      guard let kind = type(of: current) else {
        var info = stat()
        if lstat(current.path, &info) != 0 && errno == ENOENT { continue }
        throw UpdateError("無法存取：\(relative)")
      }
      let wantsDirectory = index < parts.count - 1 || directory
      guard kind == (wantsDirectory ? S_IFDIR : S_IFREG) else {
        throw UpdateError("無法覆蓋 \(relative)：目標是符號連結或不同類型的檔案。")
      }
    }
  }

  // Previous launchers only replace files during an update, so clean up
  // their known command scripts when the new launcher starts.
  static func removeLegacyCommands(at root: URL) {
    // Leave development checkouts alone.
    guard type(of: root.appendingPathComponent(".git")) == nil else { return }
    let legacy: [String: Set<String>] = [
      "啟動器.command": [
        "5c592a86cf7a1eed2de08704614674e2f43f568abe98617db344b21dfb2e2191",
        "99f8d023b7f721b9219b21d6268fddae086fb10e3a37960bb56f78b2fd06139d",
        "a1c32bff081a84043ff06d7434f0ea504c39e9fb8d5a73d6a0b343268dcf4a19",
        "da564aa9ab974c7f329e5d53be182cb1a3496e885f13c331df93c814d6061ebb",
      ],
      "檢查遊戲檔案.command": [
        "4451e7b9e05d10bb6f4cd0e0d7e671825721ba769dbf8a898b60a1b80e79d8d4",
        "d8df803efc7b8a1f2d4c22ca0f77fae7e1e88e9b3932e03b48d44316c99e39da",
        "e1a65c103f1c255271c86b0c86571fb5c5d91434c8af49ef6666826c8a96854b",
      ],
      "更新工具.command": [
        "fb014c80a8fc874ad685d7371e115d6d5f6989c90be3f86fce2965bb121e10f2",
        "3cd16339f2cdcc76167bc7419f7569a921d15303ad7686b285359bf59f206aa1",
      ],
      "繁中遊玩.command": [
        "1255afa6572c3f58bffa4d41bb0e75b3805d181ee2ca7725330335be5cbb2c48",
        "0aff6e5b51fed645c44ce5147264183b6c386423868ad5002d3108a3cfff28e6",
        "cfcf8c512886ab4c10728d8cc3f07049b361ec889a311b58becef65c5b4e12ed",
      ],
      "還原並啟動.command": [
        "7bf055cb79dcbda8919c84208081a76f730b08890d2af227cb6a26c2f0f34fe5",
        "f5b01d39a3628fb5931228240710a0da303c9f280a30349c7bb106aaa3e4ebef",
        "936428623304d25d04eee314c4912eebb7ded20ef957a68889121e53e9554471",
      ],
    ]
    guard type(of: root.appendingPathComponent("apply.mjs")) == S_IFREG,
          type(of: root.appendingPathComponent("lib/diagnose.mjs")) == S_IFREG else { return }
    for (name, hashes) in legacy {
      let url = root.appendingPathComponent(name)
      guard type(of: url) == S_IFREG,
            let attributes = try? fm.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? NSNumber, size.intValue <= 64 * 1024,
            let data = try? Data(contentsOf: url) else { continue }
      let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      if hashes.contains(hash) {
        try? fm.removeItem(at: url)
      }
    }
  }

  struct RollbackError: LocalizedError {
    let backup: URL
    let cause: String
    var errorDescription: String? {
      "更新失敗，部分檔案無法自動還原。備份保留在：\(backup.path)\n原因：\(cause)"
    }
  }

  static func install(package: URL, root: URL, work: URL) throws {
    let items = try walk(package)
    var directories: [String] = []
    var replacements: [Item] = []
    for item in items {
      if item.relative.hasPrefix(appName + "/") { continue }
      if item.relative == appName {
        guard item.isDirectory else { throw UpdateError("更新內容中的啟動器無效。") }
        replacements.append(item)
      } else if item.isDirectory {
        directories.append(item.relative)
      } else if item.relative != "VERSION.txt" {
        replacements.append(item)
      }
    }
    guard let version = items.first(where: { $0.relative == "VERSION.txt" && !$0.isDirectory }) else {
      throw UpdateError("更新內容缺少版本資訊。")
    }
    replacements.append(version)

    for directory in directories {
      try checkDestination(root: root, relative: directory, directory: true)
    }
    for item in replacements {
      try checkDestination(root: root, relative: item.relative, directory: item.isDirectory)
    }

    let backupRoot = work.appendingPathComponent("backup", isDirectory: true)
    try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)

    struct Change {
      let destination: URL
      var backup: URL?
      var installed = false
      var createdDirectory = false
    }
    var changes: [Change] = []

    do {
      for directory in directories {
        let destination = root.appendingPathComponent(directory, isDirectory: true)
        if type(of: destination) == nil {
          try fm.createDirectory(at: destination, withIntermediateDirectories: false)
          changes.append(Change(destination: destination, createdDirectory: true))
        }
      }
      for (index, item) in replacements.enumerated() {
        let destination = root.appendingPathComponent(item.relative)
        try checkDestination(root: root, relative: item.relative, directory: item.isDirectory)
        var change = Change(destination: destination)
        if type(of: destination) != nil {
          let backup = backupRoot.appendingPathComponent(String(index))
          try fm.moveItem(at: destination, to: backup)
          change.backup = backup
        }
        changes.append(change)
        try fm.moveItem(at: item.url, to: destination)
        changes[changes.count - 1].installed = true
      }
    } catch {
      var rollbackFailed = false
      for change in changes.reversed() {
        do {
          if change.createdDirectory || change.installed {
            try fm.removeItem(at: change.destination)
          }
          if let backup = change.backup {
            try fm.moveItem(at: backup, to: change.destination)
          }
        } catch {
          rollbackFailed = true
        }
      }
      if rollbackFailed {
        throw RollbackError(backup: backupRoot, cause: error.localizedDescription)
      }
      throw error
    }
  }
}

final class UpdateDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  private let destination: URL
  private let expectedSize: Int64
  private let onProgress: @Sendable (Int) -> Void
  private var continuation: CheckedContinuation<Void, Error>?
  private var saved = false
  private var failure: Error?
  private var lastPercent = -1

  init(destination: URL, expectedSize: Int64, onProgress: @escaping @Sendable (Int) -> Void) {
    self.destination = destination
    self.expectedSize = expectedSize
    self.onProgress = onProgress
  }

  func start(_ url: URL) async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      continuation = c
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForRequest = 30
      config.timeoutIntervalForResource = 900
      config.requestCachePolicy = .reloadIgnoringLocalCacheData
      let queue = OperationQueue()
      queue.maxConcurrentOperationCount = 1
      let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
      var request = URLRequest(url: url)
      request.setValue("PoE2-Mac-ZhHant-Launcher", forHTTPHeaderField: "User-Agent")
      session.downloadTask(with: request).resume()
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(request.url?.scheme == "https" ? request : nil)
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    if totalBytesWritten > expectedSize {
      failure = UpdateError("下載的更新檔大小不符。")
      downloadTask.cancel()
      return
    }
    let percent = Int(totalBytesWritten * 100 / max(expectedSize, 1))
    if percent != lastPercent {
      lastPercent = percent
      onProgress(percent)
    }
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    do {
      guard let response = downloadTask.response as? HTTPURLResponse,
            response.statusCode == 200, response.url?.scheme == "https" else {
        throw UpdateError("無法下載更新檔，請稍後再試。")
      }
      try FileManager.default.moveItem(at: location, to: destination)
      saved = true
    } catch {
      failure = error
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let c = continuation
    continuation = nil
    session.finishTasksAndInvalidate()
    if let error = failure ?? error {
      c?.resume(throwing: error)
    } else if saved {
      c?.resume()
    } else {
      c?.resume(throwing: UpdateError("下載更新檔未完成。"))
    }
  }
}

final class UpdateDirectoryLock {
  private let fd: Int32

  init(_ root: URL) throws {
    let descriptor = open(root.path, O_RDONLY)
    guard descriptor >= 0 else { throw UpdateError("無法存取工具資料夾。") }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      close(descriptor)
      throw UpdateError("另一個啟動器正在更新這個工具資料夾。")
    }
    fd = descriptor
  }

  deinit {
    flock(fd, LOCK_UN)
    close(fd)
  }
}

@MainActor
final class LauncherUpdater: ObservableObject {
  static let shared = LauncherUpdater()

  enum Phase: Equatable {
    case idle
    case checking
    case downloading(Int)
    case installing
    case restarting
  }

  nonisolated(unsafe) static var installationInProgress = false
  nonisolated(unsafe) static var downloadDirectory: URL?

  @Published private(set) var phase: Phase = .idle {
    didSet { Self.installationInProgress = phase == .installing }
  }
  @Published private(set) var available: AvailableUpdate?
  private var started = false
  private var presenting = false
  private let models = NSHashTable<LauncherModel>.weakObjects()

  var isUpdating: Bool {
    switch phase {
    case .downloading, .installing, .restarting: return true
    default: return false
    }
  }

  var buttonTitle: String {
    switch phase {
    case .checking: return "檢查中…"
    case .downloading(let percent): return "下載中 \(percent)%"
    case .installing: return "安裝中…"
    case .restarting: return "重新啟動中…"
    case .idle:
      if let available { return "更新至 \(available.version.text)" }
      return "更新"
    }
  }

  func register(_ model: LauncherModel) {
    models.add(model)
  }

  func checkOnStartup(_ model: LauncherModel) {
    register(model)
    guard !started else { return }
    started = true
    if let root = model.rootForUpdate() {
      UpdateInstaller.removeLegacyCommands(at: root)
    }
    Task { await check(model, manual: false) }
  }

  func manualCheck(_ model: LauncherModel) {
    register(model)
    guard phase == .idle, !presenting else { return }
    Task { await check(model, manual: true) }
  }

  private func fetchReleases() async throws -> Data {
    let url = URL(string: "https://api.github.com/repos/\(UpdateInstaller.repository)/releases?per_page=30")!
    var request = URLRequest(url: url)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.timeoutInterval = 15
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("PoE2-Mac-ZhHant-Launcher", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw UpdateError("無法取得版本資訊。")
    }
    if http.statusCode == 403 || http.statusCode == 429 {
      throw UpdateError("GitHub 暫時限制了檢查次數，請稍後再試。")
    }
    guard http.statusCode == 200 else {
      throw UpdateError("無法取得版本資訊（HTTP \(http.statusCode)）。")
    }
    return data
  }

  private func check(_ model: LauncherModel, manual: Bool) async {
    guard phase == .idle, !presenting else { return }
    phase = .checking
    do {
      let root = model.rootForUpdate()
      guard let current = UpdateInstaller.installedVersion(at: root) else {
        throw UpdateError("無法讀取目前的啟動器版本。")
      }
      let data = try await fetchReleases()
      let update = try UpdateInstaller.selectUpdate(from: data, current: current)
      available = update
      phase = .idle

      if let update {
        if !manual {
          await waitUntilPresentable()
        }
        guard phase == .idle, !presenting else { return }
        offer(update, current: current, model: model)
      } else if manual {
        show("目前已是最新版本", detail: "目前版本：\(current.text)")
      }
    } catch {
      phase = .idle
      if manual {
        show("檢查更新失敗", detail: error.localizedDescription, warning: true)
      }
    }
  }

  private func waitUntilPresentable() async {
    while true {
      let busy = models.allObjects.contains { $0.isRunning || $0.showingCustom }
      let modal = NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
      if !busy && !modal { return }
      try? await Task.sleep(nanoseconds: 700_000_000)
    }
  }

  private func offer(_ update: AvailableUpdate, current: LauncherVersion, model: LauncherModel) {
    presenting = true
    let alert = NSAlert()
    alert.messageText = "發現新版本 \(update.version.text)"
    var details = ["目前版本：\(current.text)"]
    if !update.title.isEmpty && update.title != update.tag {
      details.append("更新內容：\(update.title)")
    }
    details.append("啟動器會自動下載並安裝更新，完成後重新開啟。已儲存的自訂設定會保留。")
    alert.informativeText = details.joined(separator: "\n\n")
    alert.alertStyle = .informational
    alert.addButton(withTitle: "立即更新")
    alert.addButton(withTitle: "稍後")
    let response = alert.runModal()
    presenting = false
    if response == .alertFirstButtonReturn {
      Task { await perform(update, model: model) }
    }
  }

  private func show(_ title: String, detail: String, warning: Bool = false) {
    presenting = true
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.alertStyle = warning ? .warning : .informational
    alert.addButton(withTitle: "好")
    alert.runModal()
    presenting = false
  }

  private func setWindowsClosable(_ closable: Bool) {
    for window in NSApp.windows {
      window.standardWindowButton(.closeButton)?.isEnabled = closable
    }
  }

  private func perform(_ update: AvailableUpdate, model: LauncherModel) async {
    guard phase == .idle else { return }
    guard !models.allObjects.contains(where: { $0.isRunning || $0.showingCustom }) else {
      show("暫時無法更新", detail: "請等目前的操作完成後，再按右上角的更新按鈕。", warning: true)
      return
    }
    guard let root = model.rootForUpdate(prompt: true)?.resolvingSymlinksInPath() else {
      show("找不到工具資料夾", detail: "請從完整工具資料夾開啟啟動器後再更新。", warning: true)
      return
    }

    var work: URL?
    var lock: UpdateDirectoryLock?
    var preserveBackup = false
    phase = .downloading(0)
    for item in models.allObjects {
      item.setUpdateStatus("下載更新 \(update.version.text)")
    }

    do {
      lock = try UpdateDirectoryLock(root)
      try UpdateInstaller.checkRunningTools()
      guard let current = UpdateInstaller.installedVersion(at: root), update.version > current else {
        throw UpdateError("這個工具資料夾已經是相同或較新的版本，請重新檢查更新。")
      }
      let directory = root.appendingPathComponent(".poe2-update.\(UUID().uuidString)", isDirectory: true)
      do {
        try FileManager.default.createDirectory(
          at: directory, withIntermediateDirectories: false,
          attributes: [.posixPermissions: 0o700]
        )
      } catch {
        throw UpdateError("無法寫入工具資料夾：\(root.path)\n\(error.localizedDescription)")
      }
      work = directory
      Self.downloadDirectory = directory
      let zip = directory.appendingPathComponent("download.zip")
      model.appendUpdateLog("—— 開始下載更新：\(update.version.text) ——")

      let downloader = UpdateDownload(destination: zip, expectedSize: update.size) { [weak self] percent in
        Task { @MainActor in
          guard let self, case .downloading = self.phase else { return }
          self.phase = .downloading(percent)
        }
      }
      try await downloader.start(update.url)

      Self.downloadDirectory = nil
      phase = .installing
      setWindowsClosable(false)
      for item in models.allObjects {
        item.setUpdateStatus("安裝更新 \(update.version.text)")
      }
      model.appendUpdateLog("下載完成，正在驗證並安裝更新…")

      try await Task.detached(priority: .userInitiated) {
        let package = try UpdateInstaller.prepare(zip: zip, work: directory, update: update)
        try UpdateInstaller.checkRunningTools()
        try UpdateInstaller.install(package: package, root: root, work: directory)
      }.value

      model.rememberUpdatedRoot(root)
      try? FileManager.default.removeItem(at: directory)
      work = nil
      available = nil
      phase = .restarting
      model.appendUpdateLog("更新完成，正在重新開啟啟動器…")

      let app = root.appendingPathComponent(UpdateInstaller.appName)
      let helper = Process()
      helper.executableURL = URL(fileURLWithPath: "/bin/sh")
      helper.arguments = [
        "-c",
        "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
        "poe2-update",
        String(ProcessInfo.processInfo.processIdentifier),
        app.path,
      ]
      helper.currentDirectoryURL = URL(fileURLWithPath: "/tmp")
      helper.standardInput = FileHandle.nullDevice
      helper.standardOutput = FileHandle.nullDevice
      helper.standardError = FileHandle.nullDevice
      do {
        try helper.run()
      } catch {
        setWindowsClosable(true)
        show("更新已完成", detail: "請關閉並重新開啟啟動器，以使用新版本。")
        NSApp.terminate(nil)
        return
      }
      lock = nil
      NSApp.terminate(nil)
    } catch {
      Self.downloadDirectory = nil
      if error is UpdateInstaller.RollbackError { preserveBackup = true }
      if let work, !preserveBackup {
        try? FileManager.default.removeItem(at: work)
      }
      lock = nil
      phase = .idle
      setWindowsClosable(true)
      for item in models.allObjects {
        item.finishUpdateWithError()
      }
      model.appendUpdateLog("更新失敗：\(error.localizedDescription)", error: true)
      show("更新失敗", detail: error.localizedDescription, warning: true)
    }
    _ = lock
  }
}
