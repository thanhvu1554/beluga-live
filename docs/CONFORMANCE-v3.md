# Đối chiếu app iOS v3 và server v3

Nguồn đối chiếu: nhánh `v3-ios` (commit `3c7f0a2`): `ios/BelugaCore/Sources/BelugaCore/{Messages,V2Models,V3Models,Replica,Voices,JSONValue}.swift`
và `ios/BelugaLive/{Model,Sync,Transport}/**`; phía server: nhánh `v3-server`, `server/src/{http,session,sync,folders,home,voices}.rs`; hợp đồng: `docs/PROTOCOL.md`.
Test khóa: `server/tests/v3_app_session.rs` (payload sao đúng từ `ClientMessage.json`; mọi khung server gửi đều được kiểm bằng `app_decode`, tái hiện điều kiện làm app
bỏ khung), cùng `v3.rs`, `v3_isolation.rs`, `v3_sync.rs`, `v3_backup.rs`.

Cách đọc: **app mã hóa** = đúng những gì `BelugaCore` đưa lên dây (trường `nil` hoặc chuỗi rỗng qua `str()` thì không gửi; `about` của `create_folder` chỉ gửi khi không rỗng
ở `LiveController.createFolder`, còn `update_folder` gửi `about:""` để xóa; `folderId: nil` của `move_session` là JSON `null`; `hello.sessionId` là `""` khi chưa có).
**app giải mã** = `ServerMessage.decode` rất dung thứ: thiếu trường thì lấy mặc định; **cả khung chỉ mất** khi JSON hỏng hoặc thiếu `t`; một khung sự kiện bài giảng
(`say/step/show/ask/done/turn_end/user/chat`) mất khi thiếu `seq` (số), riêng `show` mất khi thiếu `block`; một phần tử trong danh sách mất khi thiếu id
(`sessionId`, `id`, `examId`, `folderId` của `due`/`quick`, `id` của voice/filler/model).

Trạng thái: `ok` khớp; `server-fix` đã sửa phía server (có test); `iOS` app phải đổi (chi tiết cuối file); `note` lệch nhỏ không cần sửa.

## 1. WebSocket app → server

