# Desktop Pet 安裝手冊

這份手冊可直接交給能操作 macOS 終端機的 AI。請從儲存庫根目錄執行。若只授權安裝桌寵，完成第 1 節即可。若授權進階安裝，依已允許的功能執行其餘步驟，最後交付逐項驗收結果。

> 請安裝這個專案，先檢查環境與現有版本，再完成離線自測。使用這台 Mac 上已授權的模型與資料來源，設定我指定的功能。無須我操作的步驟請直接完成。不要把私密設定、金鑰、對話、截圖或實際訊息寫進專案或回報。缺少權限或外部帳號時先完成其他部分，列出需要我親自操作的步驟。

## 1. 檢查、建置與安裝

使用一般使用者帳號、Apple Silicon、macOS 13 以上。需要可編譯 Swift 5 語言模式的近期 macOS SDK、`xcrun`、`codesign`、`zsh` 和 Python 3.9 以上。Python 工具只用標準庫。終端機若以 Rosetta 執行，請改用原生 arm64 工作階段。

```sh
uname -m
sw_vers -productVersion
xcrun swiftc --version
python3 --version
python3 -B scripts/install.py
```

若缺開發工具，可執行 `xcode-select --install` 並由本人完成系統安裝視窗。若已有 Xcode，先確認選中的開發工具路徑。不要為安裝桌寵重設全機設定。

```sh
python3 -B scripts/install.py --install
```

這個指令會依序驗證收件橋接、RSS、排程規則，從 Swift 原始碼建置 App，檢查簽章，執行內建自測，再複製至 `~/Applications/Desktop Pet.app`。安裝不會啟動 GUI 或額外的背景排程。若已有不同版本會停止。進階安裝可先保持 App 關閉，完成設定後再啟動。

| 需要的結果 | 指令 |
| --- | --- |
| 只建置與離線自測 | `python3 -B scripts/install.py --check` |
| 在新暫存目錄演練安裝 | `python3 -B scripts/install.py --stage "$(mktemp -d)"` |
| 開啟 App | `open "$HOME/Applications/Desktop Pet.app"` |
| 安裝後檢查 | `python3 -B scripts/install.py --doctor` |

預設使用本機臨時簽章。若已有自己的固定程式簽署身分，可在建置環境提供 `DESKTOP_PET_SIGNING_IDENTITY`，由本機鑰匙圈完成簽章。不要複製他人的憑證、金鑰或指紋。臨時簽章在重新建置後可能需要重新授權。

## 2. 進階安裝順序

進階功能按目標機器的實際資源開通。下列是已獲同意使用本機模型、觀察、筆記、視窗文字與 OCR 時的設定。先退出分享版，避免執行中的偏好設定覆寫新值。

```sh
python3 -B scripts/install.py --configure --model auto --enable observe notes accessibility ocr
open "$HOME/Applications/Desktop Pet.app"
python3 -B scripts/install.py --doctor
```

`--configure` 只改指定的功能。`observe` 啟用活動時間軸與收件處理，`notes` 啟用背景筆記關聯，`accessibility` 和 `ocr` 分別允許使用已授權的視窗文字與畫面辨識。`news` 和 `sessions` 需另外選用。若模型還沒就緒，先不傳 `--model`，完成其他已授權設定。日後可單獨補模型。範例中的旗標只代表程式偏好，作業系統的同意視窗必須由本人操作。

### 本機模型

1. 尋找已安裝的 LM Studio 及目標機器已取得使用權的本機文字模型。選擇支援正體中文、結構化輸出和至少 16,384 tokens 上下文的指令模型。模型檔不在此專案內。沒有模型時，先確認空間、記憶體、授權與可接受的下載量，再用該機器的模型管理工具取得。
2. 僅使用 `127.0.0.1:1234`。安裝器以 `GET /api/v1/models` 檢查模型，`auto` 只在恰有一個已載入的文字模型實例時選取。接著以 `POST /api/v1/chat` 傳送固定數字題，驗證回覆後才寫入偏好。不記錄模型回覆或私密資料。
3. 若伺服器未啟動，且已安裝 LM Studio CLI，可加 `--start-server`。若本機模型已下載但還未載入，將環境變數 `MODEL_KEY` 設成該機器已確認的模型 key。只在已允許載入時執行下方指令。它不會自動下載模型或改用雲端服務。

```sh
python3 -B scripts/install.py --configure --start-server --model "${MODEL_KEY:?請先設定本機模型 key}" --load
```

