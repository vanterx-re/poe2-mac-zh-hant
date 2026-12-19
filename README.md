# PoE 2 Mac 一鍵繁中 （物品名稱維持英文為保留市集英文與中文化）

基於hant大大的蓋英文分支,為保留篩選器功能與市集英文,保留物品名稱英文




> **使用風險與後果自負。** 這是會修改本機 `Content.ggpk` 的獨立社群工具。GGG 得依使用條款限制帳號存取、停權或終止帳號。若發生帳號處置、檔案損毀或資料遺失，使用者須自行承擔後果。在適用法律允許的範圍內，作者與貢獻者對上述後果的責任予以排除。 [免責聲明](免責聲明.md) · [GGG 官方使用條款](https://www.pathofexile.com/legal/terms-of-use-and-privacy-policy)

## 下載與使用

適用於搭載 Apple Silicon（M 系列晶片）、執行 macOS 13.5 以上的 Mac，並使用安裝在預設位置的 PoE 2 官方 Mac 獨立版。

### 舊版升級請先還原

如果目前還在用舊版的日文覆蓋，請先用舊版工具還原，再升級。

1. 關閉遊戲和官方啟動器，雙擊舊版資料夾裡的 **還原並啟動.command**，還原套用前的 `Content.ggpk`。
2. 等官方啟動器檢查並完成遊戲更新。看到 **Launch** 後，直接關閉啟動器，不用進遊戲。
3. 依目前版本更新工具。
   - **v1.0.2** 玩家請雙擊 **更新工具.command**。
   - **v1.0.1 或更早版本** 的玩家請到 [GitHub Releases](https://github.com/ppp753951555/poe2-mac-zh-hant/releases/latest) 下載新版 ZIP 並完整解壓縮。
   - 如果已經下載並解壓縮新版 ZIP，請直接到第 4 步。
4. 雙擊新版資料夾裡的 **繁中遊玩.command**，將繁中套用到英文語系並啟動遊戲。

### 首次安裝

1. 用官方啟動器完成遊戲更新，再關閉遊戲和啟動器。
2. 到 [GitHub Releases](https://github.com/ppp753951555/poe2-mac-zh-hant/releases/latest) 下載 `PoE2-Mac-ZhHant.zip`，解壓縮後保留整個資料夾。
3. 雙擊 **繁中遊玩.command**。若啟動器顯示 **Launch**，按下即可進入遊戲。

自 v1.0.3 起，工具會把可配對的官方繁中資料表和詞綴說明套用到英文語系。圖片沿用舊版已配對的圖片組，且須有完整的英文配對。已實測用英文名稱 `Goldrim Felt Cap` 搜尋遊戲內市集，結果顯示繁中物品名稱與詞綴。

### 還原與遊戲更新

要切回套用前的語系或更新遊戲，請先關閉遊戲和官方啟動器，再雙擊 **還原並啟動.command**。工具會還原套用前的 `Content.ggpk` 和語系，並開啟官方啟動器檢查更新。若要繼續用繁中，等更新完成後關閉啟動器，再雙擊 **繁中遊玩.command**。詳見[使用說明](使用說明.txt)。

**第一次開啟：** 從瀏覽器下載的檔案，第一次雙擊會被 macOS 擋下，請到「系統設定 → 隱私權與安全性」按「強制打開」。只需對第一個打開的檔案做一次；工具啟動時會解除同一包內附程式（另一個啟動檔、更新工具、`runtime/node`、`lib/ggpk-fileops`）的下載隔離標記，其餘不必再各自核准。

如果已套用繁中，更新工具前請先按上方步驟還原並關閉啟動器。雙擊 **更新工具.command** 即可從 GitHub Releases 下載最新版並就地更新，不必再強制打開。只有更新工具會連網，「繁中遊玩」與「還原並啟動」不連網。

**免強制打開的安裝方式：** 在「終端機」貼上下面這行指令。

```sh
cd ~/Downloads && curl -fLO https://github.com/ppp753951555/poe2-mac-zh-hant/releases/latest/download/PoE2-Mac-ZhHant.zip && unzip -oq PoE2-Mac-ZhHant.zip && open PoE2-一鍵繁中
```

## 原始碼與授權

Release ZIP 已附 Apple Silicon 版 Node.js 和原生 GGPK 檔案操作工具，可直接執行。此儲存庫提供腳本、GGPK 工具的 C 原始碼、`ooz-wasm` 及對應原始碼。Node.js、`ooz-wasm` 的版本、來源與授權檔位置見 [內附軟體與原始碼](source/來源.md)。