| Khung | Trường app mã hóa (`?` = có khi khác nil/rỗng) | Server | Trạng thái |
|---|---|---|---|
| `hello` | `v:3, device, settings{lang,model,effort:null\|str,rigor,mode,sttFix,voice?}, sessionId:"" khi mới, pairCode?, pairToken?, lastSeq?, folderId?` | `ready.v = hello.v` (<=3); `sessionId` rỗng = phiên mới; `folderId` lạ bị bỏ; `effort:null` = mặc định; `voice` áp dụng không kèm `voices` | ok |
| `hello.folderId` | có thể là `clientId` `local-…` của folder tạo offline (`pendingFolderId`) | trước: bị bỏ, phiên ra ngoài folder; nay đổi `clientId` sang id thật, `ready.folderId` là id thật | server-fix |
| `settings` | như `settings` trong hello, cộng `voice` khi chọn giọng | áp dụng từ lượt sau; `voice` hợp lệ thì trả `voices` ngay, lạ thì trả `voices` cũ | ok |
| `user_text` | `text` (luôn có, có thể `""`), `files?`, `draft?:true`, `via?:"voice"` | trước: `text` rỗng + `files` bị bỏ im lặng (nút Gửi của app bật khi chỉ có ảnh); nay là một lượt | server-fix |
| `audio_start` | `mime:"audio/wav", sampleRate, draft?` | ok; kèm khung nhị phân PCM/WAV | ok |
| `audio_end` + nhị phân | không trường | ok | ok |
| `interrupt` | không trường | ok | ok |
| `played` | `seq` | ok | ok |
| `photo` (ảnh) | `jpeg` (base64), `w`, `h`, `requestId?` | ok; `w`,`h` bỏ qua | ok |
| `photo` (lỗi) | app **chưa gửi**: khi không chụp được trong cuộc gọi gửi `photo` mang một ảnh chữ (`PhotoEncoder.messageCard`); ngoài cuộc gọi không gửi gì nên tool chờ đủ 8 s | nhận `photo{requestId, error}`: tool `capture_photo` trả ngay lỗi chữ (PROTOCOL mục 4, ghi chú v3) | server-fix, **iOS** (mục 5.2) |
| `list_sessions` | `folderId?` | trả `sessions` của folder đó; app chỉ gọi không `folderId` | ok |
| `open_session` | `sessionId` | `ready` + `snapshot` đầy đủ | ok |
| `get_progress` | không trường | `progress` | ok |
| `list_folders` | không trường | `folders` | ok |
| `create_folder` | `name, clientId, about?` (không `subject` với server v3; `subject:"chung"` với v2) | trả `folder_created{id, clientId}` rồi `folders`; cùng `clientId` hai lần là một folder; `subject` v2 vẫn nhận | ok |
| `rename_folder` | `id, name` (chỉ khi server v2) | ok | ok |
| `update_folder` | `id`, `name?`, `about?` (rỗng = xóa) | `folders`; `id` có thể là `clientId` (xem hello.folderId); `no_folder` nếu lạ | server-fix (clientId) |
| `delete_folder` | `id` | trước: chỉ `folders`, các phiên bên trong hết folder nhưng danh sách phiên của app vẫn mang `folderId` cũ; nay thêm `sessions` | server-fix |
| `move_session` | `sessionId, folderId` (`null` = ra khỏi folder) | `sessions` rồi (mới) `folders`: `sessionCount` ở ngăn kéo đọc từ `folders` nên trước đó sai tới lần `list_folders` kế | server-fix |
| `rename_session` | `sessionId, title` | `sessions` | ok |
| `delete_session` | `sessionId` | `sessions` rồi (mới) `folders` (đếm phiên); phiên đang mở: `busy_session` | server-fix |
| `new_session` | `mode:"chat"`, `folderId?`, `kickoff?:"review_quiz"` | `ready` của phiên mới; `folderId` có thể là `clientId` | ok |
| `ingest_start` | `folderId, files, goal?` | `ingest…` (module đề, ngoài phạm vi sửa) | ok |
| `ingest_cancel` | `folderId` | ok | ok |
| `get_knowledge` | `folderId` | `knowledge` (folder lạ: `data:null`) | ok |
| `get_review` | `folderId` | `review`; lạ: `error no_folder` | ok |
| `get_weekly` | `folderId` | `review` mới | ok |
| `gen_exam` | `folderId, structureId, note?` | `exam…` rồi `exams` | ok |
| `list_exams` | `folderId` | `exams` | ok |
| `delete_exam` | `examId` | `exams`; lạ: `no_exam` | ok |
| `get_usage` | không trường | `usage` | ok |
| `get_greeting` | `localTime:"yyyy-MM-dd'T'HH:mm", name?, folderId?` | `greeting`; `sub` chỉ nói về folder đó và nêu tên folder | ok |
| `get_voices` | không trường | `voices` (có `fillers`) | ok |
| `get_home` | `folderId?` | `home`, rồi tự phát lại sau `turn_end`, `folders`, `sessions`; folder lạ: `error no_folder` | ok |
| `get_backup` | không trường | `backup{enabled:false, provider:"r2", running:false}` khi chưa có khóa R2 | ok |
| `backup_now` | không trường | không có khóa: trả `backup` hiện tại, không làm gì, không lỗi | ok |

## 2. WebSocket server → app