若有多個已載入實例，傳入確切的 instance ID 並省略 `--load`。也可在工作總覽的設定頁重新整理模型清單並切換。若本機服務要求未支援的驗證方式，保留它的安全設定，將模型整合標為待設定。沒有模型仍能使用角色與規則提醒，需模型判讀的收件可能等待重試。

### macOS 權限

| 功能 | 由本人授權 | 驗收方式 |
| --- | --- | --- |
| 讀取視窗文字與草稿 | 設定中開啟讀取文字，至系統設定的「隱私權與安全性 → 輔助使用」允許這份 App | 用空白測試文件輸入合成標記，確認工作內容狀態可讀 |
| 畫面辨識 | 在設定中啟用畫面，再允許螢幕錄製或螢幕與系統音訊錄製 | 用無私人資料的測試視窗確認 OCR。依系統提示重新開啟 App |
| 行事曆 | 工作總覽 → 設定 → 連接行事曆。若提示完整存取，取得本人同意後操作 | 確認授權狀態及本機已同步的測試活動。程式只讀取事件 |
| 原生通知 | 開啟額度公告監測後允許通知 | 核對系統通知權限與監測狀態 |

不要以自動點擊、修改系統權限資料庫或關閉防護來取得權限。從終端機查到的權限狀態可能受啟動來源影響，仍需在實際 App 內確認。驗收報告只留成功、失敗和原因類型。

## 3. Teams 與 Outlook 匯入

程式不會登入 Microsoft 帳號。可以接現有的匯出流程，或在已獲授權的 Power Automate 環境建立以下流程。每個事件在一個專用、已同步到本機的資料夾建立一份 UTF-8 JSON，以新檔名寫入，保留原始時間。避免用「收到目前時間」回填舊訊息。

| 欄位 | Teams | Outlook |
| --- | --- | --- |
| `type` | `teams` | `email` |
| 同一串的識別欄位 | `chatId` | `threadId` |
| 內容 | `message` | `subject` 與 `body`，只能取得摘要時用 `preview` |
| 共用資訊 | `sender`、`direction`、`time` | 同左。時間是含時區的 ISO 8601 字串 |

收到的訊息填 `incoming`，自己已送出的回覆填 `outgoing`，不要把草稿標成已送出。要比對漏答與後續結案，來源流程也要提供已送出事件及相同對話識別。只有收件資料時不得推論使用者沒有回覆。文字欄位可用百分比編碼。不要放附件、存取權杖或帳戶設定。別名與主管名單可在此機的設定頁輸入，修改別名後重新啟動。

以 `PET_SOURCE` 指向已授權的專用資料夾絕對路徑。不可指向整個雲端硬碟、家目錄、專案、符號連結或桌寵資料夾。下列第一行為離線測試，第二行實際匯入一次，第三行只預覽排程。

```sh
python3 -B scripts/bridge.py --self-check
python3 -B scripts/bridge.py --source "${PET_SOURCE:?請先指定專用來源}"
python3 -B scripts/schedule.py --dry-run --source "$PET_SOURCE"
```

原資料夾只讀取一層，單檔上限 2 MiB。橋接程式等待檔案穩定，將必要欄位放進 `~/Library/Application Support/DesktopPetShare/alerts/`。`.bridge-seen` 保存內容摘要，防止下次再匯入。桌寵會移除成功處理的副本，解析失敗或系統事件會分流到 `failed/` 或 `skipped/`。不要直接把唯一原件放進 `alerts/`。來源檔案保留及清理依自己的同步政策處理。

## 4. 本機知識與開發工具

- **Markdown**　安裝器建立 `~/Library/Application Support/DesktopPetShare/Notes/`。將本人允許搜尋的筆記副本放進 `Shared/` 或 `Projects/`。也支援 `Projects/<目錄>/memory/*.md`。若用 Obsidian 開啟，請將此筆記庫命名為 `Notes`。用一份合成測試筆記的獨特關鍵字驗證搜尋，索引快取最長約十分鐘。
- **OpenViking**　若已有本機服務，檢查 `127.0.0.1:1933/api/v1/system/status` 的 `result.initialized`，再核對 `/search/find` 與 `/content/read`。只連接已確認可供桌寵搜尋的本機索引。若服務未準備好，Markdown 搜尋仍可使用。安裝器不會自動把電腦上的檔案建立索引。
- **SQLite 收藏**　選用的唯讀檔為 `DesktopPetShare/knowledge.db`，需符合 [BookmarkLibrary 的查詢欄位](Sources/SecondBrain.swift)。沒有相容資料庫可略過，請勿把原資料庫放入 Git。
- **開發工具工作階段**　只有已安裝並審查過 `~/.claude/mods/session-status/hooks/scan.js` 及 Node.js 時，才執行 `python3 -B scripts/install.py --configure --enable sessions`。程式會定期執行該本機腳本，讀取輸出的 JSON 陣列，每筆至少含 `agent`、`id`、`state`。工作階段標題、等待原因與連結可能私密。此專案不附實際工作階段或第三方掃描器。
- **額度公告**　設定頁可填要核對的公開公告帳號，從桌寵選單手動啟用。程式會查詢公開索引及原貼文嵌入服務，核對作者與時間。此功能不讀取個人使用額度。

