# NOTES — quyết định và tiến độ

## Tiến độ
(cập nhật 14/11/2026, 18:15)

- [x] 1. Khung app, giao diện lofi trắng đen (sáng/tối), mock, CI ra IPA unsigned.
      CI xanh (run 43572866046): test BelugaCore, IPA unsigned, 26 screenshot simulator.
- [x] 2. Server PC (Rust) và luồng giọng nói, trình chiếu bài giảng từng bước.
      Server đã chạy với Claude Code thật và GenVoice thật; app mới chạy ở chế độ mock trên simulator.
- [x] 3. Điểm dừng "vặn lại": có ở server (parser, lượt dừng sau `@ask`) và ở app (thẻ "Đến lượt bạn").
- [ ] **Chưa làm lần nào: app thật nói chuyện với server thật trên iPhone.** Đây là việc kế tiếp.
- [x] Memory, ôn lại đầu phiên, tám module môn học: xong ở server, đã chạy thử với Claude thật (riêng module Toán; bảy module còn lại mới kiểm cú pháp). Trang tiến độ trong app: xem mục iOS.

## VPS và đợt sửa crash (15/11/2026)

**Server chạy trên VPS** (`cmvps`, Ubuntu 24.04, 1 CPU / 2 GB, chung máy với ClassMind và pptx worker)
- Cài ở `/opt/beluga` (`server/`, `shared/`, `tutor/`), user `beluga` (Claude Code đã đăng nhập), unit `beluga.service`
  (`BELUGA_ROOT=/opt/beluga`, `MemoryMax=1200M`, `CPUQuota=80%`, tự bật lại). Gói lấy từ artifact `beluga-server-linux`
  của workflow Server; cập nhật = dừng unit, giải nén đè, chown, bật lại (`.env`, `data/`, `tutor/memory/` không nằm trong gói).
- Chỉ vào được qua Tailscale: node `beluga-vps`, `100.108.74.11:8787` (ufw chỉ mở 8787 trên `tailscale0`). Secret
  `BELUGA_DEFAULT_HOST` đã trỏ về địa chỉ này. Khóa Tailscale hết hạn 14/05/2027 nếu chủ nhà chưa tắt key expiry.
- Đã chép từ PC: `pair.json`, `folders.json`, `tutor/memory/toan.md`. Không chép phiên cũ (phiên Claude Code nằm ở PC).
- **Đã chạy thật trên VPS** (điện thoại giả bằng Node qua WebSocket): `deepseek` (DeepSeek Flash qua Claude Code) ở chat: init báo
  8 skill + 4 tool, gọi `Skill toan`, chữ đầu 6,8 s, bảng xét dấu + `ask`, lượt sau nhớ ngữ cảnh, hai lượt 0,0009 USD; ở live:
  `say` đầu 5,7 s, có `step`/`show`; ảnh qua `/upload` rồi gửi kèm: chép đúng đề `2x + 3 = 11` sau 3,4 s (vậy `vision:true` cho
  `deepseek` đã kiểm chứng qua Claude Code). `haiku` bằng đăng nhập gói trên VPS: chạy, `usage.limit` thật. Lời mời ôn lấy đúng từ memory.
- Chưa kiểm chứng: iPhone thật nối VPS; RAM khi pptx worker và gia sư cùng chạy Claude Code.

**Giọng nói chọn được (PROTOCOL mục 16)**: `server/voices.json` (8 giọng GenVoice: Chi, Thắm, Kiều Linh, An Nhiên, Tony Hoàng,
Phong, Hào, Sơn), clip nghe thử tạo sẵn ở `server/voices/<id>.mp3` (360 credit một lần), `get_voices`/`voices`, `settings.voice`
(lưu `data/voice.json`), `GET /voice/<id>.mp3`, lệnh `beluga-server gen-voice-previews` tạo clip còn thiếu. Test giả xanh
(98 đơn vị + 82 tích hợp); chạy thật trên cổng tạm: nhận `voices`, chọn Phong, tải clip. Chưa ai nghe clip bằng tai; chưa có
lượt học thật đọc bằng giọng mới.

**iOS: sửa crash (commit 26f6838, CI xanh run 43681078080)** — chỉ soát mã, không có log từ máy thật.
- Chắc chắn gây văng: `AudioHub.start()` cài tap lần hai sau một lần `engine.start()` lỗi ("Tap() already exists");
  `AVAudioPlayerNode.play()` khi engine đã dừng (đổi route, cuộc gọi, vào nền); mỗi lần rớt kết nối phát earcon cả ở chế độ chat
  nên khởi động engine + mic rồi rơi vào hai lỗi trên; thiếu `NSPhotoLibraryAddUsageDescription` (Lưu ảnh trong share sheet).
- Nghi ngờ, đã chặn: format mic 0 Hz, media-services reset, đổi route giữa lúc đọc chính tả, `capturePhoto` khi session bị ngắt,
  id trùng từ server trong `List`/`ForEach`, `Int(Double)` với NaN, giải mã 30 ảnh cỡ gốc trên main thread ("Thêm đề").
- `AudioHub` viết lại (graph dựng một lần mỗi engine, `ensureRunning()` trước mọi `play()`, engine chỉ có đầu ra khi chưa có quyền
  mic, `suspend()` khi rời Live/hết đọc chính tả). Web view tự nạp lại khi tiến trình web bị kill.
- Bộ ghi lỗi (`App/Diagnostics.swift`): nhật ký phiên, exception/signal có backtrace, stderr, MetricKit; Cài đặt → Chẩn đoán →
  Báo lỗi (gửi, xóa, gửi nhật ký phiên này).
- Màn Giọng nói (Cài đặt → Giọng gia sư): nghe thử từng giọng (cache ở máy), chọn giọng; cảnh mock `voices`.
- Lưu ý khi làm tiếp: sau khi hết gián đoạn âm thanh, `interruption(ended)` gọi `ensureRunning()` cả khi đang ở chat (đã `suspend`).

**iOS: đợt thiết kế và chế độ gọi (15/11/2026, nhánh `ios-design` rồi `ios-call`, CI xanh run 43692751455, commit 6ed451c)**
- Thiết kế: token chuyển động dùng chung trong `Design/Tokens.swift`, ngăn kéo kiểu đẩy, home có gợi ý (Tiếp tục, Ôn nhanh) và
  tên + model trên thanh tiêu đề, Live đổi hình sang Gửi, thư mục chỉ còn một hàng tab (mục lục là nút trên thanh tiêu đề), Cài đặt
  có thẻ trạng thái + hạn mức ở đầu, màn hạn mức bỏ bộ đếm token thô, chữ stream mượt, pill lúc rảnh có gợi ý. Đã xem ảnh sáng/tối;
  chuyển động chưa đánh giá được ngoài máy thật.
- Gọi: nút điện thoại trong composer (Live giữ nguyên), màn gọi (`ios/BelugaLive/Call/`, `Model/LiveController+Call.swift`) là một mode
  của cùng phiên live, rảnh tay luôn bật; PiP bằng `AVPictureInPictureVideoCallViewController`, nội dung vẽ native (bước, khối đáp án
  hoặc mới nhất, phụ đề, trạng thái; logic chọn ở `BelugaCore/CallStage.swift`, có test). `UIBackgroundModes`: `audio`, `voip`.
  Trong cuộc gọi không dừng engine/mic/WebSocket khi vào nền. Camera nền bật khi `isMultitaskingCameraAccessSupported`; không được thì
  `capture_request` trả ngay một ảnh chữ báo lý do. `interruption(ended)` không còn bật engine khi đang ở chat.
- Đề xuất cho server (chưa làm): `photo{requestId, error}` để `capture_photo` báo lỗi bằng chữ thay vì ảnh chữ.
- Chỉ kiểm được trên iPhone thật: PiP tự hiện khi rời app, tiếng và mic khi ở nền, camera khi thu nhỏ, hồi âm thanh sau cuộc gọi điện
  thoại lúc đang PiP, nhận dạng giọng trên máy khi ở nền (STT server thì chạy được), WebSocket sống 10 phút trong PiP.

## Server v3: folder tự đặt tên, cách ly folder, câu chờ (15/11/2026, nhánh `v3-server-folders`)

PROTOCOL mục 17, 18, 21 (mục 19, 20 do nhánh khác làm). `cargo test` xanh: 100 đơn vị + 92 tích hợp (thêm `tests/v3.rs` 4,
`tests/v3_isolation.rs` 4, 2 test câu chờ trong `genvoice.rs`), 8 test thật `--ignored`. Clippy không thêm cảnh báo mới.
- **Folder (mục 17)**: `create_folder{name, about?, subject?, clientId?}` (trùng `clientId` trả folder cũ), `update_folder`,
  `folders.items[].about/kind` (`subject` = `kind`). `kind` do model tiện ích gán (`folders::assign_kind`, hạn 3 s), trong lúc
  chờ là đoán theo từ khóa, có câu trả lời thì phát `folders` mới cho mọi máy; lỗi/quá hạn thì giữ đoán, lần `folders` sau hỏi lại.
  `folders.json` cũ đọc thành `kind = subject`, `about = ""`. Skill mới `ngoai-ngu` (ngoại ngữ trên lớp), có trong `--allowedTools`.
  Lượt đầu phiên trong folder có `[folder: tên | mô tả | kiểu dạy: kind]`; `tutor/CLAUDE.md` dặn nạp skill theo `kind` và bám
  phạm vi tên + mô tả, không gợi ý môn/folder khác.
- **Cách ly (mục 18)**: tóm tắt `[memory]`, lời mời ôn, `memory_note` (luôn vào file folder, bỏ `subject` Claude truyền), sửa STT
  (tên folder + giáo trình của folder đó), quiz ôn nhanh (bắt buộc folder), lời chào (`sub` luôn nêu tên folder, `folderId?`),
  `get_home` + tự phát lại sau `turn_end`/`folders`/`sessions`. Phiên không folder: chỉ `profile.md` + file môn v1, không mời ôn.
  **Bỏ hẳn việc tự xếp phiên cũ vào folder theo môn.** Chuyển phiên sang folder khác thì lượt sau đính lại `[folder]` + `[memory]`
  mới (`memory_scope` trong `sessions.json`), lời mời ôn dở của folder cũ bị bỏ. Test khóa: hai folder có `MARKER_ALPHA`/`MARKER_BETA`
  trong memory, kiến thức, đề, tóm tắt tuần, mục tới hạn; không gì của A lọt vào chữ gửi Claude, lời mời ôn, `review`, `knowledge`,
  `exams`, `home`, `greeting`, prompt sửa STT, quiz của B, cũng như phiên không folder.