| Khung | Trường app cần (`*` = thiếu thì khung/phần tử bị bỏ) | Server gửi | Trạng thái |
|---|---|---|---|
| `ready` | `v, sessionId, title, tts, stt, boardVersion, pairToken?, audioWaitMs?, folderId?, mode, models[]{id*,label,provider,efforts,defaultEffort,vision,tracked}, model, effort` | đủ; `folderId`/`effort` có thể `null` (app đọc `nonEmptyString`); `audioWaitMs` chỉ khi có TTS server | ok |
| `state` | `state, tool?` | ok | ok |
| `heard` | `text, raw?, draft?` | ok | ok |
| `say` `step` `show` `ask` `done` `turn_end` | `seq*, turn`, từng loại: `text,audio` / `index,title` / `step,block*` / `kind,prompt` / `interrupted?` | ok (chat: `show.step = -1`) | ok |
| `user` `chat` | `seq*, turn, text, via, files[]{fileId,kind,name}` / `md` | ok | ok |
| `chat_delta` | `turn, text` | ok | ok |
| `audio` | `seq, mime, data` (base64 hợp lệ) | ok | ok |
| `audio_skip` | `seq` | ok | ok |
| `title` | `text` | ok | ok |
| `capture_request` | `requestId` | ok | ok |
| `snapshot` | `events[]` (mỗi phần tử có `seq*`) | ok | ok |
| `sessions` | `items[]{sessionId*, title, updatedAt (chuỗi hoặc số), folderId?, mode, preview?}` | ok; `folderId` vắng khi không folder | ok |
| `progress` | `subjects[]{id,name,weak[],mastered[],recent[]}, style[], updatedAt` | ok | ok |
| `notice` `error` | `code, text` / `code, text, fatal` | ok; `bad_pair` fatal đúng như app xử lý; mã lạ chỉ hiện `text` | ok |
| `folders` | `items[]{id*, name, about, kind, subject, sessionCount, updatedAt, hasKnowledge, ingest?}` | ok; `kind`/`subject` bằng nhau; gửi lại cho mọi máy khi model xếp kiểu xong | ok |
| `folders.items[].ingest` | server gửi `{jobId,state,done,total}` (không `folderId`) | app lưu theo `folder.id` nhưng giá trị mang `folderId:""` rồi đưa cho trang `knowledge.progress` | note, **iOS** (5.3) |
| `folder_created` | `id, clientId?` | ok | ok |
| `ingest` `knowledge` `review` `exam` `exams` | theo PROTOCOL 11-13 | ok (module đề do nhánh khác giữ) | ok |
| `usage` | `claude{session,today,week,limit?}, other.today, ingest, exam` | ok | ok |
| `greeting` | `text, sub?, doodle` | ok | ok |
| `voices` | `items[]{id*,name,gender,accent,desc,preview,fillers[]}, current, provider, fillers[]{id*,text,when}` | ok; `provider:"device"` thì `items` rỗng nhưng `fillers` vẫn có (app bỏ qua nhờ `isDevice`) | ok |
| `home` | `folderId?, continue?{sessionId*,title,folderId?,folderName?,updatedAt}, due[]{folderId*,…}, quick[]{folderId*,…}` | ok; scope folder không chứa gì của folder khác (test) | ok |
| `sync` | `folders?[], sessions?[], profile?` | đúng những id đổi (kể cả vừa bị xóa) | ok |
| `backup` | `enabled, provider, lastAt?, lastBytes?, lastError?, nextAt?` (+ `running` thừa, app bỏ qua) | ok | ok |

## 3. HTTP

| Route | App gửi | Server | Trạng thái |
|---|---|---|---|
| `GET /sync/manifest` | `?token=`, không `If-None-Match` | `{v:1, serverTime, profile{etag}, folders[{id,etag}], sessions[{sessionId,etag,folderId?}], voices{etag}}`; ETag là hash ổn định (không tính `serverTime`) | ok |
| `GET /sync/folder/<id>` | `?token=`, `If-None-Match: "<etag>"` | `{folder, knowledge, review, exams[{…,html}], memoryMd}`; `ETag: "<etag>"` trùng etag trong manifest; trùng thì 304 (có `ETag`, thân rỗng) | ok |
| `GET /sync/session/<id>` | như trên | `{sessionId, title, folderId?, mode, updatedAt, events}` (bằng `snapshot` đầy đủ) | ok |
| `GET /sync/profile` | như trên | `{md, progress}` | ok |
| ETag và 304 | gửi etag có nháy kép, bỏ `W/` và nháy khi nhận | server nhận có/không nháy, có/không `W/`, `*`; luôn trả strong `"…"` | ok |
| 404 ở `/sync/*` = đã xóa | `HTTPSyncSource.fetch` coi mọi mã khác 200/304 là `failed`, thử lại 3 lần rồi đánh dấu cả vòng "lỗi" | server đúng (404, và `sync` hint nêu id đã xóa) | **iOS** (5.1) |
| `GET /voice/<id>.mp3` | `?token=` và `Authorization: Bearer` | `audio/mpeg`, `Cache-Control: private, max-age=86400`; sai token 401, lạ 404 | ok |
| `GET /voice/<voiceId>/<fillerId>.mp3` | như trên | như trên; thiếu clip 404 | ok |
| `POST /upload?name=` | `Authorization: Bearer`, `Content-Type` jpeg/pdf, thân thô | `{fileId,kind,bytes,name}`; trước đây chỉ nhận Bearer, nay nhận cả `?token=` như mọi route khác (PROTOCOL mục 9 chỉ nêu Bearer) | server-fix |
| `GET /file/<id>?token=` | `?token=` (WKWebView và QuickLook) | ok; Bearer cũng được | ok |
| `GET /exam/<id>?token=` | `?token=` | HTML in được; 401/404 | ok |
| `GET /board/*` | không token | tĩnh, `boardVersion` ở `ready` | ok |
| `GET /health` | app không gọi | `{ok, v:3, boardVersion}` | ok |
| Xác thực WS | `hello.pairToken` hoặc `pairCode` | `bad_pair` fatal, chậm 0,8 s để chống dò mã | ok |

