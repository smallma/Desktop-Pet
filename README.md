# Desktop Pet 桌面夥伴

![招財貓桌寵的回覆提醒範例：「你回了開會時間，地點還沒回喔。」](docs/images/lucky-cat-banner.png)

*圖中的招財貓是自訂造型。公開版內建灰貓，可另外匯入自己的造型包。*

<img src="assets/skins/cat/thumbnail.png" alt="繫著領帶的灰貓桌寵" width="145" align="right">

一隻常駐 macOS 桌面的灰貓。可以拖到不同螢幕、摸頭、切換動作，或從選單列的腳印打開工作總覽。單純養貓不需要模型或雲端帳號。

開啟本機觀察後，可以追蹤使用時間，取得喝水、休息與行事曆提醒。接上本機模型和訊息來源後，能整理近期交辦、核對回覆與辨認指定檢查。每個來源各自記錄已讀狀態，讀過一則不會連帶完成整件工作。

**[讓 AI 協助安裝與設定進階功能](install.md)** · [程式結構與資料流](docs/architecture.md)

## 快速開始

使用 Apple Silicon、macOS 13 以上、近期 Xcode Command Line Tools 和 Python 3.9 以上。在這個目錄執行以下指令。

```sh
python3 -B scripts/install.py
python3 -B scripts/install.py --install
open "$HOME/Applications/Desktop Pet.app"
```

第一行只檢查環境。第二行會編譯、在本機簽章、執行離線測試，並將通過檢查的 App 放入個人應用程式目錄。第三行才啟動。已有不同版本時會停止，更新與還原方式見 [install.md](install.md#更新與還原)。

想先看程式是否能在這台 Mac 編譯，可單獨執行 `python3 -B scripts/install.py --check`。每次建置會建立新的 `build/local.*/Desktop Pet.app`。

## 可以開啟哪些功能

| 功能 | 來源 | 啟用方式 |
| --- | --- | --- |
| 桌寵動作、拖曳、換造型 | 內建灰貓圖集與本機造型包 | 啟動即可使用 |
| 時間軸與休息提醒 | 前景 App、游標與閒置時間 | 設定中開啟本機觀察 |
| 回覆、摘要、工作提示 | 本機 LM Studio | 選取已載入的模型 |
| Teams、Outlook | 專用資料夾中的 JSON 副本 | 設定來源及橋接排程 |
| 會議與文字提醒 | EventKit、輔助使用、選用 OCR | 按功能分別授予 macOS 權限 |
| 筆記與收藏 | 本機 Markdown、SQLite、選用 OpenViking | 匯入自己的資料並開啟第二大腦 |
| 時事和額度公告 | 公開 RSS、Atom 或指定的公開公告 | 個別選用，會對外連線 |

## 資料會放在哪裡

分享版使用獨立的 `local.desktop-pet.share` 偏好設定與 `~/Library/Application Support/DesktopPetShare/`。初次啟動時，工作觀察、讀取畫面、工作階段掃描、筆記整合、新聞與額度監測均關閉。手動開啟工作總覽可查詢本機模型服務。

收到的訊息、時間軸、提醒狀態及筆記可能含敏感資訊。請保留在個人資料夾。清除聊天只會移除本次工作階段的對話和觀察紀錄。它不會刪除收件歷史或外部模型自己的記錄。

本專案提供 Swift 原始碼、灰貓圖集、安裝工具與合成測試。需另備模型權重、個人設定、授權的訊息流程與其他造型。沒有附帶其他角色的造型包、第三方特效圖集或任何安裝憑證。建置結果供本機使用，未做發行公證。
