# SCV-Water-Emulator

SCV 智慧用水系統的 Flutter 用水模擬器 / Digital Twin demo。App 內建一組
虛擬感測器、閥門與規則引擎（`TwinState` / `TwinEngine`，全部在
`lib/main.dart`），可以切換預設情境或手動調整參數，並把模擬讀數寫入
Cloud Firestore，供 [SCV-Water-Dashboard](https://github.com/min20120907/SCV-Water-Dashboard)
顯示。它模擬的是「一台裝置」的行為，不是真實硬體的控制程式。

> [!WARNING]
> **啟動即寫入正式 Firestore，沒有暫停按鈕。**
> App 一開啟就載入「清晨花園澆灌」情境（流量 4 L/min）並啟動模擬迴圈；
> 只要流量 > 0，每 3 秒就往 Firestore 新增一筆文件，約 20 筆/分鐘
> （約 28,800 筆/天/實例）。配對碼預設是 `DEMO_01`（或上次儲存的值），
> 程式沒有 emulator / staging 切換，也沒有寫入上限或 TTL。
> 詳見 [issue #5](https://github.com/min20120907/SCV-Water-Emulator/issues/5)
> 與 [issue #2](https://github.com/min20120907/SCV-Water-Emulator/issues/2)。
>
> - **不要把真實裝置的 device ID 填進配對碼**，否則模擬資料會污染該裝置的讀數串流。
> - 配對碼沒有格式驗證，直接當 Firestore document ID 使用；含 `/` 等字元時寫入會失敗，
>   但錯誤只會 `debugPrint`，UI 仍可能顯示「上傳中」（該狀態只看流量是否 > 0）。
> - 想停止寫入只能關閉 App、把流量滑桿歸零，或清空配對碼欄位。

## 功能

- **Demo 情境選擇**：下拉選單切換情境，切換時狀態重置並套用該情境的初始值（見下表）。
- **系統狀態 / 警報**：顯示規則引擎目前的 alert 文字，依嚴重程度變色
  （CRITICAL/LEAK 紅色、ALERT/FAULT 橘色、NORMAL 綠色、其他青色）。
- **閥門控制（1 進 2 出）**：水源總閘 Valve IN、廚房/浴室 Valve 1（淨水）、
  花園/沖廁/回收 Valve 2，附即時流量、累計用水、廚房今日用量（額度 40 L）、水箱水位。
- **虛擬感測器**：氣溫（-5～45 °C）、土壤濕度、水箱水位、TDS（0～500 ppm）、
  相對濕度、流量（0～15 L/min）滑桿，以及降雨、漏水開關；調整後立即重新評估規則。
- **全天運作時間軸**：靜態說明卡（06:00 花園檢查、08:00 早餐、12:30 高溫檢查、
  15:00 水位檢查、19:00 沐浴洗衣、23:00 夜間守護），僅供展示，不驅動模擬。
- **配對碼（DEVICE ID）**：輸入後自動存入 SharedPreferences（key `emu_pairing_code`），
  下次啟動沿用；未存過時預設 `DEMO_01`。

模擬迴圈每 1 秒 tick 一次：模擬時鐘前進 1 分鐘，水箱水位、土壤濕度、
累計用水與廚房用量依閥門與流量更新（跨日 00:00 時廚房用量歸零），
再重新評估規則。

### 情境一覽

共 17 個選項（編號 11 在程式中不存在）：

| ID | 名稱 | 初始狀態重點 |
| --- | --- | --- |
| `manual` | 手動模式 (Manual) | 預設值：06:00、水位 45%、土壤 22%、TDS 120 ppm、閥門全關 |
| `good_water` | S1 正常供水 (Filter & Deliver) | TDS 85 ppm，IN + V1 開，流量 4 L/min |
| `poor_water_divert` | S2 水質分流 (Poor Water → V2) | TDS 385 ppm，V1 關、V2 開，流量 2.5 L/min |
| `filter_flush` | S3 濾芯自動反洗 (30–60s → V2) | IN + V2 開，流量 3.5 L/min（僅初始狀態，不會自動結束反洗） |
| `filter_replacement` | S4 濾芯更換警示 (Flow ↓) | 流量 0.2 L/min，FAULT 警報 |
| `water_saving_reuse` | S5 中水回收 (Reuse Tank) | V2 開，流量 2.0 L/min |
| `morning_garden` | 1 清晨花園澆灌 | 土壤 22%、無雨，V2 開，流量 4 L/min（**啟動預設情境**） |
| `hot_afternoon` | 2 炎熱午後 | 12:30、35 °C、土壤 18%，順延澆灌警報 |
| `rainy_morning` | 3 雨天清晨 | 降雨中、土壤 68%，澆灌抑制 |
| `afternoon_cooking` | 4 午後廚房烹飪 | 16:00，V1 開，流量 3 L/min |
| `evening_shower` | 5 傍晚沐浴洗衣 | 19:00，V1 開，流量 8 L/min |
| `tank_low_refill` | 6 水箱低水位補水 | 水位 4%，自動補水，IN 開，流量 5 L/min |
| `tank_nearly_full` | 7 水箱接近滿水位 | 水位 65%，自動補水開啟狀態下觸發停止補水 |
| `overnight_leak` | 8 夜間漏水偵測 | 02:30、漏水 WET、流量 0.3 L/min，觸發關閉總閘 |
| `damp_cupboard` | 9 儲水間濕氣/漏水 | 相對濕度 95%、漏水 WET、流量 0.5 L/min |
| `cold_weather` | 10 寒潮結冰保護 | 05:00、-1 °C，結冰風險警報 |
| `excessive_use` | 12 異常大量用水 | V1 開，流量 12 L/min，異常流量警報 |

### 規則引擎（`TwinEngine.evaluate`）

安全規則優先於排程，評估順序大致如下：

1. **漏水**：立即關閉 Valve IN 與自動補水，CRITICAL 警報並停止後續評估。
2. **水箱水位**：≤ 5% 自動開啟補水（IN 開）；≥ 60% 且自動補水開啟時停止補水（IN 關）。
3. **水質分流**：TDS > 300 ppm 且 V1 開啟時，關 V1、開 V2 分流。
4. **異常流量**：流量 > 1 L/min 但三個閥門都沒開時發出 WARNING。
5. **降雨抑制**：`morning_garden` 情境中降雨時關閉 V2、取消澆灌。
6. **結冰保護**：氣溫 < 2 °C 且目前無其他警報時發出 FREEZING_RISK。
7. **異常大量用水**：流量 > 10 L/min 時發出 EXCESSIVE_FLOW。
8. **廚房每日額度**：廚房累計 > 40 L 且目前無其他警報時提醒節水（不斷水）。

## 在 SCV 系統中的位置

```text
SCV-Water-Emulator（本 repo，產生模擬讀數）
        │  每 3 秒（流量 > 0 時）新增一筆文件
        ▼
Cloud Firestore：readings/{配對碼}/stream/{自動 ID}
        │
        ▼
SCV-Water-Dashboard（讀取並顯示）
```

- **配對碼就是 device ID**：Firestore 路徑中的 `{配對碼}` 是文件 ID，
  Dashboard 要看哪台「裝置」，就讀對應配對碼底下的 `stream` 子集合。
- [SCV-Water-Services](https://github.com/min20120907/SCV-Water-Services)
  使用另一套 twin schema 欄位名（例如 `water_level_pct`、`tds_ppm`、
  `flow_rate_lpm`），與本 App 寫入的 `twin_*` 欄位不同，兩邊尚未對齊
  （[issue #2](https://github.com/min20120907/SCV-Water-Emulator/issues/2)）。
- [scv.github.io](https://github.com/min20120907/scv.github.io) 是專案的公開網站 repo。

### 寫入的欄位

每筆文件包含舊版 4 個流量欄位（供舊儀表板讀取）與完整 twin 狀態：

| 欄位 | 內容 |
| --- | --- |
| `kitchen_flow` | V1 開啟時為流量換算值，否則 0（單位見下方注意） |
| `toilet_flow` | V2 開啟時為流量換算值，否則 0（單位見下方注意） |
| `shower_flow` / `bathtub_flow` | 恆為 0 |
| `twin_time` | 模擬時鐘（`HH:mm`） |
| `twin_water_level` / `twin_soil` / `twin_humidity` | 水箱水位 / 土壤濕度 / 相對濕度（%） |
| `twin_temp` / `twin_tds` | 氣溫（°C）/ TDS（ppm） |
| `twin_rain` / `twin_leak` | 降雨 / 漏水（bool） |
| `twin_valve_in` / `twin_valve_1` / `twin_valve_2` | 三個閥門狀態（bool） |
| `twin_scenario` / `twin_alert` | 情境 ID / 警報文字 |
| `twin_kitchen_liters` | 廚房今日累計（L） |
| `timestamp` | Firestore server timestamp |

> [!IMPORTANT]
> **單位不一致**：UI 顯示流量單位是 L/min，但 `kitchen_flow` / `toilet_flow`
> 寫入的是 mL/s（`flow * 1000 / 60`），欄位名沒有標出單位。若讀取端把這兩個
> 欄位當 L/min，會放大約 16.7 倍。修正方向（改回 L/min 或欄位改名
> `*_ml_per_s`）見 [issue #2](https://github.com/min20120907/SCV-Water-Emulator/issues/2)。

## 安裝與執行

需求：Flutter SDK（`pubspec.yaml` 要求 Dart SDK `^3.9.2`；CI 目前固定
Flutter 3.38.9）。執行前請先讀上方警告——App 啟動就會開始寫入 Firestore。

```bash
flutter pub get
flutter run                 # 已連接的裝置/模擬器
flutter run -d chrome       # Web（開發模式）
```

主要相依（`pubspec.yaml`）：`firebase_core ^2.27.2`、
`cloud_firestore ^4.15.10`、`shared_preferences ^2.5.3`、
`flutter_riverpod ^2.5.1`（目前 `lib/main.dart` 未實際使用）、
`cupertino_icons ^1.0.8`；dev 相依為 `flutter_test`、`flutter_lints ^5.0.0`。

### Web 建置與本機伺服器

```bash
flutter build web
python3 tool/serve_web.py --dir build/web --port 8899
# 開啟 http://localhost:8899
```

`tool/serve_web.py` 是給建置後 Web 版用的靜態伺服器（`--port` 預設 8899、
`--bind` 預設 `0.0.0.0`、`--dir` 預設目前目錄）。它用
`ThreadingHTTPServer` 處理 Flutter Web 載入時的大量平行請求，並加上
COOP/COEP 標頭讓頁面 cross-origin isolated（CanvasKit 的 skwasm 版需要
`SharedArrayBuffer`），同時送 `Cache-Control: no-store` 避免 service worker
供應舊版。注意 cross-origin isolation 下，`web/canvaskit/` 必須由同源供應。

### 平台

repo 內有 android / ios / macos / windows / linux / web 六個平台目錄。
`firebase.json` 目前只列了 android、ios、macos、web、windows 的 Firebase
設定，**沒有 linux**；在 Linux 上執行前請先確認 `lib/firebase_options.dart`
是否支援該平台。CI 目前只建置 android、windows、linux（見下節）。

## 設定

- **配對碼**：在 App 底部「DEVICE ID (配對碼)」欄位輸入，自動儲存；
  它同時是 Firestore 的 device document ID。請用專屬的 demo 代號，
  不要用真實裝置 ID（見上方警告）。
- **Firebase 專案**：設定寫死在 repo 內——`firebase.json`、
  `lib/firebase_options.dart`（啟動時以 `DefaultFirebaseOptions.currentPlatform`
  初始化）與 `android/app/google-services.json`。程式沒有環境切換開關，
  連到的就是設定檔指向的專案；要換專案需重新產生這些設定檔
  （例如用 FlutterFire CLI 重新設定）。
- **金鑰注意**：公開 repo 內仍含 Firebase web API key，輪替待處理，
  見 [issue #1](https://github.com/min20120907/SCV-Water-Emulator/issues/1)。
  請勿把金鑰原文貼到 issue 或其他公開場合。

## CI

`.github/workflows/build.yml` 在 push / PR 到 `main` 時執行：
矩陣為 android（ubuntu + JDK 17）、windows、linux（ubuntu，另裝 GTK 等
建置相依），Flutter 固定 3.38.9 stable，步驟為 `flutter pub get` →
`flutter test` → 各平台 release 建置，產物以 artifact 上傳（保留 7 天）。

iOS / macOS 目前被排除在矩陣外：workflow 註解說明
`cloud_firestore 4.15.10` 綁的舊版 Firebase pods（BoringSSL-GRPC）在
新版 macOS runner 的 Xcode 16 上建置失敗，需等 Firebase SDK 升級後再加回。

## 測試

```bash
flutter test
```

`test/widget_test.dart` 目前是 4 個 `TwinEngine` 情境單元測試
（清晨澆灌開 V2、漏水隔離總閘、低水位自動補水、step 推進時鐘並累計用量），
不啟動 Firebase、也不 pump 整個 App UI。

## 專案結構

```text
lib/
  main.dart              # 全部邏輯：TwinState/TwinEngine 規則引擎 + UI + Firestore 寫入
  firebase_options.dart  # FlutterFire 產生的 Firebase 設定（勿公開貼出金鑰）
tool/
  serve_web.py           # 建置後 Web 版的本機靜態伺服器（COOP/COEP + 多執行緒）
test/
  widget_test.dart       # TwinEngine 情境測試
android/ ios/ macos/ windows/ linux/ web/   # 各平台專案目錄
firebase.json            # FlutterFire 平台設定對照
pubspec.yaml             # 套件名 scv_water_emu、版本 1.0.0+1、相依與 SDK 要求
.github/workflows/build.yml   # CI（android / windows / linux）
```

## 已知限制

- **啟動即寫正式 Firestore、無停止控制**：預設情境流量不為 0，約 20 筆/分鐘
  無上限累積，stream 無 TTL；配對碼未驗證、寫入失敗只 `debugPrint`。
  （[#5](https://github.com/min20120907/SCV-Water-Emulator/issues/5)）
- **欄位與單位未與 Services 對齊**：`kitchen_flow` / `toilet_flow` 是 mL/s
  而非 UI 的 L/min；twin 狀態用 `twin_*` 欄位名，與 Services 的 schema 不同。
  （[#2](https://github.com/min20120907/SCV-Water-Emulator/issues/2)）
- **公開 repo 含 Firebase web API key**，待輪替。
  （[#1](https://github.com/min20120907/SCV-Water-Emulator/issues/1)）
- **情境不會自己結束**：例如清晨澆灌在土壤飽和、水箱見底後流量仍繼續計，
  沒有終止條件；反洗情境也只是初始狀態，不會在 30–60 秒後自動停止。
- **警報狀態機只設定、不主動清除**：部分警報在條件消失後可能殘留，
  或被後續規則覆寫；漏水時提早 return，其他規則不會再評估。
- **統計口徑粗糙**：V1 的流量全數計入廚房今日額度（沐浴情境也算廚房）；
  閥門全關時的漏水流量不計入累計用水。模擬時間基準也不一致
  （每 tick 時鐘 +1 分鐘，但水位/土壤/用量用 dt=1 秒的公式更新）。
- **Android release 用 debug 簽章**：`android/app/build.gradle.kts` 的
  release buildType 仍指向 debug signing config，applicationId 也是範本值
  `com.example.scv_water_emu`，不適合直接上架或正式散布。
- **Linux 無 Firebase 設定**：`firebase.json` 未列 linux（見「平台」節）。
- **iOS / macOS CI 暫停**：等 Firebase SDK 升級後再加回矩陣（見「CI」節）。

## 相關 repo

- [SCV-Water-Dashboard](https://github.com/min20120907/SCV-Water-Dashboard) — 讀取 Firestore 讀數的儀表板
- [SCV-Water-Services](https://github.com/min20120907/SCV-Water-Services) — 後端服務與 twin schema
- [scv.github.io](https://github.com/min20120907/scv.github.io) — 專案公開網站
