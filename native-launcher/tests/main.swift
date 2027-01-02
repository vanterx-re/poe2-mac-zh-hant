import Foundation

var failures = 0
func check(_ name: String, _ condition: Bool) {
  if !condition {
    failures += 1
    fputs("FAIL: \(name)\n", stderr)
  }
}

let home = "/Users/tester"
let steamDir = "\(home)/Library/Application Support/Steam/steamapps/common/Path of Exile 2"
let steamApp = "\(steamDir)/PathOfExileClient.app"
let standaloneDir = "\(home)/Library/Application Support/Path of Exile 2"
let standaloneApp = "\(standaloneDir)/Path of Exile 2.app"
let applicationsApp = "/Applications/Path of Exile 2.app"

// 1. Steam only
let steamOnlyInstall = GameInstall(edition: .steam, path: steamDir)
let resSteamOnly = GameInstallFinder.resolveGamepadGamePaths(
  installs: [steamOnlyInstall],
  current: steamOnlyInstall,
  home: home,
  fileExists: { $0 == steamApp }
)
check("steam-only detects steamOnly summary and exact PathOfExileClient.app path",
  resSteamOnly.summary == .steamOnly
  && resSteamOnly.headline == "偵測到 Steam 版"
  && resSteamOnly.entries.count == 1
  && resSteamOnly.primaryEntry?.edition == .steam
  && resSteamOnly.primaryEntry?.appPath == steamApp
  && resSteamOnly.primaryEntry?.exists == true
  && resSteamOnly.primaryEntry?.isPrimary == true
  && (resSteamOnly.primaryEntry?.alternatePathNote?.contains("Steam.app") ?? false))

// 2. Custom Steam library path
let externalSteamDir = "/Volumes/Games/SteamLibrary/steamapps/common/Path of Exile 2"
let externalSteamApp = "\(externalSteamDir)/PathOfExileClient.app"
let externalSteamInstall = GameInstall(edition: .steam, path: externalSteamDir)
let resCustomSteam = GameInstallFinder.resolveGamepadGamePaths(
  installs: [externalSteamInstall],
  current: externalSteamInstall,
  home: home,
  fileExists: { $0 == externalSteamApp }
)
check("custom Steam library resolves external PathOfExileClient.app path",
  resCustomSteam.summary == .steamOnly
  && resCustomSteam.primaryEntry?.appPath == externalSteamApp
  && resCustomSteam.primaryEntry?.exists == true)

// 3. Standalone only (Application Support)
let standaloneInstall = GameInstall(edition: .standalone, path: standaloneDir)
let resStandaloneSupport = GameInstallFinder.resolveGamepadGamePaths(
  installs: [standaloneInstall],
  current: standaloneInstall,
  home: home,
  fileExists: { $0 == standaloneApp }
)
check("standalone-only detects Application Support Path of Exile 2.app",
  resStandaloneSupport.summary == .standaloneOnly
  && resStandaloneSupport.headline == "偵測到官網版（獨立版）"
  && resStandaloneSupport.entries.count == 1
  && resStandaloneSupport.primaryEntry?.edition == .standalone
  && resStandaloneSupport.primaryEntry?.appPath == standaloneApp
  && resStandaloneSupport.primaryEntry?.exists == true
  && resStandaloneSupport.primaryEntry?.alternatePathNote == nil)

// 4. Standalone only (/Applications fallback when install folder app is absent)
let resStandaloneApplications = GameInstallFinder.resolveGamepadGamePaths(
  installs: [],
  current: nil,
  home: home,
  fileExists: { $0 == applicationsApp }
)
check("standalone-only falls back to /Applications/Path of Exile 2.app when present",
  resStandaloneApplications.summary == .standaloneOnly
  && resStandaloneApplications.entries.count == 1
  && resStandaloneApplications.primaryEntry?.appPath == applicationsApp
  && resStandaloneApplications.primaryEntry?.exists == true)

// 5. Both installed — Steam active as primary
let resBothSteamPrimary = GameInstallFinder.resolveGamepadGamePaths(
  installs: [standaloneInstall, steamOnlyInstall],
  current: steamOnlyInstall,
  home: home,
  fileExists: { $0 == steamApp || $0 == standaloneApp || $0 == applicationsApp }
)
check("both installed with Steam active lists Steam first as primary and keeps Standalone available",
  resBothSteamPrimary.summary == .both(primary: .steam)
  && resBothSteamPrimary.entries.count == 2
  && resBothSteamPrimary.entries[0].edition == .steam
  && resBothSteamPrimary.entries[0].isPrimary == true
  && resBothSteamPrimary.entries[0].appPath == steamApp
  && resBothSteamPrimary.entries[1].edition == .standalone
  && resBothSteamPrimary.entries[1].isPrimary == false
  && resBothSteamPrimary.entries[1].appPath == standaloneApp
  && resBothSteamPrimary.entries[1].alternatePathNote != nil)

// 6. Both installed — Standalone active as primary
let resBothStandalonePrimary = GameInstallFinder.resolveGamepadGamePaths(
  installs: [standaloneInstall, steamOnlyInstall],
  current: standaloneInstall,
  home: home,
  fileExists: { $0 == steamApp || $0 == standaloneApp }
)
check("both installed with Standalone active lists Standalone first as primary",
  resBothStandalonePrimary.summary == .both(primary: .standalone)
  && resBothStandalonePrimary.entries.count == 2
  && resBothStandalonePrimary.entries[0].edition == .standalone
  && resBothStandalonePrimary.entries[0].isPrimary == true
  && resBothStandalonePrimary.entries[1].edition == .steam
  && resBothStandalonePrimary.entries[1].isPrimary == false)

// 7. Neither found on disk
let resNeither = GameInstallFinder.resolveGamepadGamePaths(
  installs: [],
  current: nil,
  home: home,
  fileExists: { _ in false }
)
check("neither installed returns standard expected paths for both editions marked non-existent",
  resNeither.summary == .neither
  && resNeither.entries.count == 2
  && resNeither.entries[0].edition == .steam
  && resNeither.entries[0].appPath == steamApp
  && resNeither.entries[0].exists == false
  && resNeither.entries[1].edition == .standalone
  && resNeither.entries[1].appPath == standaloneApp
  && resNeither.entries[1].exists == false)

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