## 5. 新聞、定時匯入與登入啟動

開啟 `news` 後，桌寵在本機觀察期間可以讀取 Google News RSS。另有獨立工具可整理公開 RSS 或 Atom。只使用不含私人識別、登入參數與密鑰的公開 HTTPS 來源，網址和本機來源路徑會寫入此機的排程檔。未指定 `--model` 時使用標題，指定已載入的實例 ID 後才向本機模型要求摘要。程式採台北日界，發布時間過舊、不明或在未來的項目不播報。

```sh
python3 -B scripts/install.py --configure --enable observe news
python3 -B scripts/collect_news.py --self-check
python3 -B scripts/collect_news.py --feed "${PET_FEED:?請先指定公開 RSS 或 Atom}"
python3 -B scripts/schedule.py --dry-run --feed "$PET_FEED" --source "${PET_SOURCE:?請先指定專用來源}" --login
```

只保留已獲同意的旗標。確認選項後，才把 `--dry-run` 改成 `--apply`。載入時會立即執行，之後訊息每 60 秒、新聞每兩小時執行一次。`--login` 會立即開啟 App，並設定下次登入時開啟。排程使用建立時的 Python 路徑及專用工具副本。更換 Python 或更新腳本後重新套用。只需一種排程就只傳對應旗標。

排程檔位於 `~/Library/LaunchAgents/`，標籤為 `local.desktop-pet.share.bridge`、`local.desktop-pet.share.news`、`local.desktop-pet.share.login`。退出桌寵不會停止獨立排程。確認服務已載入時只回報狀態與結束碼，避免貼出命令列及個人路徑。

## 6. 驗收

```sh
python3 -B scripts/install.py --doctor
```

| 證據 | 可確認的範圍 |
| --- | --- |
| 離線測試通過 | 圖集、動作與拖曳邊界、提醒、逐則已讀、設定、合成訊息、新聞與排程格式 |
| `modelConfigured` 與 `modelLoaded` | 本機曾儲存模型設定，服務有模型載入。仍需用 `--configure --model` 或 App 測試指定模型 |
| `indexReady` 與 `notesFolder` | 索引服務回應及目錄存在。需另驗證合成筆記能查到 |
| `inboxFolder` | 目錄存在。用隔離測試來源連續匯入兩次，檢查第二次沒有重複新增。收到測試事件才算端到端通過 |
| `accessibilityGranted`、`captureGranted`、`calendarGranted` | 目前執行來源可看到的系統權限狀態 |
| 桌面實測 | 角色可拖曳、工作總覽可開啟，閱讀一則提醒後不再重播，未完成項目仍列在工作總覽 |

報告每個選用項目的「已驗證／未啟用／缺少外部條件／尚未實測」。不要把模型、帳號或第三方服務未備妥的狀態報成全功能已驗收。

## 更新與還原

先退出分享版，再執行 `python3 -B scripts/install.py --install --upgrade`。程式會先驗證現有 App，將舊版本改名為 `Desktop Pet.backup-*.app` 並留在原位置。若要復原，先退出並將新版本移到其他位置，再將備份改回 `Desktop Pet.app`。此操作不會還原偏好設定或既有資料。

停用時只執行需要的項目。`--disable` 搭配 `--apply` 才會移除對應的受管排程。設定與資料分開處理。

```sh
python3 -B scripts/schedule.py --disable news --apply
python3 -B scripts/schedule.py --disable bridge --apply
python3 -B scripts/schedule.py --disable login --apply
python3 -B scripts/install.py --configure --disable observe news notes accessibility ocr sessions
```

額度監測另從選單關閉，必要時在系統設定撤銷授權。移除 App 時保留 `DesktopPetShare` 資料夾，個人資料的備份與清除應由本人另行決定。