- **Câu chờ (mục 21)**: `voices.json` có 8 câu (`short-1..3`, `long-1..2`, `vision-1`, `hello-1..2`), `beluga-server
  gen-voice-fillers`, `voices.fillers` + `items[].fillers`, `GET /voice/<voiceId>/<fillerId>.mp3`. `/health` trả `v:3`, `ready.v` = 3.
- **Chạy thật**: tạo clip bằng GenVoice thật: 64 clip (8 giọng x 8 câu, 2328 ký tự), credit 96799 -> 95615 (**1184 credit**);
  cả 64 file là mp3 128 kbps hợp lệ, dài 1,23 đến 3,97 s, hash khác nhau, tổng 3,3 MB, đã commit ở `server/voices/<voiceId>/`
  (workflow `cp -r server/voices` đã gói thư mục con). Gán `kind` bằng DeepSeek thật (`real_kind_assignment`): 5/5 đúng
  ("Tiếng Anh trên lớp" -> `ngoai-ngu`, "Luyện SSAT" -> `anh-ssat`, "Ôn thi vào 10" -> `toan`, "Sinh học" -> `chung`, "Hóa 10" ->
  `hoa`), 0,4 đến 1,1 s mỗi lần, tổng 0,00007 USD.
- **Chưa kiểm chứng**: chưa ai nghe các clip bằng tai (chỉ kiểm định dạng và độ dài); Claude thật chưa chạy với `[folder: …]`
  và skill `ngoai-ngu` (mới kiểm khuôn + cú pháp ví dụ); chưa chạy trên VPS; app iOS chưa dùng gì của v3.

## iOS (`ios/`, `shared/board/`)

### Bản v2 (giao thức v2, 15/11/2026)

CI xanh ở run 43659462176 (commit 10f9565; trước đó 43656665973): `swift test` BelugaCore (thêm `V2Tests.swift`: mọi frame v2 hai chiều,
frame lạ/thiếu trường, `ChatTranscript`), IPA unsigned, 62 ảnh simulator, video demo. App gửi `hello.v = 2`.

**Cấu trúc mới**
- Gốc là chat (giống app Claude): `ChatShell` = NavigationStack (màn chat/home ở gốc, thư mục được push) + ngăn kéo trái.
  Live là một mode của cùng phiên, phủ lên từ dưới (`LiveView` = màn camera/pill/bảng cũ, nút trái là "Về đoạn chat").
  Camera chỉ bật khi vào Live; rời Live thì ngắt tiếng đang nói, tắt mic, tắt camera. Mode của app là gốc, gửi trong
  `settings.mode`; `ready.mode` khác thì app gửi lại `settings`.
- Mọi sự kiện có `seq` đi cả vào transcript chat (một lần, chặn trùng theo `seq`) lẫn timeline; bảng chỉ nhận `step`,
  `show` có `step >= 0`, và `ask`/`done` của lượt có sự kiện live. `say` lọt vào khi đang ở chat thì không phát tiếng.
- Transcript vẽ bằng `chat.html` (WKWebView, `WebPage.swift`); khi trang chưa `ready` thì vẽ bản native tối giản từ
  `ChatTranscript` (BelugaCore). Kiến thức vẽ bằng `knowledge.html`, có bản native dự phòng. Thiếu trang trong bundle mà
  server báo `boardVersion >= 3` thì tải trang từ `/board/`.
- Composer: "+" (Ảnh tối đa 30, Chụp ảnh, Tệp PDF/ảnh, Model và mức nghĩ), ô chữ nhiều dòng, mic (chạm để bật/tắt hoặc
  giữ để nói), Live; có chữ hoặc tệp thì Live đổi thành Gửi. Tệp tải ngay khi chọn qua `POST /upload` (ảnh 2000 px,
  JPEG 0,8), chip có vòng tiến độ, lỗi thì chạm để tải lại; còn tệp đang tải thì không gửi được.
- Đọc chính tả: STT server gửi `audio_start{draft}`; STT máy gửi `user_text{draft, via:"voice"}`, chờ `heard{draft}` tối đa
  3 giây rồi dùng bản gốc (server chỉ trả `heard` khi có sửa); tắt "Sửa lỗi nhận dạng giọng" thì đặt thẳng vào ô.
- Thư mục: tạo (tên + môn), đổi tên, xóa (có xác nhận), chuyển/đổi tên/xóa phiên (menu giữ, vuốt); xóa phiên đang mở thì
  mở phiên mới trước (server từ chối xóa phiên đang mở). Màn thư mục có 4 tab: Phiên, Kiến thức, Ôn tập, Đề.
- Thêm đề: sheet chọn ảnh/PDF + mục đích, tải hết rồi `ingest_start`; tiến độ đẩy vào `knowledge.progress`.
  Tạo đề: hỏi yêu cầu thêm, `gen_exam`, xong thì tự xuất PDF. Xuất PDF: WKWebView ẩn đặt ngoài màn hình trong cửa sổ,
  chờ `exam_ready` hoặc `dataset.ready == "1"` (tối đa 25 s), `UIPrintPageRenderer` + `viewPrintFormatter`, A4 lề 28 pt,
  mở QuickLook (có nút chia sẻ). Bỏ `dev*.html/js/json` của gói web khỏi bundle bằng script sau build.
- Lời chào: `get_greeting{localTime}` mỗi lần `ready`; trước đó dùng danh sách dự phòng theo giờ (BelugaCore, có test).
  Sáu hình nét vẽ bằng Canvas + TimelineView 30 fps, chỉ nét, màu theo foreground, Reduce Motion thì đứng yên.

**Đã kiểm chứng bằng screenshot trên simulator (mock, run 43656665973)** — đã xem: home sáng/tối (mèo đi, câu chào
serif, gợi ý), chat đang stream (KaTeX của `chat.html`, khối math chèn giữa, đoạn đang gõ dở), chat có tệp (ảnh, PDF trong
lượt người dùng; composer có 3 chip, một chip đang tải 45 %, nút Gửi tắt), ngăn kéo (thư mục + phiên rời, dấu Live), thư mục
tab Phiên, Kiến thức (`knowledge.html`: tổng quan, mức độ, loại câu, tiến độ), đang nạp đề (7/24, số câu/chủ đề, nút Huỷ),
Ôn tập (Ôn nhanh, thanh trạng thái chủ đề, danh sách), Đề (đang viết đề + danh sách), PDF đề trong QuickLook (2 trang,
đáp án trang sau), chọn model, hạn mức và chi phí, xem lại bài giảng (bảng chỉ đọc, "Bước 4 trên 4"), cài đặt, và toàn bộ
cảnh live cũ. Ảnh `chatflow-*`: gửi câu hỏi thật qua mock transport, câu trả lời stream rồi chốt. Ảnh `flow-*`: luồng live.
Sau khi xem đã sửa (và xem lại ở run 43659462176): nút Live/Gửi bị nhạt trong lớp kính (đổi sang `.glassProminent` mực đen/trắng), giờ làm mới hạn mức theo
ngôn ngữ app, tên khung hạn mức, `limit.utilization`, `usage.exam`; mock dùng `knowledge.sample.json` thật của server.

**Chỉ biên dịch, chưa thấy chạy**: tải tệp thật (`/upload` với Bearer, tiến độ từ `URLSessionTaskDelegate`), mở tệp từ
transcript (`open_file` → `GET /file` → QuickLook), `open_url`, `ask_tap`, copy/retry; đọc chính tả thật (cả hai đường);
camera chụp trong composer; menu "+", PhotosPicker và fileImporter (không mở được trong screenshot); đổi tên/xóa/chuyển;
nút "Thêm đề" trong `knowledge.html` (`add_exams`), `ingest_cancel`, `open_topic`; `Ôn nhanh` (kickoff `review_quiz`);
tải trang web từ server khi bundle thiếu.

**Cần iPhone thật**: mọi thứ của bản v1 bên dưới, cộng: tải ảnh lớn qua Tailscale, PDF xuất từ trang `/exam` thật (KaTeX
vẽ xong trước khi in, ngắt trang), nhận dạng giọng khi đọc chính tả, ngăn kéo vuốt bằng tay, cảm giác vuốt bước trên bảng
(panel chỉ nhận kéo dọc ở thanh tiêu đề, ngang thuộc về trang web).

**Nghi vấn còn mở (v2)**
- Một bản `WKWebView` cho bảng dùng chung giữa Live và màn xem lại; hai chỗ không bao giờ hiện cùng lúc nên ổn, nhưng nếu
  sau này cho xem lại ngay trong Live thì phải tách.
- Xem lại bài cũ mở hẳn phiên đó (`open_session`), nên sau khi đóng, phiên hiện tại là phiên cũ.
- Hiện tất cả phiên rồi lọc theo thư mục ở máy; nếu có hàng nghìn phiên thì nên dùng `list_sessions{folderId}`.
- Native fallback của transcript chỉ hiện TeX thô (chỉ dùng khi `chat.html` lỗi).

### Bản v1

Cập nhật 14/11/2026. CI xanh ở run 43591800568 (commit f640c8b): `swift test` BelugaCore, IPA unsigned
(đúng cấu trúc, không `_CodeSignature`, không provisioning profile), 30 screenshot simulator, video demo.

**Đã kiểm chứng bằng screenshot và video trên simulator (mock, `-mock 1`)**
- Đã xem cả 24 ảnh cảnh (12 cảnh x sáng/tối), 6 ảnh flow và 3 bản icon.
- Phụ đề nằm ở vùng camera ngay trên mép bảng, không còn che bảng; cuối bảng có đệm 128 px nên không
  khuất sau nút chụp, pill, nút thu bảng (thấy ở cảnh lesson, ask, done và trong video).
