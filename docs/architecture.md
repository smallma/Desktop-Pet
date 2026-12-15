# 從一個動作到一則提醒

## 先讀這四個入口

1. [DesktopPet.swift](../Sources/DesktopPet.swift) 管理 App 生命週期。`FloatingPanel` 承載透明視窗，`PetApp` 串接角色、狀態列與取樣計時器。單一執行個體透過資料目錄內的檔案鎖維護。
2. [PetView.swift](../Sources/PetView.swift) 將圖集解析成畫格和動作，核對影像尺寸、錨點與必備片段。顯示時以 `contentsRect` 選取畫格。拖曳用 [PetDragBounds](../Sources/PetDragBounds.swift) 限制實際繪製區域，使角色在負座標螢幕與切換姿勢時仍能貼邊。
3. [DesktopPet.swift](../Sources/DesktopPet.swift) 的 `sampleObservation()` 先處理動畫，再檢查是否開啟本機觀察。工作取樣約每五秒一次。[ActivityCompanion.swift](../Sources/ActivityCompanion.swift) 分開計算連續操作、閒置、切換與冷卻時間。游標速度只是一種輸入訊號。
4. [Dashboard.swift](../Sources/Dashboard.swift) 用 SwiftUI 組成今天、訊息、時間軸、筆記、對話和設定頁。AppKit 維持桌寵與泡泡視窗，工作總覽可獨立關閉。

## 一則訊息如何進到泡泡

```text
專用 JSON 來源   →   bridge.py   →   alerts/   →   InboxWatcher
                                                      ↓
                                                規則與本機模型
                                                      ↓
                        已讀篩選   ←   提醒佇列   ←   InboxStore
                           ↓
                    泡泡或工作總覽
```

- [橋接工具](../scripts/bridge.py) 只讀取來源，檢查格式與檔案穩定性，只複製必要欄位，以內容摘要去重。它不需要 Microsoft 登入權杖。
- [Inbox.swift](../Sources/Inbox.swift) 監看收件區並每十秒補查。先解析方向、郵件正文和來源時間。明確指定檢查、重要通知、時程異動可直接走規則。模型無法判讀的不明訊息先留在收件區，稍後重試。成功保存後移除該份輸入副本。
- [ConversationReview.swift](../Sources/ConversationReview.swift) 檢查同一串對話，[RelatedConversation.swift](../Sources/RelatedConversation.swift) 以共同識別資訊找其他來源。模型回傳的來源 ID、引用與時間關係仍要驗證，看到草稿不能推定已傳送。
- [Jarvis.swift](../Sources/Jarvis.swift) 的 `AlertArbiter` 管理優先順序、靜音與待顯示項目。[BubbleDismissal.swift](../Sources/BubbleDismissal.swift) 分開儲存來源與內容的 SHA-256 摘要。按掉單一項目只抑制它的重播，完成與稍後提醒有各自的欄位。
- [NewsPolicy.swift](../Sources/NewsPolicy.swift) 定義台北日界。主動工作提醒以今天、昨天為範圍，排除未來時間。新聞的發布及匯入日期均須為今天。有工作待顯示時新聞會等待。

## 本機模型與筆記

[ModelPolicy.swift](../Sources/ModelPolicy.swift) 用 actor 排隊處理推論，讓互動和急件優先。模型請求固定使用本機迴路位址，拒絕重新導向。輸入可能包含工作文字，使用者應確認本機模型服務本身的資料處理設定。

[SecondBrain.swift](../Sources/SecondBrain.swift) 先查本機 OpenViking，逾時或沒有結果時可回到 Markdown 關鍵字搜尋。書籤庫以 SQLite 唯讀方式開啟。`Notes/Shared/*.md`、`Notes/Projects/*.md` 和這兩層下的 `<目錄>/memory/*.md` 會納入本機搜尋。

## 怎麼驗證修改

```sh
python3 -B scripts/install.py --check
python3 -B scripts/audit.py
```

前者包含收件、新聞、排程、App 建置與 [分享版自測](../Sources/ShareChecks.swift)。後者只掃描 Git 暫存區的實際物件，須在將變更加入暫存區後執行。它會拒絕新增的未列名檔案、連結、圖集雜湊變化與常見敏感格式。`--head` 額外限定初次匿名根提交的格式，只用於初次發布驗收。掃描無法辨別所有自然語言裡的姓名或對話，修改範例與字串後仍要人工複查。
