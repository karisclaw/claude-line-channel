# 安裝到 iPhone

需要 iOS 17 以上的 iPhone、傳輸線、Apple ID（免費的即可）。

免費 Apple ID 簽的 app **7 天後會打不開**，重做一次安裝即可，資料還在。
付費開發者帳號（每年 US$99）則是一年。

**不要先刪除 app 再重裝：刪除會連同所有量測一起刪掉。** 出野外回來先匯出 CSV。

## 方法一：用 Xcode（建議）

1. 從 App Store 安裝 Xcode，打開一次，讓它裝完 iOS 元件。
2. 在「終端機」執行：

   ```sh
   brew install xcodegen
   cd ~/claude-line-channel
   git fetch origin && git checkout claude/ios-joint-attitude-app-qvm9dk && git pull
   cd ios-joint-attitude && xcodegen generate && open JointAttitude.xcodeproj
   ```

   沒有 `brew` 的話先到 https://brew.sh 安裝。
3. Xcode 左側點最上面的 **JointAttitude**，中間選 TARGETS 的 **JointAttitude**，
   打開 **Signing & Capabilities**，在 **Team** 加入並選擇你的 Apple ID。
4. 若顯示 Bundle Identifier 無法使用，改成別的名字，例如 `com.你的名字.jointattitude`。
   之後每次都用同一個，換名字會變成另一個 app，看不到原本的資料。
5. 接上 iPhone，上方裝置選單選你的手機，按 ▶︎。

每次重跑 `xcodegen generate` 之後，步驟 3、4 要再選一次。

## 方法二：不裝 Xcode

CI 每次都會做出一個還沒簽章的安裝檔。

1. 登入 GitHub，打開 repo 的 **Actions**，點最新一次成功的 **GeoStructuralKit**，
   在最下面的 **Artifacts** 下載 `JointAttitude-unsigned-ipa-…`，解壓縮得到 `.ipa`。
2. 用 Sideloadly 之類的工具，把 `.ipa` 以你的 Apple ID 簽章並裝到手機。

這類工具是第三方軟體，需要輸入 Apple ID 密碼。介意的話用方法一，或另外申請一個
專用的 Apple ID。

## 第一次打開之前（兩種方法都要）

1. iPhone「設定 → 隱私權與安全性 → 開發者模式」打開，手機會重新啟動。
   這個選項要接過 Xcode 或裝過一次之後才會出現。
2. 「設定 → 一般 → VPN與裝置管理」，信任你自己的 Apple ID。
3. 打開 app，允許取用位置。沒有位置就算不出真北，app 會停止量測。

## 正式使用之前

拿傾斜儀在同一個面上比對幾次傾角與傾向，最好包含一個陡的面和一個緩的面。

傾角方向的正確性，app 會用重力自動檢查；**傾向（方位）它自己驗證不了**，
只能靠羅盤比對。遠離鋼筋、護欄與車輛，比對前照系統提示做 8 字形校正。
