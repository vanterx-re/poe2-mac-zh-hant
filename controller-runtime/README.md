# PoE2 一鍵繁中 — 手把執行期

arm64 注入函式庫：在不修改遊戲檔案的前提下，透過 `DYLD_INSERT_LIBRARIES` 與 Steam 啟動參數載入。

**授權與來源：** 核心注入程式碼衍生自 [Hoipang/poe2-mac-controller](https://github.com/Hoipang/poe2-mac-controller)（MIT）。請見 [`ATTRIBUTION-poe2-mac-controller.md`](ATTRIBUTION-poe2-mac-controller.md) 與 [`LICENSE-poe2-mac-controller.txt`](LICENSE-poe2-mac-controller.txt)。啟動器整合程式在倉庫上層 `lib/controller/` 與 Swift UI，與上游分開維護。

- **簽章：** `tools/zh_gen_sigs.py` 從本機 PoE 2 執行檔產生 `src/poe2zh_sigs.h`（目前種子對應 build **335119**；官網 **335043** 與相同簽章解析相容）。
- **支援檢查：** `verify` 對 Mach-O 做完整目標解析；失敗則函式庫不安裝 hook。
- **建置：** `make -C controller-runtime` 或 `scripts/build-controller-runtime.sh`。

遊戲更新後若 verify 失敗，請用新執行檔重跑 `make sigs` 並更新種子後再建置。