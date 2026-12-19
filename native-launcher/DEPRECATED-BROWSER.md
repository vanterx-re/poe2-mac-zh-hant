# 已棄用：瀏覽器啟動器

舊版「本機 HTTP + 瀏覽器」啟動器（`launcher-server.mjs`、`launcher.html`、`launcher.css`、`launcher.js`）已自本倉庫移除。

請改用資料夾內的 **`PoE2一鍵繁中啟動器.app`**（或雙擊 `啟動器.command`）。**不開瀏覽器、不跑本機 HTTP 服務。**

若需從原始碼重建 App：

```sh
./native-launcher/build.sh
```

需要 Xcode Command Line Tools（`swiftc`）。既有 `繁中遊玩.command` / `還原並啟動.command` 行為不變。