## 4. Tóm tắt

74 dòng ở ba bảng trên (mỗi dòng một khung hoặc một route): `ok` 64, `server-fix` 8 (`user_text`, `hello.folderId` bằng `clientId`, `update_folder` bằng `clientId`, `delete_folder`,
`move_session`, `delete_session`, `photo` lỗi, `/upload?token=`), cần đổi ở `iOS` 3 (404 của sync, `photo` lỗi, `ingest` thiếu `folderId` mức nhẹ). Dòng `photo` lỗi tính ở cả hai vế:
server đã nhận, app phải gửi.

## 5. Việc app iOS phải đổi (không sửa ở đây; số dòng theo `v3-ios` `3c7f0a2`)

1. **Sync: 404 là "đã xóa", không phải lỗi.** `ios/BelugaLive/Sync/ReplicaStore.swift:136-138`: thêm `case 404: return .gone` (và `SyncFetch.gone`).
   `ios/BelugaLive/Model/LiveController+Sync.swift:202-216` (`store(_:_:)`): với `.gone` gọi `replica.drop(item)`, `book.forget(item)`, trả `true`.
   Hiện tại mỗi lần xóa folder hoặc phiên, `sync{folders:[id]}` (hoặc manifest cũ) khiến app kéo id đó, nhận 404, thử lại 3 lần rồi `finishRound()` đặt `sync.phase = .failed`.
2. **`photo{requestId, error}`** (Task 4). `ios/BelugaCore/Sources/BelugaCore/Messages.swift:328` thêm `case photoError(requestId: String, reason: String)` và ở
   `Messages.swift:388-390` mã hóa `obj("photo", ["requestId": …, "error": .string(reason)])` (không `jpeg`, `w`, `h`).
   `ios/BelugaLive/Model/LiveController+Call.swift:305-316` (`answerCaptureFailure`): khi `serverV3` gửi `.photoError` thay cho `PhotoEncoder.messageCard` (giữ ảnh chữ cho server v2).
   `ios/BelugaLive/Model/LiveController.swift:849-852` (`takePhoto`, nhánh `guard let image … else`): ngoài cuộc gọi hiện chỉ `showNotice` và không gửi gì, nên tool của gia sư chờ hết 8 s;
   khi `requestId != nil` gửi `.photoError(requestId:, reason: "camera unavailable")` (hoặc lý do ngắn như `permission denied`, `session interrupted`, `background`).
   Lý do nên là tiếng Anh ngắn, một dòng (server cắt ở 120 ký tự).
3. (nhẹ) `ios/BelugaCore/Sources/BelugaCore/V2Models.swift:68`: `Folder.from` tạo `IngestStatus.from(ingest)` mà `folders.items[].ingest` không có `folderId`; gán `folderId = id` của folder
   để `library.ingest[f.id]` (`LiveController+V2.swift:498`, `LiveController+Sync.swift:42`) và `knowledgePage.progress(i.json)` (`LiveController+V2.swift:565-578`) mang đúng id.

Không phải lỗi giao thức, chỉ lưu ý: `LiveController+Sync.swift:259-269` (`replayOps`) xóa thao tác khỏi hàng đợi ngay sau `send` (không chờ xác nhận), nên nếu socket đứt đúng lúc đó thì
thao tác mất; `applyPart(.session)` (`LiveController+Sync.swift:129`) không cập nhật gì nên danh sách phiên chỉ tươi nhờ khung `sessions`.

## 6. Lệch phía server đã sửa (có test trong `v3_app_session.rs`)

- `user_text` chỉ có tệp bị bỏ (mục 1).
- `photo{requestId, error}`: tool `capture_photo` kết thúc ngay bằng lỗi chữ (mục 1, PROTOCOL).
- Folder gọi bằng `clientId` (hàng đợi offline phát lại, hoặc mở chat ngay sau khi tạo offline): `hello.folderId`, `new_session`, `move_session`, `update_folder`, `rename_folder`, `delete_folder`, `list_sessions`, `get_home`, `get_greeting`.
- Sau `move_session`/`delete_session` gửi thêm `folders` (đếm phiên), sau `delete_folder` gửi thêm `sessions`.
- `/upload` nhận `?token=`.

## 7. Phát hiện ngoài phạm vi

- `server/examples/ingest_bench.rs:370` (nhánh ingest, không sửa ở đây): `cargo clippy --all-targets` báo lỗi `never_loop`; CI không chạy clippy nên không đỏ.
