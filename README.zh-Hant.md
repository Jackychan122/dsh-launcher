# DSH Launcher

[![CI](https://github.com/Jackychan122/dsh-launcher/actions/workflows/ci.yml/badge.svg)](https://github.com/Jackychan122/dsh-launcher/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Jackychan122/dsh-launcher)](https://github.com/Jackychan122/dsh-launcher/releases)
[![授權：MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**把 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 的 Node.js 版本，當成一個 Windows app 來用。**

[English](README.md)

<img src="docs/splash.png" alt="DSH Launcher 的啟動畫面" width="520">

DSH Launcher 會用 npm 套件裡的 `dsh` 在你的機器上啟動網頁伺服器，把它顯示在一個沒有網址列的獨立視窗裡，並在你關閉該視窗時再次停止伺服器。按 Windows 鍵、輸入它的名稱、按 Enter：就是一個跑在 Node.js 上的 app。

## 既然有官方桌面版，為什麼還要這個？

DeepSeek Harness 有兩種形態。官方桌面版把 harness 包在 Electron 裡：一個自帶的 runtime，裝在一個內含瀏覽器引擎的應用程式裡。另一種是 npm 套件 `@deepseek-ai/dsh`，同一個 harness 直接跑在 Node.js 上。

這個項目出發自對第二種的偏好：依維護者的使用經驗，它比較快、也比較輕。你的機器可能會告訴你不一樣的答案，這裡也沒有發佈任何跑分。但以下幾點與機器無關：

| | 官方桌面版 | DSH Launcher |
|---|---|---|
| 用什麼執行 harness | Electron 應用程式裡自帶的 runtime | npm 的 `@deepseek-ai/dsh`，跑在**你的 Node.js** 上 |
| 視窗 | Electron | Chrome 或 Edge 的應用程式視窗 |
| 為機器新增什麼 | 一個桌面應用程式 | 一個不到 200 KB 的 `.exe`，在你自己的機器上編譯 |
| 更新 | 桌面版發佈 | 任何 npm 版本，包括 pre-release |
| 需要 Node.js 與 npm | 否 | 是 |

- **runtime 與 app 之間不隔任何東西。** 啟動器只是一個很小的程式。沒有 Electron 外殼，也沒有需要下載、啟動、一直佔著資源的自帶瀏覽器引擎：視窗由機器上早已安裝的瀏覽器繪製。
- **由你選擇版本。** `npm install -g @deepseek-ai/dsh@next` 就能切到 pre-release，切回來也是同一條指令。啟動器永遠使用它找到的那個已安裝的 `dsh`。
- **不綁定任何一個版本。** 啟動器不會寫死任何 DeepSeek Harness 的版本號。它從已安裝的套件讀出程式進入點與 Node.js 需求，從 `dsh web` 印出的內容取得網址，並容忍舊版沒有的選項。在這個啟動器之後發佈的版本，目標是不用更新就能使用；每週一次對 npm 上 `latest` 與 `next` 的檢查，會告訴大家是否仍然如此。
- **你的 Node.js 怎麼換都不怕。** 已安裝的 `dsh` 能在 `PATH` 上的 Node.js 執行時，啟動器就用它；否則就用已安裝、能夠執行它的最新版本。它也會找 nvm-windows、Volta 與 fnm，所以之後切換版本也不會弄壞這個 app。
- **沒有東西被藏起來。** harness 就在 `node_modules`，設定與對話紀錄留在 `%USERPROFILE%\.dsh`，每次啟動都寫進純文字日誌。

如果你不想安裝 Node.js 與 npm，或者偏好傳統的安裝程式，桌面版是更合適的選擇。

## 每次啟動會做的事

1. **啟動。** 用 `node` 執行 `dsh web`（沒有主控台視窗），並顯示啟動畫面，直到伺服器公佈它的網址、而且真的在該網址上服務。
2. **顯示。** 以應用程式模式在 Chrome 或 Edge 開啟該網址：沒有網址列、沒有分頁，使用自己的一份瀏覽器設定檔。
3. **看守。** 視窗關閉後，停止伺服器以及它啟動的一切。

只是最小化的視窗仍算開著：伺服器會繼續執行，再啟動一次啟動器就會把視窗帶回來。

關閉視窗不會立即停止伺服器；那會在兩到四秒後發生。在這段期間內重新開啟會沿用同一個伺服器，視窗大約三秒後就回來。

## 需求

- x64 的 Windows 10 或 11。不需要管理員權限。
- 版本符合已安裝 `dsh` 要求的 [Node.js](https://nodejs.org)，以及 harness 本身：

  ```powershell
  npm install -g @deepseek-ai/dsh
  ```

- Google Chrome 或 Microsoft Edge。

## 安裝

### 快速安裝

開啟 PowerShell 並執行：

```powershell
& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/Jackychan122/dsh-launcher/main/install.ps1').Content))
```

它會取得最新發佈版本的原始碼，用 Windows 內建的 C# 編譯器在你的機器上編譯出 `DSHLauncher.exe`，並把 **DSH Launcher** 加到「開始」功能表。你自己的使用者設定檔以外什麼都不會安裝。跟任何從網路上取得的東西一樣：想知道它究竟做了什麼，請先讀一遍 [install.ps1](install.ps1)。

### 選項

| 參數 | 預設值 | 意義 |
|---|---|---|
| `-InstallDirectory` | `%LOCALAPPDATA%\Programs\DSH Launcher` | 檔案放在哪裡。 |
| `-AppName` | `DSH Launcher` | 「開始」功能表裡的名稱，也是 Windows 搜尋比對的名字。 |
| `-IconPath` | 本項目的圖示 | 任何你自己的 `.ico` 檔。 |
| `-NoShortcut` | off | 安裝但不加入「開始」功能表。 |
| `-Version` | 最新發佈版本 | 要安裝的版本。只在腳本單獨執行時使用。 |
| `-Force` | off | 取代一個正在執行中的安裝。 |

### 從原始碼

```powershell
git clone https://github.com/Jackychan122/dsh-launcher.git
cd dsh-launcher
.\install.ps1
```

### 可攜版

```powershell
.\build.ps1        # out\DSHLauncher.exe
```

這個 `.exe` 不需要旁邊有任何東西。把它複製到任何地方執行；它的資料會放在旁邊的 `data` 資料夾。[Releases](https://github.com/Jackychan122/dsh-launcher/releases) 也提供了預先編譯好的版本，給不想自己編譯的人。

## 使用

| | |
|---|---|
| 啟動 | 按 Windows 鍵，輸入 app 的名稱，按 Enter。 |
| 開著的時候再啟動 | 把視窗帶到最前面。就這樣。 |
| 結束 | 關閉視窗。伺服器會在幾秒後停止。 |

`DSHLauncher.exe` 的命令列選項：

| 選項 | 意義 |
|---|---|
| `--quit` | 停止背景伺服器並結束。 |
| `--no-dialogs` | 絕不顯示訊息方塊；錯誤寫進 `data\launcher.log`。 |
| `--help` | 顯示這份清單。 |

這個瀏覽器視窗是一個真正的瀏覽器，擁有自己的一份設定檔。別把它當成上網的地方：它以你的身分執行，而且沒有你在別處用來保護自己的擴充功能。

## 運作方式

- **伺服器就是 `dsh` 本身。** 啟動器以 `web --port 3080 --no-open` 執行套件裡 `dsh` 指令背後的那個程式，並從輸出中找出 dsh 標示為 `dsh web:` 的那一行上的網址。目前的版本中，該網址帶著一個一次性 token，瀏覽器用它換取 session cookie，所以啟動器自己從不經手 cookie。
- **「公佈了」不等於「在服務」。** 舊版會在還沒完成啟動之前就印出網址。啟動器會等到伺服器真的在該網址上接受連線，才開啟視窗。若伺服器在這中間死掉（例如某個版本在你的機器上根本無法啟動），啟動器會連同它最後幾行輸出一起回報，而不是開出一個錯誤頁面。
- **依版本而異的東西是讀出來的，不是假設的。** 程式進入點取自套件的 `package.json`。網址那一行讀得很寬鬆：有沒有 token、後面有沒有接區域網路位址、前後有沒有其他進入點的行，都可以。會傳入 `--no-open`，是因為很長一段時間以來的每個版本都接受它，但並不視為理所當然：拒絕這個旗標的伺服器會再被啟動一次（這次不含旗標），而啟動器會為該版本記住這件事。
- **視窗是應用程式模式。** Chrome 或 Edge 以 `--app=<url>` 和一個專屬的 `--user-data-dir` 啟動。這讓視窗成為一個純粹的頁面，也讓啟動器能把它的處理程序與機器上其他所有瀏覽器視窗區分開來。
- **用一把鎖守住伺服器。** 啟動、接管、停止伺服器，全部都在持有同一個 mutex 時進行。這正是「快速關閉又重開」能夠安全的原因：第二次啟動會等待，或者沿用仍在執行的伺服器，而不會與它互搶。
- **還在啟動中的伺服器會被接管。** 啟動器靠記錄下來的處理程序、而不只靠 port 來認出自己的伺服器，所以在前一個還在啟動時發生的啟動，會等待它，而不是再啟動第二個、然後因為 port 而死掉的伺服器。
- **Node.js 是找出來的，不是假設的。** 一個 `node.exe` 是什麼版本，以它回應 `--version` 的內容為準（版本管理器可能在 `PATH` 上放一個同名的 shim）。它能不能執行已安裝的 `dsh`，由該套件 `package.json` 裡的 `engines.node` 範圍決定，讀法與 npm 相同。

### 設定

一般安裝用預設值就對了。以下環境變數是給特殊環境與測試套件用的：

| 變數 | 預設值 | 意義 |
|---|---|---|
| `DSH_LAUNCHER_PORT` | `3080` | 伺服器的 port。 |
| `DSH_LAUNCHER_DSH_BIN` | 透過 npm 尋找 | 要使用的 dsh：它的資料夾、它的 `package.json`，或它的 `dsh` 指令背後的程式。 |
| `DSH_LAUNCHER_BROWSER_ARGS` | 無 | 給瀏覽器視窗的額外參數，接在啟動器自己的參數之後，給有需要的機器：`--disable-gpu`、`--force-device-scale-factor=1.25`。 |
| `DSH_LAUNCHER_BROWSER` | Chrome，或預設瀏覽器是 Edge 時用 Edge | 用哪個瀏覽器顯示視窗：一個路徑，或 `chrome`、`edge`。 |
| `DSH_LAUNCHER_DATA` | `<exe 所在資料夾>\data` | 日誌、pid 檔與瀏覽器設定檔的存放處。 |
| `DSH_LAUNCHER_BOOT_TIMEOUT` | `240` | 伺服器啟動所允許的秒數。給測試套件用。 |

## DeepSeek Harness 各版本

啟動器裡沒有任何地方寫死 DeepSeek Harness 的版本，所以直接拿真正的版本來試。下表是 [`tests\Invoke-Compatibility.ps1`](tests/Invoke-Compatibility.ps1) 在一台機器上的結果：每個版本都是重新安裝，並從空的 home 啟動。[每週一次的檢查](https://github.com/Jackychan122/dsh-launcher/actions/workflows/compat.yml)會對 npm 上的 `latest` 與 `next` 重複做同樣的事。

| 版本 | npm 標籤 | 要求的 Node.js | 結果 |
|---|---|---|---|
| 0.3.0-rc.2 | `next` | `^24.22.3 \|\| >=26.13.1` | 可用 |
| 0.3.0-rc.1 | `latest` | `^24.22.3 \|\| >=26.13.1` | 可用 |
| 0.2.2-rc.5 | | `>=24.9.0` | 可用 |
| 0.1.0-rc.2 | | （無） | 無法啟動，有沒有啟動器都一樣：這個版本在今天安裝時，某個依賴會解析到一個它無法匯入的版本 |

「可用」的意思是，從空的 home 開始：伺服器啟動；它公佈的網址讓瀏覽器登入；頁面被提供，並在視窗裡畫出來；關閉視窗後伺服器停止。對於表中最後一列，啟動器會回報「The DeepSeek Harness server stopped during startup」，並附上伺服器說了什麼。

`dsh web` 歷年來印過、接受過的內容，測試套件也透過它的[替身](tests/mock-dsh/lib/bin.js)涵蓋了：0.1.0 那一代（網址後面接著區域網路位址，沒有 token）、0.2.3 起的版本（每個進入點一行）、一個在開始服務之前就印出網址的版本，以及一個在啟動期間死掉的版本。

若某個版本把輸出或選項改成了啟動器讀不懂的樣子，最後會出現「The DeepSeek Harness server stopped during startup」或「did not become ready」，後面接著伺服器的最後幾行。請[回報](https://github.com/Jackychan122/dsh-launcher/issues/new?template=bug_report.yml)並附上這幾行：修法通常只是替身多一種情況，加上啟動器裡的幾行程式碼。

## 疑難排解

先看資料目錄裡的兩份日誌：`launcher.log`（啟動器做了什麼、為何停止）與 `server.log`（`dsh` 印了什麼）。

| 現象 | 原因與解法 |
|---|---|
| 「The DeepSeek Harness npm package (@deepseek-ai/dsh) was not found」 | `dsh` 沒有安裝在 npm 放全域套件的位置。執行 `npm install -g @deepseek-ai/dsh`，或設定 `DSH_LAUNCHER_DSH_BIN`。 |
| 「DeepSeek Harness is installed, but its entry point was not found」 | 套件壞了，或者它的 `package.json` 指向一個不存在的程式。重新安裝。 |
| 「Node.js was not found.」 | `PATH` 上與版本管理器的資料夾裡都沒有 `node.exe`。請安裝 Node.js。 |
| 「The newest installed Node.js is x.y.z. DeepSeek Harness V asks for Node.js R.」 | 已安裝的 Node.js 沒有一個符合 dsh 的 `package.json` 裡 `engines.node` 的範圍。安裝一個符合的（`nvm install <版本>`），或者改用為你手上這個 Node.js 而做的 `dsh`。 |
| 「The DeepSeek Harness server stopped during startup.」 | `dsh` 啟動了，然後死掉。訊息裡與 `server.log` 裡有它最後幾行輸出：先讀它們。這是該版本在你的機器上的問題（某個它載入不了的插件、某個它跑不了的 Node.js），在終端機裡執行 `dsh web` 也會看到同樣的結果。 |
| 「DeepSeek Harness did not become ready within N seconds.」 | 伺服器一直沒有公佈網址，或者一直沒有在該網址上服務。`server.log` 會說明它停在哪裡。 |
| 「Port 3080 is already used by another program」 | 有別的程式在監聽那個 port。停止它，或設定 `DSH_LAUNCHER_PORT`。 |
| 視窗顯示「Unauthorized」或「無法連線」 | 你使用期間，伺服器在視窗還開著時消失了。再啟動一次啟動器：它會關掉死掉的視窗並重新開始。 |
| 釘選到工作列後出現兩個按鈕 | 釘選的那個屬於啟動器；執行中的視窗屬於瀏覽器。這是「沿用現有瀏覽器、而不自帶一個」的代價。 |

更新 DeepSeek Harness 請用 npm。更新啟動器請再執行一次 `install.ps1`。要移除它：

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\DSH Launcher\uninstall.ps1"
```

解除安裝前請先關閉 app：app 開著的時候腳本會拒絕執行，除非加上 `-Force`，那樣它會先停止 app、它的伺服器與視窗。移除時絕不會動到 `dsh` 或 `%USERPROFILE%\.dsh`。

## 安全性須知

- 啟動器只指定一個 port，別無其他，所以伺服器在哪裡監聽由 dsh 決定。上表中的版本都監聽 `127.0.0.1`，而且只讓帶著當次啟動之一次性 token 的瀏覽器進入。0.1.0 及更早的版本沒有 token，還會在本地網址旁印出一個自己的區域網路位址：請把這些版本視為對整個網路開放。
- `data\server.log` 含有執行中伺服器的啟動 token，而啟動器是把這個 token 透過命令列交給瀏覽器的。以你的身分執行的任何程式都讀得到兩者。app 開著的時候不要把這個日誌分享出去。`launcher.log` 裡的 token 已被遮蔽。
- `DSHLauncher.exe` 沒有簽章，因為它是在你的機器上編譯的。從 Releases 下載的預先編譯版本可能會觸發 SmartScreen；自己編譯則不會。
- 你使用期間 harness 所做的一切，都是以你的使用者身分進行。在終端機裡用 `dsh` 也是一樣；這個視窗並沒有改變這一點。
- 快速安裝執行的是本倉庫 `main` 分支上的腳本。請先讀一遍 [install.ps1](install.ps1)，或者下載一個發佈版本自己編譯；建置只需要 Windows 本身。

## 參與貢獻

歡迎回報問題與提交 pull request；請見 [CONTRIBUTING.md](CONTRIBUTING.md)。建置只需要 Windows 本身，測試套件不需要安裝 DeepSeek Harness 就能執行。

## 商標與授權

DSH Launcher 是一個非官方的社群項目，與 DeepSeek 沒有隸屬關係，也未獲其背書或支援。「DeepSeek Harness」與 DeepSeek 的標誌屬於其擁有者；本項目依 DeepSeek 品牌指引對第三方項目的要求，使用縮寫「DSH」，且不附帶其任何美術素材。本項目的圖示為原創。若想讓你自己的安裝擁有官方的外觀，請在執行 `install.ps1` 時傳入 `-AppName` 與 `-IconPath`，並使用你有權使用的圖示。

程式碼以 [MIT 授權](LICENSE) 釋出。