- Đồ thị: nhãn điểm "2", "3" đặt cách xa đường cong và trục (tự chọn vị trí thoáng nhất quanh điểm),
  nhãn trục trùng với nhãn điểm đã bỏ.
- Pill kiểu "quầng sáng" (run 43595441711): viên nang 200x64 là Liquid Glass hệ thống nhuộm đen, thêm lớp nền
  tối bên trong nên ở cả chế độ sáng lẫn tối đều là viên nang tối; quầng sáng trắng-xám dâng từ mép dưới, cắt
  theo viên nang, một màu duy nhất `Palette.glow` (đổi một dòng trong `Tokens.swift` để chuyển màu). Chiều cao
  và độ sáng bám mức âm thật đã làm mượt (attack 60 ms, release 250 ms; mức 0 thì tắt hẳn); mép trên gợn nhẹ,
  pha gợn chỉ trôi khi có tiếng. listening = quầng phẳng theo mic; speaking = quầng dạng vòm (giữa cao hơn) theo
  mức đầu ra của engine (cả mp3 lẫn giọng hệ thống đều đi qua engine nên đo thật) + biểu tượng loa; thinking =
  dải mờ thở chậm ở đáy (trạng thái duy nhất chuyển động khi im); tool = vệt sáng quét một lần mỗi 1,4 s;
  asking = đáy sáng nhẹ đứng yên + micro; done = quầng khép xuống một lần + tick; idle = chỉ còn viền;
  offline = viền đứt nét + biểu tượng mất sóng. Reduce Motion: bỏ gợn, thinking/tool đứng yên.
  Trích khung hình video (4 khung/giây) thấy quầng listening và speaking đổi độ cao giữa các khung, có khung
  tắt hẳn ở quãng nghỉ. Mock `-mock 1`: mức âm giả có âm tiết và quãng nghỉ thật; cảnh screenshot giữ mức cố định.
  Chưa đo được: độ mượt 60 fps trên máy thật (Canvas + blur, vẽ lại Path mỗi khung, không tối ưu thêm).
  Nút tròn hai bên 48 pt, pill 64 pt cao: vùng chạm đều trên 44 pt.
- Trang tiến độ (từ danh sách phiên hoặc cài đặt, hoặc `-mockScene progress`): từng môn với Đang yếu
  (chủ đề, ghi chú, số lần sai, ngày ôn hoặc "Đến hạn ôn"), Đã vững, Đã học gần đây, rồi Cách giảng hợp.
  Trạng thái rỗng, đang tải và chưa kết nối viết riêng. Chữ phẳng trên nền hệ thống, không thẻ.
- Khối `review_offer` (thẻ "Ôn lại": chủ đề, môn, lần cuối, ghi chú) và cảnh `-mockScene review`. Gói bảng
  tăng lên `version 2`; server đọc version từ `shared/board/version.json` nên tự báo 2.
- Video `demo-video` (33,6 s, h264, 1206x2622, khoảng 18 MB): trích khung hình mỗi 2 giây thấy đúng
  trình tự idle, nghe, nghĩ, bảng trượt lên từng bước (Đọc đề, Tìm nghiệm, Xét dấu), pill "đến lượt
  bạn", nghe câu trả lời, nghĩ, nói, Kết luận, Xong bài, về idle.
- Icon vẽ lại lần hai: ba khối đặc cùng một màu (thân bo tròn, trán bầu hình tròn, đuôi hai thùy hếch lên) và một
  chấm mắt, không miệng, không vây lưng; bản sáng, tối, tinted xem ở cỡ lớn và 40 px đều đọc là cá voi trắng.
  Nguồn SVG ở `ios/design/icon*.svg`. Vẫn nên để chủ nhà duyệt hình.
- Tương phản: `Ink.tertiary` 0,38 lên 0,55, `Ink.secondary` 0,62 lên 0,68; `--ink-3` của bảng 0,38 lên 0,6
  (trước đó nhãn nhỏ chỉ khoảng 2,7:1).

**Sửa sau khi đọc mã đường chạy thật (chưa chạy được trên thiết bị)**
- Quyền: camera xin lúc mở app; micro và nhận dạng giọng xin ở lần chạm pill đầu tiên (lần đó chỉ xin quyền,
  hiện thông báo "chạm giữ lần nữa"). Bị từ chối thì hiện khung điềm đạm có nút "Mở Cài đặt"; quay lại app
  từ Cài đặt thì tự gỡ khung và bật lại camera.
- `bad_pair` mở thẳng Cài đặt (ô mã ghép đôi); nhập lại cùng mã vẫn nối lại được (trước đó bị bỏ qua).
  Vào foreground thì nối lại ngay, không chờ backoff.
- Ảnh chụp: đặt `videoRotationAngle = 90` cho photo output (app chỉ dọc; trước đó ảnh có thể ra ngang).
  Chụp lỗi thì báo nhẹ trên màn hình thay vì im lặng.
- Chạm pill khi đang nói: dừng tiếng ngay, rồi mở mic (giữ để nói) hoặc giữ nghe rảnh tay đang bật.
- AVAudioEngine: khởi động lại khi đổi route và sau cuộc gọi; đầu vào voice processing được tắt tiếng
  (`isVoiceProcessingInputMuted`) trừ lúc đang nghe.
- Bảng luôn nằm trong cây view và trượt ra ngoài màn hình khi ẩn (cách cũ chèn/gỡ bằng transition làm bảng
  không hiện trong luồng mock). Lịch sử/snapshot vẽ không animation.

**Đã đọc mã và thấy đúng (không đổi)**: `hello` gửi `pairCode`/`pairToken`, `sessionId`, `lastSeq`, `settings`;
`pairToken` lưu Keychain; backoff 0,5 s tới 15 s có nhiễu, gửi `lastSeq`; `played{seq}` gửi sau mỗi câu và mỗi
sự kiện bảng; WAV PCM16 mono 16 kHz header RIFF đủ 44 byte, gửi từng khúc 64 KB; không có tap micro khi
không nghe.

**Chưa kiểm chứng (cần iPhone thật)**
- Camera, micro, nhận dạng giọng, phát tiếng thật, khử vọng, ngắt lời, rảnh tay, âm báo, rung, WebSocket
  qua Tailscale, ghép đôi, tự nối lại, chụp theo `capture_request` trong 8 giây.
- Đường nghe qua server (WAV) và phát mp3 từ server: có mã, chưa chạy với server thật.
- Hộp xin quyền và hành vi sau khi từ chối: chỉ đọc mã.

**Nghi vấn còn mở**
- Mic cam: `AVAudioEngine` với voice processing chạy suốt phiên nên chấm cam/micro của hệ thống có thể sáng
  cả khi không nghe, dù tiếng vào đã tắt. Nếu phiền thì phải dựng lại engine mỗi lần nghe.
- Audio session dùng mode `.default` + `defaultToSpeaker` + voice processing của engine. Nếu tiếng ra loa nhỏ
  hoặc còn vọng, thử đổi sang mode `.voiceChat`.
- `AVSpeechSynthesizer.write` với giọng vi-VN: nếu máy chưa tải giọng thì không có tiếng, watchdog 4 giây
  cho bài giảng đi tiếp (không đọc được câu đó).
- Tiếng mp3 dừng giữa chừng (`fileNode.stop()`): giả định completion handler vẫn được gọi; nếu không thì
  task phát bị treo nhưng không chặn câu sau.
- Nhận dạng giọng trên máy với `requiresOnDeviceRecognition`: vi-VN có thể không hỗ trợ on-device trên máy cũ.
- Phụ đề dài 3 dòng khi bảng đang mở có thể chạm thanh tiêu đề trên iPhone nhỏ (mới xem ở simulator iPhone 17).
- Tiêu đề bước đã cách tên bài 24 pt khi chưa cuộn (header đệm 8 + trang đệm 16) và mờ dần dưới mép trên khi
  cuộn; khi cuộn dở, chữ tiêu đề có thể bị mờ nửa chừng (chủ ý, không cắt gắt).
- Định dạng ngày của `progress` (server gửi `YYYY-MM-DD`) đã khớp mã server; phần còn lại của khung progress
  đọc theo PROTOCOL, chưa thử với server thật.

## Quyết định đã chọn

- **Bố cục repo:** `ios/` (app), `server/` (Rust trên PC), `shared/board/` (bộ vẽ bảng, dùng chung),
  `tutor/` (thư mục làm việc của Claude Code: prompt gia sư, sau này là skill từng môn và memory),
  `docs/PROTOCOL.md` (hợp đồng giữa các phần).
- **Runner:** GitHub có image Xcode 27 (`xcode-27-arm64`, macOS 27, simulator iOS 27.x). App đặt
  tối thiểu iOS 26.
- **Bài giảng là văn bản theo dòng** (lời nói / `@lệnh {json}`), không dùng tool cho từng bước:
  nhanh hơn vì không tốn một vòng gọi tool cho mỗi khối. Chỉ chụp ảnh mới là tool.
- **Đồng bộ lời nói với bảng** làm ở điện thoại bằng timeline theo `seq`.
- **Bảng là gói web trong WKWebView** (KaTeX + mhchem), server cũng phục vụ gói này, nên thêm kiểu
  khối mới không phải build lại app.
- **Giọng nói:** GenVoice (bên thứ ba bán lại ElevenLabs, API bất đồng bộ) là lựa chọn số 1 vì gói
  Free của ElevenLabs không cho gọi giọng thư viện qua API (HTTP 402). Thứ tự: GenVoice, ElevenLabs
  trực tiếp, cuối cùng là giọng và nhận dạng của iOS. Giọng mặc định: "Chi" (nữ trẻ, giọng Bắc).
- **Địa chỉ PC mặc định không nằm trong repo public:** đưa vào app lúc build qua secret
  `BELUGA_DEFAULT_HOST` của GitHub Actions; sửa được trong cài đặt app.
- **Claude Code không có quyền ghi:** chạy với danh sách tool tối thiểu, cwd là `tutor/`.
- **OpenCode worker:** chưa dùng ở đợt này; ba ưu tiên đầu đều là việc thiết kế và tích hợp, không
  có phần lặp lại đủ lớn để đáng viết brief.

