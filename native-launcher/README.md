# 原生啟動器（SwiftUI）

建置產物：工具資料夾內的 `PoE2一鍵繁中啟動器.app`。

```sh
./build.sh
```

需要 Apple Silicon Mac 與 Xcode Command Line Tools（`swiftc`）。App 會在與 `.app` 同層的資料夾尋找 `runtime/node` 與 `apply.mjs`。
