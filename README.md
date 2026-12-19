# PoE 2 Mac 一鍵繁中（篩選器安全版 · 英文槽）

> **Fork 標記：`1.0.5-english-slot-filter-safe`**（[vanterx-re/poe2-mac-zh-hant](https://github.com/vanterx-re/poe2-mac-zh-hant)；非上游正式 Release）。預設把官方繁中套進**英文語系槽的 UI 表**，啟動 `--language=en-US`；**篩選器／市集名表維持英文**（`baseitemtypes`／`itemclasses`／`mods`／`words`）。NeverSink／FilterBlade 英文條件與市集英文搜尋可並用；選單／任務／詞綴說明偏繁中，**物品基底顯示名多半仍英文**。可用 `--mode japanese-slot` 改回日文槽。

> **使用風險與後果自負。** 這是會修改本機 `Content.ggpk` 的獨立社群工具。GGG 得依使用條款限制帳號存取、停權或終止帳號。若發生帳號處置、檔案損毀或資料遺失，使用者須自行承擔後果。在適用法律允許的範圍內，作者與貢獻者對上述後果的責任予以排除。 [免責聲明](免責聲明.md) · [GGG 官方使用條款](https://www.pathofexile.com/legal/terms-of-use-and-privacy-policy)

上游專案：[ppp753951555/poe2-mac-zh-hant](https://github.com/ppp753951555/poe2-mac-zh-hant)。本 fork 在其基礎上加入英文槽篩選器安全預設、原生 Mac 啟動器，以及啟動器對官方 `PoE2Launcher` 的誤判修正。

## 為什麼是英文槽 + 保留名表

| 做法 | 篩選器 | 市集搜尋 | UI／物品名 |
| --- | --- | --- | --- |
| 上游 v1.0.3+ 全表蓋英文槽 | 壞（英文條件對不上繁中表） | 英文 | 繁中 |
| `1.0.3-filter-safe`（排除 base／class／words，仍蓋 mods） | `HasExplicitMod` 可能壞 | 英文 | 基底偏英文 |
| `1.0.4-filter-safe-ja` 日文槽 | 正常 | **偏日文**（`ja-JP`） | 繁中 |
| **本版英文槽篩選器安全** | 正常（含 mods） | **英文**（`en-US`） | UI 繁中；**基底名英文** |

核心取捨：同一套英文名表不能同時當「繁中顯示」又當「英文 FilterBlade／市集搜尋」來源。

## 下載與使用

適用於搭載 Apple Silicon（M 系列晶片）、執行 macOS 13.5 以上的 Mac，並使用安裝在預設位置的 PoE 2 官方 Mac 獨立版。

### 若已套用日文槽或其他舊版請先還原再套用

1. 關閉遊戲和官方啟動器，雙擊本資料夾 **還原並啟動.command**（或啟動器「還原啟動」）。
2. 關閉官方啟動器後，再雙擊 **繁中遊玩.command**（或「繁中啟動」）。工具會套用英文槽篩選器安全模式並以 `en-US` 啟動。
3. 若直接對舊模式按「繁中遊玩」，本版會自動先還原再重套。

### 圖形啟動器（原生 Mac 視窗）

雙擊 **PoE2一鍵繁中啟動器.app**，或雙擊 **啟動器.command**。**不開瀏覽器、不跑本機 HTTP。** 「還原啟動」＝還原；「繁中啟動」＝套用預設模式並以 `en-US` 啟動。

**未公證／未簽名（adhoc）：** 從網路下載後，第一次開啟常被 Gatekeeper 擋住。請到「系統設定 → 隱私權與安全性」按「強制打開」，或按住 Control 點擊 App／`.command` 再選打開。

### 首次安裝

1. 用官方啟動器完成遊戲更新，再關閉遊戲和啟動器。
2. 保留整個工具資料夾（需含 `runtime/node`、`apply.mjs`、啟動器）。
3. 雙擊 **繁中遊玩.command**。若官方啟動器顯示 **Launch**，按下即可進入遊戲。

預期：選單／任務／詞綴說明偏繁中；物品基底／Class／詞綴短名偏英文；英文線上篩選器與市集英文名搜尋應可對上。

進階：終端機可 `runtime/node apply.mjs --mode japanese-slot --play` 改用日文槽（市集可能日文）。

### 還原與遊戲更新

關閉遊戲和啟動器 → **還原並啟動.command** → 等官方更新完關閉啟動器 → 再 **繁中遊玩.command**。詳見[使用說明](使用說明.txt)。

### 更新本工具（請勿連上游）

**請不要**雙擊「更新工具.command」去抓**上游** `ppp753951555/poe2-mac-zh-hant` 的 Release——會覆蓋掉本 fork 的篩選器安全邏輯與原生啟動器。本 fork 的「更新工具」**預設已停用**；請改從本倉庫 Releases 手動下載完整 ZIP：

https://github.com/vanterx-re/poe2-mac-zh-hant/releases

進階（風險自負、且須確認來源為本 fork）：`POE2_ZH_UPDATE_ALLOW=1` 才會啟用下載覆蓋；預設 URL 指向本 fork，並會拒絕上游網址。

## 原始碼與授權

Release ZIP 應附 Apple Silicon 版 Node.js 和原生 GGPK 檔案操作工具。Node.js、`ooz-wasm` 的版本、來源與授權見 [內附軟體與原始碼](source/來源.md)。從原始碼重建啟動器見 [native-launcher/README.md](native-launcher/README.md)。