## Server (Rust, `server/`)

**Giao thức v2 (15/11/2026, PROTOCOL mục 7-12, 15; trừ module đề mục 11, 13)**
- Xong, có test giả (Claude giả + model tiện ích giả + điện thoại giả, `tests/v2.rs` 14 test, cộng test đơn vị trong từng
  module): chế độ chat (`ChatParser`: markdown chảy qua `chat_delta`, đóng thành `chat` ở mỗi chỉ thị và cuối lượt,
  `@show` có `step:-1`, `@step` thành `### tiêu đề`, dòng `@` lạ hoặc nằm trong khối ``` là chữ thường, không TTS),
  `[mode: ...]` chỉ khi đổi, `user` (ghi nhật ký cả hai mode), tệp đính kèm thành image/document block, `no_vision`,
  đọc chính tả (`draft`, cả STT máy lẫn server), sửa STT bằng model tiện ích (chỉ lời nói, quá 2,5 s dùng bản gốc),
  folder (`server/data/folders.json`) và mọi tin nhắn phiên/folder, xếp phiên cũ vào folder theo môn một lần,
  memory theo folder (`tutor/memory/folders/<id>.md`), `understood` + `topicId`, tóm tắt `[memory]` có vị trí trên trường
  từ `knowledge.json` (chỉ đọc), tên phiên tự đặt, compact (phiên Claude mới `claudeId`, đính tóm tắt vào lượt kế),
  `/upload` + `/file` (pairToken), danh mục model (`models.json` / dựng sẵn / `models.example.json`), effort theo model,
  `usage.jsonl` + `get_usage` + tự phát `usage`, `get_review`, `get_weekly`, `kickoff:"review_quiz"`, lời chào (cache 3 giờ
  và theo buổi, danh sách dự phòng). Module đề: xem đoạn dưới.
- Model tiện ích (`src/util_llm.rs`): DeepSeek `deepseek-flash` qua `https://api.deepseek.com/chat/completions` với
  `thinking:{type:"disabled"}` (đo: khoảng 1 s cho một câu; bật thinking thì 2 s và tốn token suy nghĩ), dự phòng OpenRouter
  `deepseek/deepseek-v4.1-flash` với `reasoning.enabled=false` (gọi thật 1 lần, 1,7 s). `/models` của DeepSeek hôm nay chỉ có
  `deepseek-flash` (đọc được ảnh) và `deepseek-v4-pro`; không còn `deepseek-chat`.
- **Đã chạy thật** (`tests/real_v2.rs`, `--ignored`, một phiên chat): haiku (gói Claude) -> `deepseek` (DeepSeek
  `https://api.deepseek.com/anthropic`) -> `openrouter-haiku` (OpenRouter `https://openrouter.ai/api`,
  `anthropic/claude-haiku-5.5`) -> lại haiku, cùng một session Claude Code nối bằng `--resume` qua ba nhà cung cấp, cả bốn lượt
  trả đúng và lượt cuối nhớ phép tính đầu (không lỗi chữ ký thinking khi quay về Claude). Mỗi lượt 1,2 đến 1,9 s. Tên phiên
  tự đặt "Toán · Phép cộng cơ bản · 15/11"; STT "tam thứt bật hai" -> "tam thức bậc hai" (`heard.raw` giữ bản gốc); ảnh tải qua
  `/upload` rồi gửi kèm: haiku chép đúng đề trong ảnh; `usage` có `limit` thật (`seven_day`, `allowed_warning`); lời chào thật.
  Gọi thẳng endpoint Anthropic của DeepSeek với ảnh: `deepseek-flash` đọc đúng đề nên mục `deepseek` để `vision:true`.
- Giá: `usage` trong `result` là của từng lượt, còn `total_cost_usd` cộng dồn theo tiến trình `claude` (đo thật hai lượt liền),
  nên chi phí lượt = hiệu số. Với nhà cung cấp ngoài gói, `costUsd` tính theo `price` trong danh mục (giá tham khảo, sửa được
  trong `models.json`), vì con số của Claude Code cho model lạ là ước lượng sai.
- **Bỏ skill dựng sẵn:** `CLAUDE_CODE_DISABLE_BUNDLED_SKILLS=1` bỏ 14 trong 17; ba cái còn lại (`design`, `doctor`,
  `plugin-authoring`) tắt bằng `--settings` với `skillOverrides: off` (file `server/data/mcp/tutor-settings.json`). `init` thật
  báo đúng 8 skill môn học với cả ba nhà cung cấp, và `Skill {"skill":"toan"}` vẫn chạy.
- Chưa kiểm chứng: `--effort` với DeepSeek/OpenRouter (danh mục để `efforts:[]`); compact và tóm tắt tuần với model thật
  (chỉ test giả); PDF thật gửi cho Claude; ảnh qua `deepseek` trong Claude Code (mới gọi thẳng API); chạy trên Ubuntu.
  Ở lượt có tool, haiku nói "Để tớ nạp kiến thức môn Toán đã" dù prompt cấm nhắc việc nạp skill.

**Module đề nối vào server (15/11/2026)**: nhánh `worktree-agent-ae4e3848a4203543d` (module `src/study/`) đã merge. Đã nối
`ingest_start` (fileId -> tệp đã tải, job chạy nền, sự kiện gửi mọi điện thoại, xong thì `knowledge` + `folders`), `ingest_cancel`,
`get_knowledge`, `gen_exam` (sự kiện `exam` rồi `exams`), `list_exams`, `delete_exam`, `GET /exam/<id>`, xóa folder thì xóa dữ
liệu đề, `folders.items[].ingest`, `usage.ingest`/`usage.exam`. Kiến thức dùng cho gia sư: tóm tắt `[memory]` (đang học / đã học /
chưa học trên trường), từ khóa sửa STT, `review.topics`. Test giả `tests/v2_study.rs` (3 test, gồm job sống sót khi điện thoại
rớt và hủy job). **Chạy thật** (`real_v2_exam_matrix`, tutor giả, OpenRouter thật, 4 ảnh từ `tests/fixtures/study`): nạp
94,6 s (đọc 34 s, gộp 60 s), 31 câu, 17 chủ đề, 1 cấu trúc đề, 0,0176 USD; tạo đề 20 câu 53 s, 0,0083 USD; `GET /exam` trả
HTML 21 KB; tóm tắt `[memory]` sinh ra đúng ba dòng trên trường. Tổng tiền OpenRouter cho đợt nối này khoảng 0,05 USD (gồm một
lần chạy hỏng do test chờ quá ngắn). Chưa kiểm chứng: PDF qua WebSocket, nạp lần hai gộp vào kiến thức cũ qua WebSocket, mở
trang đề trong app.

**Chọn model nạp đề bằng bench (16/11/2026, nhánh `v3-ingest-harness`)**: `examples/ingest_bench.rs`, bộ `all` (8 trang ảnh,
71 câu, 125 đoạn công thức, 96 cụm tiếng Việt trong `tests/fixtures/study/ground_truth.json`), mỗi cấu hình 3 lần, thư mục mới
mỗi lần (không dùng cache trang). Chạy sau khi sửa `parse_json_loose` (LaTeX không nhân đôi `\`) và sửa bộ chấm (`x²`, `√(…)`).
Số là trung bình 3 lần (min–max trong ngoặc).

| Cấu hình | Đọc / leo thang / gộp | Câu khớp | Thừa | Loại câu | Công thức | Tiếng Việt | Leo thang | Gộp lỗi | Thời gian | Tiền |
|---|---|---|---|---|---|---|---|---|---|---|
| `flash` | Flash / không / Flash | 71/71 | 1 | 100% | 124/125 | 95/96 | (tắt) | 0/3 | 29,8 s (28,0–30,7) | 0,0036 USD |
| `haiku` | Haiku / không / Haiku | 71/71 | 0 | 100% | 120/125 (118–125) | 96/96 | (tắt) | 2/3 | 16,8 s (14,7–18,7) | 0,0122 USD |
| `hybrid` | Flash / Haiku / Haiku | 71/71 | 1 | 100% | 124/125 | 95/96 | 0/24 trang | 2/3 | 15,0 s (12,3–19,8) | 0,0044 USD |
| **`default` mới** | Flash / Haiku / Flash | 71/71 | 1 | 100% | 124/125 | 95/96 | 0/24 trang | 0/3 | 46,3 s (30,1–54,5) | 0,0044 USD |

Đọc trang chiếm 7,7–8,4 s với Flash, 8,6–10,9 s với Haiku; phần còn lại là gộp. Lỗi duy nhất của Flash lặp lại ở cả 9 lần:
`de1` câu I.6 ("Căn bậc ba của $-27$ là", các phương án tách thành một câu thừa không có phần, nên thiếu `\pm 3` và
"không tồn tại"). Haiku không suy luận viết công thức kiểu chữ thường ở trang `hard_2col` trong 2/3 lần (`7/2` thay vì
`\frac{7}{2}`, `Â` thay vì `\widehat{A}`): mất 7 công thức. Đợt trước (agent cũ, trước khi sửa parser, chấm lại bằng bộ chấm mới):
`haiku-high` 124/125, 54 s, 0,0269 USD, gộp lỗi 1/3; `flash-think` 124–125/125, 56 s, 0,0086 USD.

"Gộp lỗi" = model gộp trả cây không dùng nổi một nửa nhóm câu, job rơi về xếp theo tên chương/chủ đề đã đọc (vẫn ra kiến thức,
nhưng không gom dạng bài, không có `method`). Nguyên nhân với Haiku: qua OpenRouter với `json_schema` strict, Haiku trả đúng cái
khung rỗng (`{"chapters":[{"title":"Căn bậc hai…","topics":[{"forms":[],…}]}]}`), cả hai lần thử, nên lỗi nhanh (4–5 s) và
trông như rẻ/nhanh. Thử bỏ schema cho Haiku (`hybrid`, 3 lần): gộp thật nhưng 31–113 s, 0,0075–0,0117 USD, vẫn lỗi 1/3 (JSON
hỏng/cắt). Flash gộp (không có `json_schema`, chỉ `json_object`): 0 lỗi trong 6 lần (`flash` và `default`), trong đó 2 lần
lần đầu trả JSON hỏng và lần thử lại qua.

**Mặc định chọn**: đọc bằng `deepseek-flash`, leo thang và PDF bằng Haiku (giữ nguyên), **gộp bằng `deepseek-flash`** (trước là
Haiku). Lý do: độ chính xác đọc của Flash bằng các cấu hình đắt hơn (124/125, 95/96) và ổn định, rẻ hơn Haiku khoảng 3 lần;
leo thang không tốn gì khi không có trang bị cờ (0/24 trang ở bench này) nhưng là lưới an toàn cho trang khó và là đường đọc
PDF duy nhất (DeepSeek không nhận PDF); gộp bằng Haiku hỏng 2/3 lần nên số thời gian đẹp của `hybrid` là giả. Cái giá: gộp Flash
chậm hơn (20–46 s), thời gian cả job 30–55 s. Ghi đè bằng `BELUGA_MERGE_MODEL`.

Lúc đó còn nợ: leo thang chưa từng bật trong bench (0/24 trang bị cờ); bộ `pdf` chưa chạy; Flash gộp đôi khi trả JSON hỏng ở
lần đầu (log chỉ có 400 ký tự đầu); lỗi I.6 của Flash. Tiền API đợt đó khoảng 0,10 USD (OpenRouter + DeepSeek). Cả bốn việc đã
làm ở đoạn dưới.

**Sửa nạp đề sau bench (28/11/2026, nhánh `v3-ingest-fix`)**: bốn việc nợ ở trên, đo lại bằng chính bench đó.

- **I.6 của Flash: nguyên nhân không phải "phương án tách thành câu thừa" mà là chỗ ghép hai trang.** Câu 6 nằm ngay mép trang 1 và
  trang 2 (hai ảnh chụp chồng nhau). Trang 1 chỉ thấy đề cắt cụt "Căn bậc ba của $-27$ là" (`sec:"I"`, không phương án); trang 2
  thấy nguyên câu nhưng không có dòng tiêu đề phần, nên Flash ghi `sec:""` cho mọi câu của trang đó. Khử trùng ở mép (`stitch`) so
  cả `sec` ("I" khác ""), nên giữ câu cắt cụt (chấm thành I.6, mất `\pm 3` và "không tồn tại") và thêm câu đầy đủ thành câu thừa;
  các câu 7–12 cũng mất phần nên cấu trúc đề đọc sai. Không lúc nào cũng dính: chạy lại hôm nay với mã cũ, 2 trong 5 lần Flash dính
  (khi trang 1 bỏ luôn câu cắt cụt thì không lỗi). Sửa bằng xử lý sau (không đổi prompt, cache trang vẫn dùng): câu của trang tiếp
  nối kế thừa `sec` của tài liệu (khi đánh số bắt đầu lại thì lấy đầu mục in ở cuối trang trước, ví dụ "PHẦN II" ở cuối trang 1 của
  `de2.pdf`), so khớp ở mép chấp nhận `sec` rỗng, và "câu" chỉ gồm phương án ("A. … D. …" hoặc "C. … D. …" nối tiếp, số câu rỗng hay
  trùng câu trước) được nối lại vào câu trước, trong trang lẫn qua mép trang (phòng đúng dạng lỗi NOTES từng đoán; heuristic này chưa
  thấy xảy ra thật). Test `stitch_keeps_one_question_across_the_border_when_the_next_page_has_no_section_label` dựng từ đầu ra thật.
- **JSON gộp hỏng ở lần đầu.** `call_json` giờ ghi nguyên văn trả lời bị từ chối vào
  `data/folders/<folderId>/ingest/debug/<tag>-<ms>-a<lần>-<mã>.txt` (không in ra stdout). Bắt được hai mẫu thật, đều `finish=stop`:
  (1) Flash đếm sai ngoặc ở chỗ đóng chương: viết `]}]},` thay vì `]}]}]},`, nên các chương sau nằm trong `topics` của chương 1 và
  văn bản thiếu `]}` ở cuối (5757 ký tự); (2) `{"id":"","","title":…}`, một chuỗi rỗng thừa ở vị trí khóa, ngoặc vẫn cân (15552 ký
  tự). Sửa: `parse_json_loose` đóng ngoặc còn mở ở cuối (không đoán khi ngoặc đóng lệch loại hoặc cụt giữa chuỗi) và bỏ `""` thừa ở
  vị trí khóa (chỉ chuỗi rỗng, không mất dữ liệu); khâu gộp nhấc object có `topics` mà không có `forms` về mức chương
  (`hoist_chapters`) trước khi kiểm và áp dụng. Hai test dùng mẫu thật đã cắt gọn. Tần suất: với mã mới, khoảng 6 trong 53 lần gọi
  gộp trả JSON hỏng ở lần đầu (cả hai mẫu trên và dạng thiếu ngoặc lặp lại); mẫu (1) và (2) giờ qua ngay lần đầu, nên không còn
  tốn lần thử lại. Các lỗi khác (ví dụ cụt vì hết token) vẫn đi đường thử lại cũ.
- **Bộ `pdf` (`de2.pdf`, 2 trang, Haiku đọc PDF) đã chạy.** Bộ này chưa có đáp án nên bench báo "0/0, 20 câu thừa"; đã viết đáp án
  20 câu từ `de2.html` (`hard_pages.py` + `ground_truth.json`). Kết quả (2 lần chạy với hai bản mã gần giống nhau): 20/20 câu khớp, 0
  thừa, công thức 30/30, tiếng Việt 29/29, loại câu 18/20 (Haiku gán "short" cho 1a, 1b của phần tự luận; chưa sửa), 14,0–18,7 s,
  0,0028–0,0033 USD, 0/1 trang leo thang (Haiku vốn là mô hình đọc PDF). Lần đầu `sec` của cả phần tự luận bị rỗng vì "PHẦN II" ở
  cuối trang 1 không kèm câu nào; đã sửa bằng việc kế thừa đầu mục nói ở trên.
- **Leo thang chạy thật một lần.** `BELUGA_FORCE_ESCALATE=1,3` (số thứ tự trang 0, bench: `--force-escalate 1`) ép các trang đó sang
  mô hình leo thang dù Flash đọc sạch. Chạy bộ `all` với `--force-escalate 1` (trang `de1_p2`): ghi chú "chưa chắc (ép đọc lại để
  thử), đọc lại bằng Haiku", Haiku đọc 7 câu trong 7,0 s, 0,0010 USD, lưu cache trang đúng khóa Haiku; cả 7 câu của Haiku vào
  `records.json` (câu 6 đủ phương án, `sec` "I" kế thừa) và qua gộp; chấm 71/71, 0 thừa, công thức 125/125, tiếng Việt 95/96 (một lần
  Flash đọc "mangan" ở `hard_chem` A.3 thay vì "manganese"), 33,6 s, 0,0045 USD. Mới thử một trang một lần; nhánh sau cổng "lệch số
  câu giữa hai trang" vẫn chỉ có test giả.

Bench `all`, cấu hình `default` (Flash đọc / Haiku leo thang / Flash gộp), 3 lần, thư mục mới mỗi lần, mã sau khi sửa
(trung bình, min–max trong ngoặc):

| Cấu hình | Đọc / leo thang / gộp | Câu khớp | Thừa | Loại câu | Công thức | Tiếng Việt | Leo thang | Gộp lỗi | Thời gian | Tiền |
|---|---|---|---|---|---|---|---|---|---|---|
| **`default` sau sửa** | Flash / Haiku / Flash | 71/71 | 0 | 100% | 125/125 | 96/96 | 0/24 trang | 0/3 | 31,6 s (30,8–32,2) | 0,0036 USD (0,0035–0,0037) |

Cùng bộ, lượt chạy ngay trước đó, trên mã chưa có bước bỏ chuỗi rỗng thừa (3 lần, một lần gộp phải thử lại vì mẫu 2): 71/71, 0 thừa, công thức 125/125, tiếng
Việt 96/96, thời gian 29,8–55,5 s. Đọc trang 7,9–8,4 s, gộp 22–25 s khi gộp qua ngay lần đầu.

Tiền API thật cho cả đợt sửa này (59 lần chạy bench, nhiều lần chỉ để bắt mẫu lỗi và đo tần suất): khoảng 0,12 USD theo số bench tự
cộng (OpenRouter + DeepSeek; không đối chiếu với trang tính tiền của nhà cung cấp). Chưa làm: đo lại chất lượng đọc ảnh thật của
điện thoại (mọi trang đều là ảnh dựng từ HTML), nạp qua WebSocket với PDF, nạp lần hai gộp vào kiến thức cũ bằng bench. Rủi ro còn
lại: bước đóng ngoặc cũng áp dụng cho trả lời đọc trang (đã có kiểm cục bộ phía sau); loại câu "short" sai ở phần tự luận của PDF
chưa có luật sửa; kế thừa `sec` đoán theo số thứ tự câu, sai nếu trang tiếp nối đổi phần mà không in đầu mục và không bắt đầu lại
từ số nhỏ hơn.

**Đã xong và đã kiểm chứng**
- Parser dòng bài giảng streaming (`src/parser.rs`): đủ quy tắc PROTOCOL mục 2, 19 test (mảnh cắt giữa dòng/JSON/UTF-8, CRLF, LaTeX có dấu gạch chéo ngược kép, `@show` trước `@step`, dòng `@` hỏng, bỏ sau `@ask`, cắt câu >220).
- Server axum: `/health`, `/board/*`, `/ws`, ghép đôi (mã 6 số lưu `server/data/pair.json`, đổi lấy `pairToken`), phiên + nhật ký sự kiện (`server/data/sessions/<id>.jsonl`), `snapshot` khi nối lại bằng `lastSeq`, `open_session`/`list_sessions`, `interrupt`, `played`, `capture_request`/`photo`, TTS/STT sau interface (có bản giả).
- Chế độ `--mock`: Claude giả phát kịch bản theo mảnh 9 ký tự qua đúng parser thật.
- Driver Claude thật (`src/brain/claude.rs`) chạy thật với claude 2.1.325: một lượt có gọi `capture_photo` (ảnh JPEG giả vẽ `x^2 - 5x + 6 > 0`, Claude đọc đúng đề và trả lời đúng định dạng dòng), ngắt lời giữa lượt, lượt tiếp sau ngắt trong cùng tiến trình, khởi động lại server rồi `--resume` giữ nguyên ngữ cảnh. Tổng cộng khoảng 5 lượt `haiku` ngắn.
- ElevenLabs trực tiếp: (đợt đầu) gọi thật 1 lần, gói Free trả HTTP 402 `paid_plan_required`, server rơi về giọng thiết bị. Chủ nhà đã bỏ key ElevenLabs, nên nhánh này chỉ còn là dự phòng chưa kiểm chứng.
- Test: `cargo test` = 58 đơn vị + 48 tích hợp (12 luồng chính với Claude giả, 13 GenVoice giả, 10 MCP chung, 9 memory/ôn lại/tiến độ, 4 skill), xanh, 0 fail; thêm 3 test thật `--ignored` (2 Claude, 1 GenVoice) tốn hạn mức/credit.
- **Memory, mời ôn, tiến độ, môn học (PROTOCOL mục 6): đã xong, test xanh, và đã chạy thật một lần với Claude thật (xem "Bài thử thật đầu-cuối").** `src/memory.rs`: file `tutor/memory/profile.md` và `<môn>.md` (gitignore, sửa tay được, dòng không theo khuôn giữ nguyên, ghi atomic), `memory_note` trên route MCP theo phiên, lịch ôn thuần (sai: mai ôn; đúng: lên bậc 3, 7, 14 ngày; hai lần đúng liên tiếp: "Đã vững"), tóm tắt `[memory]` (<= 12 dòng) đính vào lượt đầu của phiên một lần (cờ `memory_sent` lưu trong `sessions.json`, không đính lại sau khởi động lại hay `--resume`), lời mời ôn do server tự phát đầu phiên mới (`say` + `step` + `show review_offer` + `turn_end`, có tiếng, một lần mỗi phiên, lượt kế tiếp kèm `[ôn lại: <môn> · <chủ đề> · <ghi chú>]`, còn nhớ sau khởi động lại), `get_progress` -> `progress`. Tám skill môn học ở `tutor/.claude/skills/` (40 đến 80 dòng, `tests/skills.rs` kiểm tra khuôn và mọi ví dụ `@lệnh` đi qua parser thật không bị bỏ).
- **Kiểm tra nghi vấn "gắn nhầm tiếng" (hai câu cùng 35153 byte): không phải lỗi.** Mã gắn tiếng theo task id của từng câu (`seq` và văn bản đóng gói trong task của chính nó; URL kết quả lấy từ đúng task đó), không có chỗ nào dùng thứ tự hoàn thành. Test mới `each_sentence_gets_its_own_audio_when_tasks_finish_out_of_order` (40 câu, dịch vụ giả trả nội dung khác nhau cho từng câu, hoàn thành lệch thứ tự) khóa lại. Đo thật: gọi lại 3 câu hai lần, mỗi lần mp3 khác nhau (md5 khác, URL khác) nhưng cùng một câu hay cho cùng kích thước (36407, 36407; 37661, 37661), nên kích thước do thời lượng giọng đọc quyết định và trùng nhau là chuyện thường; 35153 byte xuất hiện lại cho một câu thứ ba ("Tớ thấy đề rồi, câu a nhé."). Kiểm bằng nhận dạng giọng của chính GenVoice trên 3 mp3 của bài thử thật: mỗi file nói đúng câu của `seq` đó.

**Chưa chạy được / còn dở**
- TTS ElevenLabs thành công (mp3 qua frame `audio`) và STT ElevenLabs (`audio_start`..`audio_end`) CHƯA chạy với key đủ quyền: chỉ có đường lỗi 402 là đã thấy thật. Endpoint (`/v1/text-to-speech/{voice}?output_format=mp3_44100_64`, `/v1/speech-to-text` multipart, `language_code`) viết theo tài liệu từ trí nhớ, cần xác nhận khi có gói trả phí. Phần STT mặc định tắt (`ELEVENLABS_STT_MODEL` trống).
- Câu `say` đã gửi với `audio:true` mà tạo tiếng lỗi/quá hạn thì server gửi `audio_skip{seq}` ngay (máy đọc bằng giọng hệ thống), không để máy chờ hết `audioWaitMs`.
- Chưa thử với app iOS thật; chưa đo độ trễ qua Tailscale.
- Thời gian tới câu nói đầu tiên với sonnet medium là 8 đến 11 giây khi Claude gọi tool trước khi nói (nạp skill `toan` một vòng tool; chụp ảnh; `memory_note`), chỉ 2,6 giây khi không gọi tool nào. Mỗi vòng tool tốn 2 đến 7 giây. Chưa tối ưu: mô tả tool `memory_note` đã được siết ("gọi sau khi đã nói những câu đầu, `progress` chỉ khi sắp `@done`") nhưng chưa kiểm chứng lại với Claude thật. Việc ngoài thư mục của tôi: `tutor/CLAUDE.md` có thể nói rõ "nói trước, ghi sau".
- Chưa kiểm chứng: `Skill` của Claude Code vẫn liệt kê 17 skill dựng sẵn (design, loop...) trong danh sách skill dù chỉ `Skill(<môn>)` được cho phép; chưa thử xem chúng có bị từ chối thật không (chưa cố gọi). Hạn chế đã biết: đọc tiếng Anh/Đức bằng giọng cài `lang=vi` (xem cuối mục).

**Quyết định tự chọn**
- Viết bằng Rust theo yêu cầu mới của chủ nhà (một file exe, không cần Node). Bản Node/TS chưa từng được commit.
- MCP `capture_photo` là route HTTP ngay trong server (`POST /mcp/<sessionId>`, JSON-RPC tối thiểu: initialize, tools/list, tools/call, ping), chỉ nhận từ loopback, trỏ tới bằng `--mcp-config` (file `server/data/mcp/<sid>.json`). Chọn vì không cần tiến trình thứ hai và biết chắc phiên nào; đã xác nhận Claude Code 2.1.325 kết nối được và nhận ảnh qua `image` content. Đường dự phòng `mcp-stdio` không cần dùng nên không viết.
- Ngắt lời dùng `control_request{subtype:"interrupt"}` của stream-json (thử thật: tiến trình sống tiếp, `result` có `terminal_reason:"aborted_streaming"`, phần đã sinh vẫn nằm trong ngữ cảnh). `turn_end{interrupted:true}` gửi ngay, không chờ Claude; nếu sau 6 giây Claude chưa dừng thì kill tiến trình và lượt sau `--resume`. Lượt kế được kèm ghi chú hệ thống nói bạn ấy nghe tới câu nào (`played.seq`) và phần chưa nghe.
- Lượt người dùng đến khi lượt trước còn chạy thì xếp hàng, chạy sau khi Claude kết thúc lượt trước.
- `@title` được server thêm ` · dd/mm`; tên phiên mới là "Phiên mới · dd/mm" cho tới khi có `@title`. Phiên chỉ vào danh sách sau lượt đầu tiên.
- Parser sửa lỗi nhỏ: JSON có `\` đơn không hợp lệ (LaTeX như `\(`) được thử sửa trước khi bỏ; `@ask` có `kind` lạ thành `check`; dòng chỉ có ký hiệu (`---`) bị bỏ; `@show` đầu tiên không có `@step` tự mở step tên rỗng.
- Tiến trình `claude` sống suốt phiên, tự tắt sau 20 phút rảnh rồi `--resume` lại; chết giữa lượt trước khi có chữ nào thì khởi động lại và gửi lại một lần. Đổi `model` trong cài đặt thì khởi động lại tiến trình bằng `--resume`.
- Server xóa `ANTHROPIC_API_KEY`/`ANTHROPIC_AUTH_TOKEN` khỏi môi trường của `claude` để chắc chắn dùng đăng nhập gói Pro, không tính tiền API.
- Mode `--mock` không gọi nhà cung cấp giọng nói nào (GenVoice/ElevenLabs) trừ khi `BELUGA_VOICE_IN_MOCK=1`.
- `Read` được cho phép; `Skill` chỉ cho tám skill môn học qua `--allowedTools Skill(toan) Skill(ly) ...` (không còn `Skill` trần). Xác nhận với claude 2.1.325 thật: `--setting-sources project` nạp skill trong `tutor/.claude/skills/` (cạnh 17 skill dựng sẵn), và `Skill {"skill":"toan"}` chạy được dưới `--permission-mode dontAsk` (hai lần, cả hai bài thử).

**Giọng nói: GenVoice (số 1), ElevenLabs trực tiếp (số 2), giọng thiết bị (dự phòng cuối)**
- Chọn bằng `TTS_PROVIDER` / `STT_PROVIDER` = `auto|genvoice|elevenlabs|device` (mặc định `auto`: có `GENVOICE_API_KEY` thì GenVoice, rồi ElevenLabs, rồi thiết bị). `language_code` theo `settings.lang`. `server/.env` chỉ có `PORT` và `GENVOICE_API_KEY` lúc làm; `.env.example` đã cập nhật. Không in, không commit key.
- GenVoice TTS: `POST /v1/text-to-speech/{voice}` (202) rồi poll `GET /v1/history/{id}` mỗi 220 ms tới `completed`/`failed`, tải `result.audio_url` (gửi `xi-api-key` chỉ khi URL cùng host với API). STT: `POST /v1/speech-to-text` multipart (`language_code`, `timestamps_granularity=none`, `tag_audio_events=false`, `keyterms` lặp lại) rồi poll `GET /v1/speech-to-text/{task_id}`, chữ ở `result.text`. Một `reqwest::Client` dùng chung (keep-alive).
- Độ trễ: mỗi câu `say` được tạo tiếng ngay khi parser phát ra, song song tối đa 4 task (`Semaphore`), frame `audio` gửi ngay khi xong (điện thoại xếp theo `seq`). Ngắt lời hủy (abort) các task TTS đang chờ và bỏ các `audio` muộn của lượt đó.
- Hạn mỗi câu `8000 ms + 60 ms x ký tự` (`BELUGA_TTS_BASE_MS`, `BELUGA_TTS_PER_CHAR_MS`); quá hạn, `failed`, hoặc lỗi HTTP: `audio_skip{seq}` và hủy task. 401/402, hoặc 3 câu lỗi liên tiếp (429, mạng, quá hạn, `failed`; một câu thành công thì đếm lại): `notice{tts_fallback}` một lần, các câu sau `audio:false`. `ready.audioWaitMs`: 20000 với GenVoice, 8000 với ElevenLabs, bỏ khi thiết bị.
- Probe lúc khởi động của GenVoice là `GET /v1/auth/me` (không tốn credit): log `credit_balance`, cảnh báo khi dưới 2000; lỗi thì `ready.tts="device"` và một `notice{tts_fallback}` cho điện thoại đầu tiên.
- STT: ghép frame nhị phân thành WAV (bọc header PCM16 mono nếu chưa có `RIFF`; sampleRate lấy từ `audio_start`), hạn `8000 ms + 1500 ms x số giây âm thanh`; chữ rỗng thì `notice{stt_empty}`, lỗi/quá hạn thì `notice{stt_failed}`, không gọi Claude. Ngôn ngữ STT theo `settings.lang` mới nhất của kết nối. `keyterms`: vài thuật ngữ toán/tiếng Anh (`STT_KEYTERMS` trong `voice.rs`).
- Kiểm chứng: 12 test với dịch vụ GenVoice giả (axum cục bộ, luồng 202 -> poll -> tải): hình dạng request, song song và `audio` tới sai thứ tự, tối đa 4 cùng lúc, ngắt lời hủy task, 401, 3 lỗi liên tiếp, 1 lỗi không tắt TTS, quá hạn, probe lỗi, STT (bọc WAV, không bọc đôi, rỗng/lỗi/quá hạn).
- Chạy THẬT một lần (Claude giả, `BELUGA_VOICE_IN_MOCK=1`, 2 lượt, 4 câu, khoảng 95 credit): probe + `ready` sau 425 ms; từ lúc `say` tới lúc nhận `audio` mp3 (đã tạo + tải xong): 2259 ms (55 ký tự), 1517 ms (41), 2385 ms (27), 2312 ms (48); file 35 đến 53 KB, đúng định dạng mp3. Các câu cách nhau 250 ms vẫn xong gần như cùng lúc (song song). Lưu ý cũ: hai câu 41 và 27 ký tự cho file cùng 35153 byte; đã điều tra, không phải lỗi gắn nhầm (xem trên). Lần đo thứ hai (4 câu: 50618, 41422, 33899, 48110 byte, 128 kbps, 3,16 / 2,59 / 2,12 / 3,00 giây, hash khác nhau; thời lượng tăng theo độ dài câu).
- Chưa kiểm chứng: STT GenVoice thật (chỉ chủ nhà đã đo, tôi chưa gửi âm thanh thật qua server); 429 thật; nhánh ElevenLabs trực tiếp; tải tiếng thật qua Tailscale tới iPhone.

**MCP chung "beluga" (mọi phiên Claude Code trên PC nói chuyện được với iPhone)**
- `POST /mcp` (không sessionId), chỉ nhận từ loopback (hàm `allowed_peer`, có test; không thử được từ IP ngoài trong test tích hợp). Nhắm vào điện thoại kết nối mới nhất còn sống (đóng kết nối thì lùi về kết nối cũ hơn); không có máy nào thì tool trả lỗi chữ tiếng Việt, `phone_status` trả `connected:false`.
- Tools: `phone_status`, `capture_photo`, `speak {text}`, `present {lines}`, `listen {timeout_s?}` (mặc định 30, tối đa 120; câu nói không đến tay gia sư; `listen` thứ hai thay thế `listen` cũ; hết giờ thì trả `heard:null` và câu nói sau đó đi vào gia sư bình thường), `interrupt`.
- `speak`/`present` chạy như một "lượt" riêng (turn mới, `seq` hợp lệ, qua đúng parser, ghi nhật ký, có `turn_end`, có tiếng theo provider hiện tại). `present` trả `{turn, events, dropped}` (dropped là các dòng `@` bị bỏ kèm lý do). Gia sư đang chạy hoặc có lời học sinh chờ xử lý thì trả lỗi "đang bận"; `interrupt` dừng lượt gia sư, hoặc (khi rảnh) phát `turn_end{interrupted:true}` và hủy tiếng đang tạo cho phần `speak`/`present` đã xếp hàng. Điện thoại có dừng phát hay không khi nhận `turn_end` ngắt ở lượt đã kết thúc là chưa kiểm chứng trên app.
- Phiên gia sư giữ nguyên: `--strict-mcp-config` với route theo phiên, chỉ thấy `capture_photo` (có test: gọi tool khác qua route đó bị từ chối).
- Đã xác nhận bằng Claude Code thật không tốn lượt model: `claude -p --strict-mcp-config --mcp-config` trỏ `/mcp`, thông điệp `init` báo `beluga` `connected` và 6 tool `mcp__beluga__*`. `claude mcp list` không kiểm tra được vì server phạm vi project cần duyệt tay, và không tự đăng ký vào cấu hình user. `scripts/register-mcp.ps1` chỉ được tạo, chưa chạy (đã thử cú pháp `claude mcp add --transport http --scope user beluga http://127.0.0.1:8787/mcp` qua `--help`).

**Cờ `claude` đang dùng** (xem `build_args` trong `src/brain/claude.rs`, có test khóa lại):
(v2: thêm `--settings <tutor-settings.json>`, env `CLAUDE_CODE_DISABLE_BUNDLED_SKILLS=1`; model/effort theo danh mục; nhà cung cấp
ngoài gói nhận `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_DEFAULT_{HAIKU,SONNET,OPUS}_MODEL`,
`CLAUDE_CODE_SUBAGENT_MODEL`, `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`)
`-p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --model <sonnet|opus|haiku> (--session-id <uuid> | --resume <uuid>) --setting-sources project --strict-mcp-config --mcp-config <file> --tools Read,Skill --allowedTools Read Skill(toan) Skill(ly) Skill(hoa) Skill(van) Skill(anh-ssat) Skill(duc) Skill(tin-cpp) Skill(chung) mcp__beluga__capture_photo mcp__beluga__memory_note --permission-mode dontAsk --permission-prompts none [--effort <mức>]` (mức: sonnet `medium`, opus `low`, haiku không truyền; `BELUGA_EFFORT` ghi đè mọi model; `claude --help` xác nhận `--effort` nhận low, medium, high, xhigh, max; có test khóa), cwd = `tutor/`. `--setting-sources project` vẫn nạp `tutor/CLAUDE.md` nhưng không nạp plugin/MCP/skill cá nhân của người dùng (init báo plugin chỉ có loại builtin, `mcp_servers` rỗng khi không truyền MCP); đăng nhập sẵn có của CLI vẫn dùng được. Không dùng `--bare` vì nó bỏ OAuth.

**Bài thử thật đầu-cuối (14/11/2026, không cần iPhone)**
`examples/fake_phone.rs` (WebSocket thật, "điện thoại giả") nối vào `beluga-server.exe` bản release chạy Claude Code thật (`sonnet`, effort `medium` mặc định) và GenVoice thật; server chạy với `BELUGA_ROOT` trỏ tới một bản sao tạm của `tutor/` nên không đụng memory thật. Hai lần chạy, mỗi lần hai lượt học sinh, không gặp lỗi hạn mức. Ảnh đề là JPEG 1200x800 dựng bằng PIL (bài 2a: `x² - 5x + 6 > 0`, 2b: `2x² + x - 3 <= 0`).
- *Lần 1 (bài giảng):* "Giảng tớ câu a" -> `capture_request` sau 2,65 s (điện thoại giả trả ảnh sau 700 ms) -> Claude đọc đúng đề, nạp skill `toan`, nói 3 câu, `@step`, `@show math`, `@ask next`. Tới `say` đầu 7,9 s, tới `audio` đầu 9,9 s (hơn `say` đầu 2,0 s), `turn_end` 7,9 s; 17 khung. Rồi trả lời SAI ("chia hai vế cho x ra x lớn hơn năm trừ sáu"): Claude nói sai ở hai chỗ, đưa bảng thử số cụ thể (`table`), chuyển sang cách khác (tìm nghiệm trước), `@ask next`; tới `say` đầu 11,1 s (Claude gọi `memory_note` mistake trước khi nói, mất khoảng 8,6 s), 13 khung. `audio` của lượt 2 không ghi được do một lỗi của chính ví dụ (ping WebSocket làm vòng chờ dừng sớm), đã sửa.
- *Lần 2 (mời ôn):* sửa tay ngày ôn của mục yếu thành đã quá hạn, phiên mới. Server tự phát lời mời 5 ms sau `ready` ("Lần trước cậu hay nhầm chia hai vế cho x thay vì tìm nghiệm tam thức, ôn một câu không?", `step` "Ôn lại", `show review_offer`, `turn_end`), `audio` của lời mời tới sau 4,1 s (câu 87 ký tự). "Ừ, ôn đi" -> Claude nạp skill, ra bài ôn `x^2-7x+10>0` bằng `@show math` + `@ask next` (`say` đầu 10,8 s, `audio` đầu 12,8 s); trả lời đúng hướng nhưng thiếu tập nghiệm -> Claude chấm "đúng hướng, chưa nói tập nghiệm", `@ask check` (`say` đầu 2,6 s, `audio` đầu 4,8 s, không gọi tool); không gọi `memory_note` ở lần này (chưa trả lời đủ).
- Parser bỏ 0 dòng trong cả hai lần (không có cảnh báo "dropped line"). Định dạng của Claude đúng: lời nói một câu mỗi dòng, `@title` tự đặt ("Toán · Bất phương trình bậc hai · 14/11"), không markdown, không `@done` (chưa xong bài).
- Skill nạp: `init` báo 25 skill (8 môn học + 17 dựng sẵn); Claude gọi `Skill {"skill":"toan"}` ở cả hai lần. Tool: `Read, Skill, mcp__beluga__capture_photo, mcp__beluga__memory_note`.
- Lỗi cách dùng `memory_note` thấy ở lần 1: Claude gọi `progress` ở đầu bài ("Bắt đầu bất phương trình bậc hai...") thay vì cuối bài, và gọi tool trước khi nói. Đã siết mô tả tool; chưa kiểm chứng lại.
- File memory sinh ra (`toan.md`): khối chú thích khuôn ở đầu, `## Đã học` chứa `- [học] Bắt đầu bất phương trình bậc hai: x^2-5x+6>0 (Bài 2a) | ngày 2026-11-14` và `## Đang yếu` chứa `- [yếu] Chia hai vế cho x thay vì tìm nghiệm tam thức | sai 1 | đúng 0 | bậc 0 | lần cuối 2026-11-14 | ôn 2026-11-15 | Bài x^2-5x+6>0: chia hai vế cho x, bỏ x ở số hạng 6 ...`.
- mp3: 9 file lưu lại, đều có header mp3 hợp lệ (`ID3` hoặc khung đồng bộ) và khung MPEG-1 layer III 128 kbps, thời lượng 1,2 đến 5,4 giây; 3 file của lần 1 đã đưa qua nhận dạng của GenVoice, mỗi file nói đúng câu của `seq` đó ("Từ thấy đẻ rồi, cầu à nhé" cho "Tớ thấy đề rồi, câu a nhé", ...). Vẫn chưa nghe bằng tai.
- Văn bản các lượt được Claude trả ra theo mảnh nhỏ (token) khi đang nói tiếp, nhưng sau một vòng tool thì nhiều lần cả khối chữ tới một lúc (dưới 10 ms), nên câu đầu tới ngay sau vòng tool chứ không dần dần.
- Chưa kiểm chứng: mọi thứ cần iPhone thật; môn khác ngoài Toán (skill `ly`, `hoa`, `van`, `anh-ssat`, `duc`, `tin-cpp`, `chung` mới chỉ được kiểm tra khuôn và cú pháp ví dụ, chưa chạy với Claude thật); `memory_note` `mastered` và việc hai lần ôn đúng chuyển "Đã vững" mới chỉ có test, chưa thấy Claude thật làm; đọc tiếng Anh/Đức: giọng TTS và nhận dạng giọng nói đều theo `settings.lang` (vi hoặc en), nên giọng Việt đọc câu tiếng Đức và nhận dạng tiếng Việt cho lời nói tiếng Đức sẽ cho chữ lệch (skill `duc` đã dặn Claude nói thật giới hạn này, nhưng cần cân nhắc cho phép `lang` theo từng câu).

## Server v3: đồng bộ bản sao ở máy và sao lưu R2 (15/11/2026, nhánh `v3-server-sync`)

**Đồng bộ (PROTOCOL mục 19), `server/src/sync.rs`**
- `GET /sync/manifest|folder/<id>|session/<id>|profile`, token như `/file` (Bearer hoặc `?token=`), `ETag` + `If-None-Match` → 304, 404 khi folder/phiên không còn (app hiểu là đã xóa).
- Etag rẻ: SHA-256 (16 hex đầu) của một chuỗi mô tả gồm kích thước + mtime của tệp và vài trường chỉ mục; không đọc nhật ký hay knowledge. Folder: mục `folders` (bỏ tiến độ `ingest` đang chạy), mọi tệp trong `data/folders/<id>/`, `memory/folders/<id>.md`, các phiên trong folder (tên, mốc, kích thước nhật ký) và ngày hôm nay (lịch ôn đổi theo ngày). Phiên: tên, mode, folder, `updatedAt`, kích thước + mtime nhật ký (không đếm số sự kiện). Profile: các tệp `.md` ở `memory/` + ngày. JSON chứa etag trần, header `ETag` có ngoặc kép.
- Khung `sync`: mọi chỗ có thể đổi dữ liệu chỉ gọi `store.changed()` (store tự gọi khi ghi `sessions.json` và ở `turn_end`; `http.rs` gọi trong `broadcast`, sau các yêu cầu WS sửa dữ liệu, sau mỗi lời gọi MCP của gia sư). Một task đợi 200 ms, tính lại toàn bộ etag, so với lần trước và phát `sync` đúng những id đổi/thêm/mất; quét lại mỗi phút (bắt sửa tay và sang ngày mới). Yêu cầu không đổi gì thì không có `sync`.
- Đề trong gói folder: đúng trang `/exam/<id>`, thay `"/board/` bằng `"{{BOARD}}/`.

**Sao lưu (mục 20), `server/src/backup.rs`**
- Không SDK: SigV4 tự viết trên `reqwest`, crypto dùng `ring` (đã có sẵn qua rustls). Thêm crate `tar`, `zstd` (zstd-sys biên dịch C, như ring).
- tar → zstd mức 3 → (mã hóa) → tệp tạm `data/.backup-tmp/`, trong task blocking; băm SHA-256 phần tar chưa nén để so "không đổi" (nên bản mã hóa cũng bỏ qua được). Tải: ≤ 16 MiB một PUT, lớn hơn thì multipart phần 8 MiB đều nhau; `daily/<ngày>` là bản copy phía server của `latest`; rồi `manifest.json` (`{v,at,bytes,sha256,files,encrypted,key,daily}`), xóa `latest` kiểu kia nếu bật/tắt mã hóa, giữ `BACKUP_KEEP_DAYS` bản daily mới nhất.
- Mã hóa: PBKDF2-HMAC-SHA256 600000 vòng, AES-256-GCM theo khối 1 MiB kiểu STREAM (định dạng ghi ở đầu `backup.rs`). Sai passphrase báo lỗi ngay khối đầu.
- Lịch: 03:00 giờ máy; 2 phút sau lần đổi cuối (mọi `sync`, kể cả hết lượt), tối đa 10 phút một lần; lỗi thì lùi dần (tối đa 6 giờ). `backup_now` chạy ngay. Trạng thái ở `data/backup.json` (không nằm trong bản sao lưu).
- Khôi phục: tải về và giải nén vào thư mục anh em `.beluga-restore-*`, xong mới đổi chỗ; dữ liệu cũ giữ lại thành `<tên>.before-restore-<giờ>`. Server đang chạy (thử `/health`) và `data/` không rỗng thì từ chối trừ khi `--force`.

**Đã chạy thật / chỉ với đồ giả**
- `cargo test`: 104 unit + 4 test `v3_sync` + 9 test `v3_backup`, cùng mọi test cũ, đều xanh. S3 giả (axum cục bộ) tự kiểm lại chữ ký SigV4 bằng code riêng, giữ object trong RAM: khứ hồi giống từng byte, mã hóa, sai passphrase không đụng dữ liệu, multipart, bỏ qua khi không đổi, xóa daily cũ, sai secret bị 403, thiếu env thì tắt.
- CLI chỉ thử nhánh tắt và nhánh endpoint không tới được (báo lỗi, dữ liệu giữ nguyên).
- Chưa kiểm chứng: R2 thật (chưa có key; chưa chắc R2 chấp nhận đúng từng header, nhất là copy `x-amz-copy-source` và multipart); thời gian/RAM khi dữ liệu lớn trên VPS 1 CPU; app iOS chưa dùng các endpoint này.

## Server v3: đối chiếu với app iOS v3, `photo{error}` (nhánh `v3-server`)

Đối chiếu từng khung và từng route HTTP giữa `BelugaCore` (nhánh `v3-ios`, `3c7f0a2`) và server: bảng ở `docs/CONFORMANCE-v3.md` (74 dòng: 64 khớp, 8 đã sửa ở server, 3 app phải đổi).
Test `server/tests/v3_app_session.rs` (13 test, giả: Claude giả, TTS giả, model tiện ích giả; không có app thật) phát lại một phiên như app thật: payload sao từ `ClientMessage.json`
(hello v3 + ghép đôi, `get_home` ở gốc và trong folder, `create_folder` hai lần cùng `clientId`, `update_folder`, `kind` được phát lại sau khi model trả lời, `move_session`, `get_greeting{folderId}`,
`voices` kèm `fillers` và tải từng clip, manifest → folder → session → profile → 304 → `sync` đúng id đổi, `get_backup`/`backup_now` khi chưa có khóa, phát lại hàng đợi offline theo thứ tự). Mọi khung server gửi
đi qua `app_decode`, tái hiện điều kiện làm app bỏ khung/phần tử. Chưa chạy với app thật trên máy.

**Lệch phía server đã sửa**: `user_text` chỉ có tệp bị bỏ im lặng (nút Gửi của app bật khi chỉ có ảnh); sau `move_session`/`delete_session` không có `folders` nên `sessionCount` ở ngăn kéo sai,
sau `delete_folder` không có `sessions` nên danh sách phiên của app còn `folderId` cũ; `/upload` chỉ nhận Bearer; folder tạo offline gọi bằng `clientId` (`hello.folderId`, `new_session`, `move_session`,
`update_folder`...) bị coi là lạ, nay server đổi sang id thật.

**`photo{requestId, error}`** (đề xuất ở mục iOS "đợt thiết kế và chế độ gọi", nay server đã nhận): máy không chụp được (camera ở nền/PiP, thiếu quyền, session bị gián đoạn) gửi `error` thay cho ảnh chữ; tool
`capture_photo` (route theo phiên và route MCP chung) trả ngay `isError` một khối chữ ("Điện thoại không chụp được ảnh (lý do: …) … chưa nhìn thấy gì … đính kèm ảnh"), `state{thinking}` như khi có ảnh,
lý do bị cắt 120 ký tự một dòng; `requestId` không khớp lượt đang chờ thì bỏ qua; có cả `jpeg` và `error` thì lấy ảnh; đường cũ (ảnh chữ) vẫn chạy. Chỉ kiểm bằng test giả: app iOS chưa gửi khung này
(việc app phải làm ở `docs/CONFORMANCE-v3.md` mục 5.2), và chưa thử với Claude thật xem lời nhắn trong kết quả tool có đủ để gia sư nói "tớ chưa nhìn được".

**Việc app iOS còn nợ** (không sửa ở nhánh này): 404 ở `/sync/*` phải được hiểu là đã xóa (hiện xóa folder/phiên làm vòng đồng bộ báo lỗi sau 3 lần thử), gửi `photo{error}`, gán `folderId` cho `ingest` trong `folders.items[]`.
