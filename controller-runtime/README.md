# PoE2 一鍵繁中 — 手把執行期

arm64 注入函式庫：在不修改遊戲檔案的前提下，透過 `DYLD_INSERT_LIBRARIES` 與 Steam 啟動參數載入。

- **簽章**：`tools/zh_gen_sigs.py` 從本機已安裝的 PoE 2 執行檔產生 `src/poe2zh_sigs.h`（目前種子位址對應 build **335119**；standalone **335043** 與 Steam 客戶端使用相同簽章解析）。
- **支援檢查**：`build/verify` 對 Mach-O 執行檔做完整目標解析；失敗則函式庫不會安裝任何 hook。
- **建置**：`make -C controller-runtime`，或上層 `scripts/build-controller-runtime.sh`。

遊戲更新後若 verify 失敗，請用新執行檔重新執行 `make sigs` 並更新種子位址後再建置。