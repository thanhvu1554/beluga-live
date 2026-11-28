//! The v3 iPhone app's session, played against the real server (mock Claude, fake TTS and utility
//! model). Every payload below is what `ios/BelugaCore` really puts on the wire (branch `v3-ios`,
//! `Messages.swift` `ClientMessage.json`, `Replica.swift` `PendingOp.message`, `ReplicaStore.swift`
//! `HTTPSyncSource`, `Voices.swift`/`LiveController+WaitClips.swift` for the clips): optional
//! fields are left out when the app leaves them out (`str()` drops empty strings, `nil` is not
//! sent), `about` is sent even when empty, `folderId: nil` of `move_session` is a JSON `null`, a
//! `hello` without a session carries `sessionId: ""`. Every frame the phone receives is also
//! checked against what the app's decoder needs (`app_decode`): a frame it would drop fails the test.
//!
//! Covers PROTOCOL sections 4, 17-21 and docs/CONFORMANCE-v3.md.

mod common;

use base64::Engine;
use beluga_server::config::Config;
use beluga_server::http::start_full;
use beluga_server::util_llm::{FakeUtil, UtilLlm};
use beluga_server::voice::{FakeVoice, Voice};
use common::*;
use serde_json::{json, Value};
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::net::TcpListener;

const VOICE: &str = "5yEPTrA0uAhZsBEhHjfi";

// ------------------------------------------------------------------------- what the app encodes

/// `TutorSettings.json` (Messages.swift): effort is an explicit null, `voice` only when chosen.
fn app_settings(mode: &str) -> Value {
    json!({"lang": "vi", "model": "sonnet", "effort": null, "rigor": "medium", "mode": mode, "sttFix": true})
}

/// `ClientMessage.hello`: `v` is `BelugaCore.protocolVersion` (3), `sessionId` is `""` when there is none,
/// `lastSeq` / `pairCode` / `pairToken` / `folderId` are left out when nil or empty.
fn app_hello(pair_code: Option<&str>, pair_token: Option<&str>, session_id: Option<&str>, last_seq: Option<u64>, folder_id: Option<&str>) -> Value {
    let mut h = json!({"t": "hello", "v": 3, "device": "iPhone", "settings": app_settings("chat"), "sessionId": session_id.unwrap_or("")});
    for (k, v) in [("pairCode", pair_code), ("pairToken", pair_token), ("folderId", folder_id)] {
        if let Some(v) = v.filter(|v| !v.is_empty()) {
            h[k] = json!(v);
        }
    }
    if let Some(s) = last_seq {
        h["lastSeq"] = json!(s);
    }
    h
}

/// `ClientMessage.createFolder` as `LiveController.createFolder` sends it on a v3 server:
/// no `subject`; `about` only when not empty (`a.isEmpty ? nil : a`); the replay of an offline create
/// (`PendingOp.message`) is the same.
fn app_create_folder(name: &str, about: &str, client_id: &str) -> Value {
    let mut m = json!({"t": "create_folder", "name": name, "clientId": client_id});
    if !about.is_empty() {
        m["about"] = json!(about);
    }
    m
}

/// `ClientMessage.updateFolder`: `name` / `about` only when changed; an empty `about` is sent (it clears).
fn app_update_folder(id: &str, name: Option<&str>, about: Option<&str>) -> Value {
    let mut m = json!({"t": "update_folder", "id": id});
    if let Some(n) = name {
        m["name"] = json!(n);
    }
    if let Some(a) = about {
        m["about"] = json!(a);
    }
    m
}

/// `ClientMessage.moveSession`: `folderId` is a JSON null for "no folder".
fn app_move_session(sid: &str, folder: Option<&str>) -> Value {
    json!({"t": "move_session", "sessionId": sid, "folderId": folder})
}

/// `ClientMessage.newSession(folderId:, mode: .chat)`.
fn app_new_chat(folder: Option<&str>) -> Value {
    let mut m = json!({"t": "new_session", "mode": "chat"});
    if let Some(f) = folder {
        m["folderId"] = json!(f);
    }
    m
}

/// A folder id the phone made up while offline (`OpQueue.newClientId`).
fn local_id() -> String {
    format!("local-{}", uuid::Uuid::new_v4().to_string().to_lowercase())
}

// ------------------------------------------------------------------------- what the app can decode

/// The conditions under which `ServerMessage.decode` (Messages.swift, V2Models.swift, V3Models.swift)
/// loses a frame or an item of it. Panics when the server sends something the app would drop.
fn app_decode(f: &Value) {
    let t = f["t"].as_str().unwrap_or_else(|| panic!("frame without `t`: {f}"));
    let nonempty = |v: &Value| v.as_str().map(|s| !s.is_empty()).unwrap_or(false);
    match t {
        "ready" => assert!(f["v"].is_number() && f["sessionId"].is_string() && f["models"].as_array().is_some_and(|m| m.iter().all(|x| nonempty(&x["id"]))), "{f}"),
        "say" | "step" | "show" | "ask" | "done" | "turn_end" | "user" | "chat" => {
            assert!(f["seq"].is_number(), "LessonEvent.from needs seq: {f}");
            assert!(t != "show" || !f["block"].is_null(), "show needs block: {f}");
        }
        "audio" => assert!(f["seq"].is_number() && base64::engine::general_purpose::STANDARD.decode(f["data"].as_str().unwrap_or("!")).is_ok(), "{f}"),
        "audio_skip" => assert!(f["seq"].is_number(), "{f}"),
        "snapshot" => assert!(f["events"].as_array().unwrap().iter().all(|e| e["seq"].is_number()), "{f}"),
        "sessions" => assert!(f["items"].as_array().unwrap().iter().all(|i| nonempty(&i["sessionId"])), "{f}"),
        "folders" => assert!(f["items"].as_array().unwrap().iter().all(|i| nonempty(&i["id"]) && i["name"].is_string()), "{f}"),
        "folder_created" => assert!(nonempty(&f["id"]), "{f}"),
        "exams" => assert!(f["items"].as_array().unwrap().iter().all(|i| nonempty(&i["examId"])), "{f}"),
        "home" => {
            assert!(f["continue"].is_null() || nonempty(&f["continue"]["sessionId"]), "{f}");
            assert!(f["due"].as_array().unwrap().iter().all(|d| nonempty(&d["folderId"])), "{f}");
            assert!(f["quick"].as_array().unwrap().iter().all(|d| nonempty(&d["folderId"])), "{f}");
        }
        "sync" => assert!(["folders", "sessions"].iter().all(|k| f[k].is_null() || f[k].as_array().unwrap().iter().all(|x| x.is_string())), "{f}"),
        "voices" => assert!(f["items"].as_array().unwrap().iter().all(|i| nonempty(&i["id"])) && f["fillers"].is_array(), "{f}"),
        "backup" => assert!(f["enabled"].is_boolean(), "BackupStatus needs enabled: {f}"),
        "error" => assert!(f["code"].is_string() && f["text"].is_string() && f["fatal"].is_boolean(), "{f}"),
        "capture_request" => assert!(nonempty(&f["requestId"]), "{f}"),
        _ => {}
    }
}

/// `Phone::until`, with every received frame run through `app_decode`.
async fn until(p: &mut Phone, pred: impl Fn(&Value) -> bool) -> Vec<Value> {
    let frames = p.until(pred).await;
    frames.iter().for_each(app_decode);
    frames
}

/// Everything that arrives until the line goes quiet (the kind answer of a new folder, `home` pushes ...).
async fn settle(p: &mut Phone) -> Vec<Value> {
    let frames = p.drain_quiet(250).await;
    frames.iter().for_each(app_decode);
    frames
}

fn last_frame<'a>(frames: &'a [Value], t: &str) -> &'a Value {
    frames.iter().rev().find(|x| x["t"] == t).unwrap_or_else(|| panic!("no {t} in {frames:#?}"))
}

async fn last_of(p: &mut Phone, t: &'static str) -> Value {
    until(p, move |x| x["t"] == t).await.pop().unwrap()
}

// ------------------------------------------------------------------------- harness

struct Env {
    dir: PathBuf,
    addr: SocketAddr,
}

impl Env {
    fn memory(&self) -> PathBuf {
        self.dir.join("tutor").join("memory")
    }
}

/// Server with a fake TTS (so the voice catalogue is not "device"), a voice catalogue with wait clips,
/// and a utility model that names folder kinds (`Anh` -> ngoai-ngu, `Thí nghiệm` -> hoa, the rest -> toan).
async fn serve_with(delay_ms: u64) -> Env {
    let dir = temp_dir();
    std::fs::create_dir_all(dir.join("board")).unwrap();
    std::fs::write(
        dir.join("voices.json"),
        json!({"sample": "Chào cậu.", "voices": [
            {"id": VOICE, "name": "Chi", "gender": "female", "accent": "north", "desc": "Nữ miền Bắc."},
            {"id": "bbb", "name": "Bình", "gender": "male", "accent": "south", "desc": "Nam miền Nam."}
        ], "fillers": [
            {"id": "short-1", "when": "short", "text": "Đợi tớ một chút nha."},
            {"id": "hello-1", "when": "hello", "text": "A lô, tớ nghe nè."}
        ]})
        .to_string(),
    )
    .unwrap();
    std::fs::create_dir_all(dir.join("voices").join(VOICE)).unwrap();
    std::fs::write(dir.join("voices").join(format!("{VOICE}.mp3")), b"ID3-chi-preview").unwrap();
    std::fs::write(dir.join("voices").join(VOICE).join("short-1.mp3"), b"ID3-chi-short").unwrap();
    std::fs::write(dir.join("voices").join(VOICE).join("hello-1.mp3"), b"ID3-chi-hello").unwrap();
    let util: Arc<dyn UtilLlm> = FakeUtil::new(|r| {
        Ok(match r.purpose {
            "folder_kind" => if r.user.contains("Anh") { "ngoai-ngu" } else if r.user.contains("Thí nghiệm") { "hoa" } else { "toan" }.to_string(),
            "greeting" => r#"{"text":"Chào cậu nè","doodle":"whale_swim"}"#.to_string(),
            "title" => "Toán · Thử".to_string(),
            _ => "ok".to_string(),
        })
    });
    let mut cfg = Config::for_test(&dir);
    cfg.mock_delay_ms = delay_ms;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let voice = Arc::new(Voice::build(Some(Arc::new(FakeVoice { fail_status: None, transcript: String::new() })), None, 3000));
    tokio::spawn(async move {
        let _ = start_full(cfg, listener, voice, util, None).await;
    });
    Env { dir, addr }
}

async fn serve() -> Env {
    serve_with(1).await
}

/// The app opening the app for the first time: pair code, no session.
async fn pair(e: &Env) -> (Phone, Value) {
    let mut p = Phone::connect(e.addr).await;
    p.send(app_hello(Some("424242"), None, None, None, None)).await;
    let ready = until(&mut p, |x| x["t"] == "ready").await.pop().unwrap();
    (p, ready)
}

fn token_of(ready: &Value) -> String {
    ready["pairToken"].as_str().expect("pairToken on first pairing").to_string()
}

/// One chat turn in the phone's current session.
async fn turn(p: &mut Phone, text: &str) {
    p.send(json!({"t": "user_text", "text": text})).await;
    until(p, is_turn_end).await;
}

/// `new_session` (chat) in a folder and one turn in it; returns the session id.
async fn lesson_in(p: &mut Phone, folder: Option<&str>, text: &str) -> String {
    p.send(app_new_chat(folder)).await;
    let ready = last_of(p, "ready").await;
    let sid = ready["sessionId"].as_str().unwrap().to_string();
    assert_eq!(ready["folderId"].as_str(), folder, "{ready}");
    turn(p, text).await;
    sid
}

/// `create_folder` as the app sends it, answered by `folder_created` then `folders`.
async fn make_folder(p: &mut Phone, name: &str, about: &str) -> String {
    let cid = local_id();
    p.send(app_create_folder(name, about, &cid)).await;
    let created = last_of(p, "folder_created").await;
    assert_eq!(created["clientId"], cid.as_str());
    last_of(p, "folders").await;
    settle(p).await; // the utility model's answer comes as a second `folders`
    created["id"].as_str().unwrap().to_string()
}

fn folder_item<'a>(folders: &'a Value, id: &str) -> &'a Value {
    folders["items"].as_array().unwrap().iter().find(|x| x["id"] == id).unwrap_or_else(|| panic!("no folder {id} in {folders}"))
}

fn weak(topic: &str, due: &str) -> String {
    format!("- [yếu] {topic} | sai 2 | đúng 0 | bậc 0 | lần cuối 2026-01-01 | ôn {due} | ghi chú {topic}\n")
}

/// Folder memory with items due long ago (so `home.due` and the greeting `sub` have something to say).
fn seed_due(e: &Env, folder: &str, marker: &str) {
    std::fs::create_dir_all(e.memory().join("folders")).unwrap();
    let mem = format!("# Trí nhớ\n\n## Đang yếu\n{}{}", weak(&format!("Yếu {marker} một"), "2026-01-02"), weak(&format!("Yếu {marker} hai"), "2026-01-03"));
    std::fs::write(e.memory().join("folders").join(format!("{folder}.md")), mem).unwrap();
}

/// `HTTPSyncSource.fetch`: `?token=` in the query, `If-None-Match: "<etag>"` quoted, no Authorization header.
struct Sync {
    c: reqwest::Client,
    addr: SocketAddr,
    token: String,
}

impl Sync {
    fn new(e: &Env, token: &str) -> Sync {
        Sync { c: reqwest::Client::new(), addr: e.addr, token: token.to_string() }
    }

    async fn fetch(&self, path: &str, etag: Option<&str>) -> (u16, Option<String>, Value) {
        let mut rb = self.c.get(format!("http://{}/sync/{path}?token={}", self.addr, self.token));
        if let Some(t) = etag {
            rb = rb.header("If-None-Match", format!("\"{t}\""));
        }
        let r = rb.send().await.unwrap();
        let status = r.status().as_u16();
        let tag = r.headers().get("etag").map(|v| v.to_str().unwrap().to_string());
        let body = r.text().await.unwrap();
        // `HTTPSyncSource` strips `W/` and the quotes
        let tag = tag.map(|t| {
            assert!(t.starts_with('"') && t.ends_with('"') && !t.starts_with("W/"), "ETag header is a quoted strong tag: {t}");
            t.trim_matches('"').to_string()
        });
        (status, tag, serde_json::from_str(&body).unwrap_or(Value::Null))
    }

    async fn manifest(&self) -> Value {
        let (s, tag, m) = self.fetch("manifest", None).await;
        assert_eq!(s, 200);
        assert!(tag.is_some());
        m
    }
}

/// `SyncManifest.from`: etag of an entry (`id`, or `sessionId` for sessions).
fn etag_in(m: &Value, list: &str, key: &str, id: &str) -> Option<String> {
    m[list].as_array().unwrap().iter().find(|x| x[key] == id).map(|x| x["etag"].as_str().unwrap().to_string())
}

fn names(h: &Value, key: &str) -> Vec<String> {
    h[key].as_array().map(|a| a.iter().map(|x| x.as_str().unwrap().to_string()).collect()).unwrap_or_default()
}

// ------------------------------------------------------------------------- tests

#[tokio::test]
async fn hello_v3_pairing_and_reconnect_with_the_token() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    assert_eq!(ready["v"], 3, "ready.v follows hello.v");
    let token = token_of(&ready);
    assert!(ready["sessionId"].as_str().is_some_and(|s| !s.is_empty()), "an empty hello.sessionId opens a new session");
    assert_eq!((ready["mode"].as_str(), ready["tts"].as_str(), ready["stt"].as_str()), (Some("chat"), Some("server"), Some("device")));
    assert!(ready["folderId"].is_null() && ready["models"].as_array().unwrap().len() >= 3);
    assert!(ready["boardVersion"].is_number() && ready["title"].is_string());
    let sid = ready["sessionId"].as_str().unwrap().to_string();
    turn(&mut p, "chào").await;

    // later launches: the token, the session it had, lastSeq 0 (nothing on screen) -> ready, snapshot, notice
    let mut q = Phone::connect(e.addr).await;
    q.send(app_hello(None, Some(&token), Some(&sid), Some(0), None)).await;
    let f = until(&mut q, |x| x["t"] == "notice" && x["code"] == "reconnected").await;
    assert_eq!(f[0]["t"], "ready");
    assert_eq!(f[0]["v"], 3);
    assert_eq!(f[0]["sessionId"], sid.as_str());
    assert!(f[0].get("pairToken").is_none(), "the token is only handed out when pairing");
    assert!(!f[1]["events"].as_array().unwrap().is_empty(), "{f:?}");

    // a stale token with no code: fatal bad_pair, as the app expects (it drops the token and asks for the code)
    let mut r = Phone::connect(e.addr).await;
    r.send(app_hello(None, Some("stale"), None, None, None)).await;
    let err = until(&mut r, |x| x["t"] == "error").await.pop().unwrap();
    assert_eq!((err["code"].as_str(), err["fatal"].as_bool()), (Some("bad_pair"), Some(true)));
    let mut r = Phone::connect(e.addr).await;
    r.send(app_hello(Some("000000"), None, None, None, None)).await;
    assert_eq!(until(&mut r, |x| x["t"] == "error").await.pop().unwrap()["code"], "bad_pair");
}

#[tokio::test]
async fn get_home_at_the_root_and_inside_a_folder_never_mixes_folders() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    let _ = token_of(&ready);
    let a = make_folder(&mut p, "Tiếng Anh trên lớp", "Anh 9 Global Success").await;
    let b = make_folder(&mut p, "Toán 9", "").await;
    seed_due(&e, &a, "ALPHA");
    let sa = lesson_in(&mut p, Some(&a), "bài của folder A").await;
    tokio::time::sleep(Duration::from_millis(1100)).await; // `updatedAt` has a resolution of one second
    let sb = lesson_in(&mut p, Some(&b), "bài của folder B").await;

    // `LiveController.requestHome`: get_home with the folder (nil at the root)
    p.send(json!({"t": "get_home"})).await;
    let root = last_of(&mut p, "home").await;
    assert!(root["folderId"].is_null());
    assert_eq!((root["continue"]["sessionId"].as_str(), root["continue"]["folderName"].as_str()), (Some(sb.as_str()), Some("Toán 9")), "the latest session of any folder");
    assert_eq!(root["due"][0]["folderId"], a.as_str());
    assert_eq!(root["due"][0]["folderName"], "Tiếng Anh trên lớp");
    assert_eq!(root["due"][0]["count"], 2);

    p.send(json!({"t": "get_home", "folderId": a})).await;
    let ha = last_of(&mut p, "home").await;
    assert_eq!((ha["folderId"].as_str(), ha["continue"]["sessionId"].as_str()), (Some(a.as_str()), Some(sa.as_str())));
    assert_eq!(ha["due"].as_array().unwrap().len(), 1);
    let text = ha.to_string();
    assert!(!text.contains(&b) && !text.contains("Toán 9") && !text.contains(&sb), "folder B leaked into A's home: {text}");

    p.send(json!({"t": "get_home", "folderId": b})).await;
    let hb = last_of(&mut p, "home").await;
    assert_eq!(hb["continue"]["sessionId"], sb.as_str());
    assert_eq!(hb["due"], json!([]), "B has nothing due; A's due items do not show");
    let text = hb.to_string();
    assert!(!text.contains(&a) && !text.contains("Tiếng Anh") && !text.contains("ALPHA") && !text.contains(&sa), "folder A leaked into B's home: {text}");

    // the greeting inside a folder only talks about that folder
    p.send(json!({"t": "get_greeting", "localTime": "2026-11-15T20:00", "folderId": a})).await;
    let g = last_of(&mut p, "greeting").await;
    assert!(g["text"].as_str().is_some_and(|t| !t.is_empty()) && g["doodle"].is_string(), "{g}");
    assert_eq!(g["sub"], "Có 2 mục tới hạn ôn trong Tiếng Anh trên lớp");
    p.send(json!({"t": "get_greeting", "localTime": "2026-11-15T20:00", "folderId": b})).await;
    let g = last_of(&mut p, "greeting").await;
    assert!(g.get("sub").is_none(), "B has nothing due: {g}");
    p.send(json!({"t": "get_greeting", "localTime": "2026-11-15T20:00"})).await;
    let g = last_of(&mut p, "greeting").await;
    assert_eq!(g["sub"], "Có 2 mục tới hạn ôn trong Tiếng Anh trên lớp", "root greeting names the folder it is about");

    // an unknown folder
    p.send(json!({"t": "get_home", "folderId": "nope"})).await;
    assert_eq!(last_of(&mut p, "error").await["code"], "no_folder");
}

#[tokio::test]
async fn create_folder_twice_with_a_client_id_is_one_folder() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    let token = token_of(&ready);
    let cid = local_id();
    p.send(app_create_folder("Anh văn 9", "theo sách Global Success", &cid)).await;
    let f = until(&mut p, |x| x["t"] == "folders").await;
    assert_eq!(f[0]["t"], "folder_created", "folder_created comes before folders: {f:?}");
    assert_eq!(f[0]["clientId"], cid.as_str());
    let id = f[0]["id"].as_str().unwrap().to_string();
    let item = folder_item(f.last().unwrap(), &id).clone();
    assert_eq!((item["name"].as_str(), item["about"].as_str(), item["sessionCount"].as_i64(), item["hasKnowledge"].as_bool()), (Some("Anh văn 9"), Some("theo sách Global Success"), Some(0), Some(false)));
    assert_eq!(item["subject"], item["kind"]);

    // the connection dropped before the app saw the answer: the replay sends the same frame again
    let mut q = Phone::connect(e.addr).await;
    q.send(app_hello(None, Some(&token), None, None, None)).await;
    last_of(&mut q, "ready").await;
    q.send(app_create_folder("Anh văn 9", "theo sách Global Success", &cid)).await;
    let f = until(&mut q, |x| x["t"] == "folders").await;
    assert_eq!(f[0]["id"], id.as_str());
    assert_eq!(f[0]["clientId"], cid.as_str());
    assert_eq!(f.last().unwrap()["items"].as_array().unwrap().len(), 1, "no second folder");
    settle(&mut p).await;

    // no about at all (the app leaves it out): about is ""
    let b = make_folder(&mut p, "Linh tinh", "").await;
    p.send(json!({"t": "list_folders"})).await;
    let list = last_of(&mut p, "folders").await;
    assert_eq!(folder_item(&list, &b)["about"], "");

    // a v2 server's frame (`subject`, no clientId) still works and is not idempotent
    p.send(json!({"t": "create_folder", "name": "Hóa", "subject": "chung"})).await;
    let c = last_of(&mut p, "folder_created").await;
    assert!(c.get("clientId").is_none(), "{c}");
}

#[tokio::test]
async fn update_folder_and_the_kind_broadcast_after_the_model_answers() {
    let e = serve().await;
    let (mut p, _) = pair(&e).await;
    let (mut other, _) = pair(&e).await; // another phone: the kind goes to every phone
    p.send(app_create_folder("Anh văn 9", "theo sách Global Success", &local_id())).await;
    let f = until(&mut p, |x| x["t"] == "folders").await;
    let id = f[0]["id"].as_str().unwrap().to_string();
    assert_eq!(folder_item(f.last().unwrap(), &id)["kind"], "ngoai-ngu", "keyword guess first");
    settle(&mut p).await;

    // about only: the name is left out of the frame, so it stays
    p.send(app_update_folder(&id, None, Some("Luyện nói cuối tuần"))).await;
    let up = last_of(&mut p, "folders").await;
    assert_eq!((folder_item(&up, &id)["name"].as_str(), folder_item(&up, &id)["about"].as_str()), (Some("Anh văn 9"), Some("Luyện nói cuối tuần")));
    settle(&mut p).await;
    // name only: about stays
    p.send(app_update_folder(&id, Some("Anh văn lớp 9"), None)).await;
    let up = last_of(&mut p, "folders").await;
    assert_eq!((folder_item(&up, &id)["name"].as_str(), folder_item(&up, &id)["about"].as_str()), (Some("Anh văn lớp 9"), Some("Luyện nói cuối tuần")));
    settle(&mut p).await;

    // an empty about clears it (and no keyword names a kind: the old one stays until the model answers)
    p.send(app_update_folder(&id, Some("Phòng Thí nghiệm"), Some(""))).await;
    let up = last_of(&mut p, "folders").await;
    let item = folder_item(&up, &id);
    assert_eq!((item["name"].as_str(), item["about"].as_str(), item["kind"].as_str()), (Some("Phòng Thí nghiệm"), Some(""), Some("ngoai-ngu")));
    // the model's answer arrives by itself, as a new `folders` on every phone, with the new kind (and the same `subject`)
    let later = until(&mut p, |x| x["t"] == "folders" && folder_item(x, &id)["kind"] == "hoa").await.pop().unwrap();
    assert_eq!(folder_item(&later, &id)["subject"], "hoa");
    until(&mut other, |x| x["t"] == "folders" && folder_item(x, &id)["kind"] == "hoa").await;

    // v2 `rename_folder` still works; an unknown id is no_folder (the app shows the text)
    p.send(json!({"t": "rename_folder", "id": id, "name": "Văn"})).await;
    let up = until(&mut p, |x| x["t"] == "folders" && folder_item(x, &id)["name"] == "Văn").await;
    assert_eq!(folder_item(up.last().unwrap(), &id)["name"], "Văn");
    p.send(app_update_folder("nope", Some("x"), None)).await;
    assert_eq!(last_of(&mut p, "error").await["code"], "no_folder");
}

#[tokio::test]
async fn move_session_keeps_counts_and_isolation_in_step() {
    let e = serve().await;
    let (mut p, _) = pair(&e).await;
    let a = make_folder(&mut p, "Toán 9", "").await;
    let b = make_folder(&mut p, "Văn 9", "").await;
    let s = lesson_in(&mut p, None, "bài chưa có folder").await;

    p.send(app_move_session(&s, Some(&a))).await;
    let f = until(&mut p, |x| x["t"] == "folders").await;
    let sessions = f.iter().find(|x| x["t"] == "sessions").expect("`sessions` first");
    let item = sessions["items"].as_array().unwrap().iter().find(|i| i["sessionId"] == s.as_str()).unwrap();
    assert_eq!(item["folderId"], a.as_str());
    assert_eq!(folder_item(f.last().unwrap(), &a)["sessionCount"], 1, "the drawer reads sessionCount from `folders`");
    assert_eq!(folder_item(f.last().unwrap(), &b)["sessionCount"], 0);

    // into another folder, then out (`folderId: null`)
    p.send(app_move_session(&s, Some(&b))).await;
    let f = until(&mut p, |x| x["t"] == "folders").await;
    assert_eq!((folder_item(f.last().unwrap(), &a)["sessionCount"].as_i64(), folder_item(f.last().unwrap(), &b)["sessionCount"].as_i64()), (Some(0), Some(1)));
    p.send(app_move_session(&s, None)).await;
    let f = until(&mut p, |x| x["t"] == "folders").await;
    let item = f.iter().find(|x| x["t"] == "sessions").unwrap()["items"].as_array().unwrap().iter().find(|i| i["sessionId"] == s.as_str()).unwrap().clone();
    assert!(item.get("folderId").is_none(), "no folder: no folderId key (the app reads nonEmptyString): {item}");

    // errors
    p.send(app_move_session(&s, Some("nope"))).await;
    assert_eq!(last_of(&mut p, "error").await["code"], "no_folder");
    p.send(app_move_session("nope", Some(&a))).await;
    assert_eq!(last_of(&mut p, "error").await["code"], "no_session");
    settle(&mut p).await; // (the lists are sent after an error too)

    // deleting a session and a folder: counts and the lists follow
    p.send(app_move_session(&s, Some(&a))).await;
    until(&mut p, |x| x["t"] == "folders").await;
    p.send(json!({"t": "delete_folder", "id": a})).await;
    let f = until(&mut p, |x| x["t"] == "sessions").await;
    assert!(f.iter().any(|x| x["t"] == "folders"), "{f:?}");
    let item = f.last().unwrap()["items"].as_array().unwrap().iter().find(|i| i["sessionId"] == s.as_str()).unwrap().clone();
    assert!(item.get("folderId").is_none(), "its session left with the folder: the app's list is refreshed: {item}");
    // (the open session cannot be deleted: busy_session)
    p.send(json!({"t": "delete_session", "sessionId": s})).await;
    assert_eq!(last_of(&mut p, "error").await["code"], "busy_session");
    settle(&mut p).await;
    lesson_in(&mut p, None, "phiên khác").await;
    p.send(json!({"t": "delete_session", "sessionId": s})).await;
    let f = until(&mut p, |x| x["t"] == "folders").await;
    assert!(f.iter().find(|x| x["t"] == "sessions").unwrap()["items"].as_array().unwrap().iter().all(|i| i["sessionId"] != s.as_str()));
}

#[tokio::test]
async fn voices_list_the_wait_clips_and_each_clip_downloads() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    let token = token_of(&ready);
    // `LiveController.readyV2`: get_voices on every ready
    p.send(json!({"t": "get_voices"})).await;
    let v = last_of(&mut p, "voices").await;
    assert_eq!((v["provider"].as_str(), v["current"].as_str()), (Some("genvoice"), Some(VOICE)));
    let chi = v["items"].as_array().unwrap().iter().find(|i| i["id"] == VOICE).unwrap();
    assert_eq!((chi["preview"].as_bool(), &chi["fillers"]), (Some(true), &json!(["short-1", "hello-1"])));
    assert_eq!(v["fillers"], json!([{"id": "short-1", "text": "Đợi tớ một chút nha.", "when": "short"}, {"id": "hello-1", "text": "A lô, tớ nghe nè.", "when": "hello"}]));
    assert_eq!(v["items"][1]["fillers"], json!([]), "the other voice has no clips yet");

    // `LiveController.fillerRequest`: token in the query and in the Authorization header
    let c = reqwest::Client::new();
    for (path, body) in [(format!("/voice/{VOICE}/short-1.mp3"), "ID3-chi-short"), (format!("/voice/{VOICE}/hello-1.mp3"), "ID3-chi-hello"), (format!("/voice/{VOICE}.mp3"), "ID3-chi-preview")] {
        let r = c.get(format!("http://{}{path}?token={token}", e.addr)).bearer_auth(&token).send().await.unwrap();
        assert_eq!(r.status(), 200, "{path}");
        assert_eq!(r.headers()["content-type"], "audio/mpeg");
        assert_eq!(r.text().await.unwrap(), body);
        // either way of authenticating alone works too
        assert_eq!(c.get(format!("http://{}{path}", e.addr)).bearer_auth(&token).send().await.unwrap().status(), 200);
        assert_eq!(c.get(format!("http://{}{path}?token={token}", e.addr)).send().await.unwrap().status(), 200);
        assert_eq!(c.get(format!("http://{}{path}", e.addr)).send().await.unwrap().status(), 401);
    }
    // a clip the voice does not have, an unknown filler, an unknown voice
    for path in ["/voice/bbb/short-1.mp3".to_string(), format!("/voice/{VOICE}/nope.mp3"), "/voice/nope/short-1.mp3".to_string(), "/voice/nope.mp3".to_string()] {
        assert_eq!(c.get(format!("http://{}{path}?token={token}", e.addr)).send().await.unwrap().status(), 404, "{path}");
    }

    // choosing the other voice (`settings{voice}`): a fresh `voices` with the new current, as the app expects
    let mut s = json!({"t": "settings"});
    for (k, x) in app_settings("chat").as_object().unwrap() {
        s[k] = x.clone();
    }
    s["voice"] = json!("bbb");
    p.send(s).await;
    assert_eq!(last_of(&mut p, "voices").await["current"], "bbb");
}

#[tokio::test]
async fn sync_manifest_folder_session_profile_then_304_then_a_hint_for_exactly_what_changed() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    let token = token_of(&ready);
    let sync = Sync::new(&e, &token);
    let a = make_folder(&mut p, "Toán 9", "Đại số").await;
    let b = make_folder(&mut p, "Văn 9", "").await;
    let sa = lesson_in(&mut p, Some(&a), "học căn bậc hai").await;
    let loose = lesson_in(&mut p, None, "hỏi linh tinh").await;
    p.drain_quiet(500).await; // the hints of the setup

    // 1. manifest
    let m = sync.manifest().await;
    assert_eq!(m["v"], 1);
    assert!(m["serverTime"].is_string() && m["profile"]["etag"].is_string() && m["voices"]["etag"].is_string());
    let ids: Vec<&str> = m["folders"].as_array().unwrap().iter().map(|f| f["id"].as_str().unwrap()).collect();
    assert!(ids.contains(&a.as_str()) && ids.contains(&b.as_str()) && ids.len() == 2);
    let sess = m["sessions"].as_array().unwrap().iter().find(|s| s["sessionId"] == sa.as_str()).unwrap();
    assert_eq!(sess["folderId"], a.as_str());
    let loose_entry = m["sessions"].as_array().unwrap().iter().find(|s| s["sessionId"] == loose.as_str()).unwrap();
    assert!(loose_entry.get("folderId").is_none());

    // 2-4. every part, as the replica pulls them, with the manifest's etag as the ETag
    let fa = etag_in(&m, "folders", "id", &a).unwrap();
    let (s, tag, folder) = sync.fetch(&format!("folder/{a}"), None).await;
    assert_eq!((s, tag.as_deref()), (200, Some(fa.as_str())));
    assert_eq!(folder["folder"]["id"], a.as_str());
    assert!(folder["knowledge"].is_null() && folder["exams"] == json!([]) && folder["memoryMd"].is_string());
    assert_eq!((folder["review"]["t"].as_str(), folder["review"]["folderId"].as_str()), (Some("review"), Some(a.as_str())));
    let ssa = etag_in(&m, "sessions", "sessionId", &sa).unwrap();
    let (s, tag, sbody) = sync.fetch(&format!("session/{sa}"), None).await;
    assert_eq!((s, tag.as_deref()), (200, Some(ssa.as_str())));
    assert_eq!((sbody["sessionId"].as_str(), sbody["folderId"].as_str()), (Some(sa.as_str()), Some(a.as_str())));
    assert!(sbody["events"].as_array().unwrap().iter().all(|e| e["seq"].is_number()) && sbody["title"].is_string());
    let pe = m["profile"]["etag"].as_str().unwrap().to_string();
    let (s, tag, prof) = sync.fetch("profile", None).await;
    assert_eq!((s, tag.as_deref()), (200, Some(pe.as_str())));
    assert!(prof["md"].is_string() && prof["progress"]["t"] == "progress");

    // 5. the same again with If-None-Match: 304, same ETag header, empty body
    for (path, etag) in [("manifest".to_string(), None), (format!("folder/{a}"), Some(fa.clone())), (format!("session/{sa}"), Some(ssa.clone())), ("profile".to_string(), Some(pe.clone()))] {
        let etag = match etag {
            Some(e) => e,
            None => sync.fetch("manifest", None).await.1.unwrap(),
        };
        let (s, tag, body) = sync.fetch(&path, Some(&etag)).await;
        assert_eq!((s, tag.as_deref(), body), (304, Some(etag.as_str()), Value::Null), "{path}");
    }
    // 404 = gone
    assert_eq!(sync.fetch("folder/local-nope", None).await.0, 404);
    assert_eq!(sync.fetch("session/nope", None).await.0, 404);

    // 6. change one thing: the folder A's name. One hint, naming A and nothing else; its etag moved, B's did not.
    p.send(app_update_folder(&a, Some("Toán 9 · HK1"), None)).await;
    let h = until(&mut p, |x| x["t"] == "sync").await.pop().unwrap();
    assert_eq!((names(&h, "folders"), names(&h, "sessions"), h.get("profile")), (vec![a.clone()], Vec::<String>::new(), None), "{h}");
    let m2 = sync.manifest().await;
    assert_ne!(etag_in(&m2, "folders", "id", &a).unwrap(), fa);
    assert_eq!(etag_in(&m2, "folders", "id", &b), etag_in(&m, "folders", "id", &b));
    assert_eq!(etag_in(&m2, "sessions", "sessionId", &loose), etag_in(&m, "sessions", "sessionId", &loose));
    assert_eq!(m2["profile"], m["profile"]);
    // the app pulls that folder with its old etag and gets the new body and the new etag
    let (s, tag, folder) = sync.fetch(&format!("folder/{a}"), Some(&fa)).await;
    assert_eq!((s, tag), (200, etag_in(&m2, "folders", "id", &a)));
    assert_eq!(folder["folder"]["name"], "Toán 9 · HK1");
    assert!(p.drain_quiet(500).await.iter().all(|x| x["t"] != "sync"), "one change, one hint");

    // 7. a session outside folders renamed: that session only
    p.send(json!({"t": "rename_session", "sessionId": loose, "title": "Đổi tên"})).await;
    let h = until(&mut p, |x| x["t"] == "sync").await.pop().unwrap();
    assert_eq!((names(&h, "folders"), names(&h, "sessions")), (Vec::<String>::new(), vec![loose.clone()]), "{h}");
    let m3 = sync.manifest().await;
    assert_ne!(etag_in(&m3, "sessions", "sessionId", &loose), etag_in(&m2, "sessions", "sessionId", &loose));
    assert_eq!(etag_in(&m3, "sessions", "sessionId", &sa), etag_in(&m2, "sessions", "sessionId", &sa));
    p.drain_quiet(300).await;

    // 8. the tutor writes a style note: the profile only
    let r: Value = reqwest::Client::new()
        .post(format!("http://{}/mcp/{sa}", e.addr))
        .json(&json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "memory_note", "arguments": {"subject": "toan", "kind": "style", "topic": "Thích hình vẽ"}}}))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert!(r["result"].is_object(), "{r}");
    let h = until(&mut p, |x| x["t"] == "sync").await.pop().unwrap();
    assert_eq!((h["profile"].as_bool(), names(&h, "folders"), names(&h, "sessions")), (Some(true), Vec::<String>::new(), Vec::<String>::new()), "{h}");
    assert_ne!(sync.manifest().await["profile"], m3["profile"]);

    // 9. deleted things disappear from the manifest and answer 404 (what the replica drops)
    p.send(json!({"t": "delete_folder", "id": b})).await;
    let h = until(&mut p, |x| x["t"] == "sync" && names(x, "folders").contains(&b)).await.pop().unwrap();
    assert_eq!(names(&h, "folders"), vec![b.clone()]);
    assert!(etag_in(&sync.manifest().await, "folders", "id", &b).is_none());
    assert_eq!(sync.fetch(&format!("folder/{b}"), None).await.0, 404);
}

#[tokio::test]
async fn backup_frames_without_keys_are_sane() {
    let e = serve().await;
    let (mut p, _) = pair(&e).await;
    p.send(json!({"t": "get_backup"})).await;
    let b = last_of(&mut p, "backup").await;
    assert_eq!((b["enabled"].as_bool(), b["provider"].as_str()), (Some(false), Some("r2")));
    assert!(b.get("lastAt").is_none() && b.get("lastError").is_none() && b.get("nextAt").is_none(), "{b}");
    // `backup_now` with no keys: answers with the same status, starts nothing, the connection stays usable
    p.send(json!({"t": "backup_now"})).await;
    let n = last_of(&mut p, "backup").await;
    assert_eq!((n["enabled"].as_bool(), n["running"].as_bool()), (Some(false), Some(false)));
    assert!(p.drain_quiet(300).await.iter().all(|x| x["t"] != "error"));
    p.send(json!({"t": "get_backup"})).await;
    assert_eq!(last_of(&mut p, "backup").await["enabled"], false);
    turn(&mut p, "vẫn chạy").await;
}

#[tokio::test]
async fn the_offline_queue_replays_in_order_and_twice_is_harmless() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    let token = token_of(&ready);
    // what is on the server from before the phone went offline
    let existing = make_folder(&mut p, "Toán 9", "").await;
    let s_move = lesson_in(&mut p, None, "bài sẽ được chuyển").await;
    let s_gone = lesson_in(&mut p, None, "bài sẽ bị xóa").await;
    let s_name = lesson_in(&mut p, Some(&existing), "bài sẽ đổi tên").await;
    turn(&mut p, "để phiên hiện tại là phiên này").await; // the open session is s_name: it is never deleted by the queue

    // offline, the owner: created a folder (with a line about it), renamed it, moved a session into it,
    // renamed another session, deleted a third. `OpQueue` folds the rename into the create:
    let cid = local_id();
    let ops = [
        app_create_folder("Tiếng Anh trên lớp", "Anh 9 Global Success", &cid),
        // `OpQueue.resolve` rewrites the local id once `folder_created` brought the real one
        app_update_folder(&cid, None, Some("Anh 9 sách Global Success, cô hay cho viết lại câu")),
        app_move_session(&s_move, Some(&cid)),
        json!({"t": "rename_session", "sessionId": s_name, "title": "Câu điều kiện"}),
        json!({"t": "delete_session", "sessionId": s_gone}),
    ];

    // back online, a new connection; `replayOps`: the create first, waited for; then the rest, in order
    let mut q = Phone::connect(e.addr).await;
    q.send(app_hello(None, Some(&token), None, None, None)).await;
    last_of(&mut q, "ready").await;
    q.send(ops[0].clone()).await;
    let created = last_of(&mut q, "folder_created").await;
    assert_eq!(created["clientId"], cid.as_str());
    let real = created["id"].as_str().unwrap().to_string();
    assert_ne!(real, cid);
    for op in &ops[1..] {
        let mut op = op.clone();
        for k in ["id", "folderId"] {
            if op[k] == cid.as_str() {
                op[k] = json!(real);
            }
        }
        q.send(op).await;
    }
    // then `transport.send(.listFolders)` and `.listSessions()`
    q.send(json!({"t": "list_folders"})).await;
    q.send(json!({"t": "list_sessions"})).await;
    let after = settle(&mut q).await;
    assert!(after.iter().all(|x| x["t"] != "error"), "no op was refused: {after:?}");
    let folders = last_frame(&after, "folders").clone();
    let sessions = last_frame(&after, "sessions").clone();

    let item = folder_item(&folders, &real);
    assert_eq!(item["name"], "Tiếng Anh trên lớp");
    assert_eq!(item["about"], "Anh 9 sách Global Success, cô hay cho viết lại câu", "update by the real id applied after the create");
    assert_eq!(item["sessionCount"], 1, "the moved session is in it");
    assert_eq!(folders["items"].as_array().unwrap().len(), 2);
    let find = |id: &str| sessions["items"].as_array().unwrap().iter().find(|i| i["sessionId"] == id).cloned();
    assert_eq!(find(&s_move).unwrap()["folderId"], real.as_str());
    assert!(find(&s_gone).is_none(), "deleted");
    assert_eq!(find(&s_name).unwrap()["title"], "Câu điều kiện");
    assert_eq!(find(&s_name).unwrap()["folderId"], existing.as_str(), "the rename did not move it");

    // the connection died before the app removed the create from its queue: the whole queue goes out again
    let mut r = Phone::connect(e.addr).await;
    r.send(app_hello(None, Some(&token), None, None, None)).await;
    last_of(&mut r, "ready").await;
    r.send(ops[0].clone()).await;
    let again = last_of(&mut r, "folder_created").await;
    assert_eq!(again["id"], real.as_str(), "same clientId, same folder");
    r.send(app_update_folder(&real, None, Some("Anh 9 sách Global Success, cô hay cho viết lại câu"))).await;
    r.send(app_move_session(&s_move, Some(&real))).await;
    r.send(json!({"t": "delete_session", "sessionId": s_gone})).await; // already gone: no_session, harmless
    r.send(json!({"t": "list_folders"})).await;
    let after = settle(&mut r).await;
    assert!(after.iter().any(|x| x["t"] == "error" && x["code"] == "no_session"), "{after:?}");
    let folders = last_frame(&after, "folders");
    assert_eq!((folders["items"].as_array().unwrap().len(), folder_item(folders, &real)["sessionCount"].as_i64()), (2, Some(1)), "still two folders, one session in the new one");

    // an edit that still names the local id (the replay raced the answer, or the app was killed in between):
    // the server knows the folder by its clientId too
    let mut t = Phone::connect(e.addr).await;
    t.send(app_hello(None, Some(&token), None, None, Some(&cid))).await;
    let ready = last_of(&mut t, "ready").await;
    assert_eq!(ready["folderId"], real.as_str(), "hello.folderId may be the clientId");
    t.send(app_update_folder(&cid, Some("Tiếng Anh lớp 9"), None)).await;
    let f = until(&mut t, |x| x["t"] == "folders").await;
    assert_eq!(folder_item(f.last().unwrap(), &real)["name"], "Tiếng Anh lớp 9");
    settle(&mut t).await;
    t.send(app_move_session(&s_name, Some(&cid))).await;
    let f = settle(&mut t).await;
    assert_eq!(folder_item(last_frame(&f, "folders"), &real)["sessionCount"], 2);
    t.send(json!({"t": "new_session", "mode": "chat", "folderId": cid})).await;
    assert_eq!(last_of(&mut t, "ready").await["folderId"], real.as_str());
    t.send(json!({"t": "get_home", "folderId": cid})).await;
    assert_eq!(last_of(&mut t, "home").await["folderId"], real.as_str());
}

#[tokio::test]
async fn a_message_of_only_a_picture_is_a_turn() {
    let e = serve().await;
    let (mut p, ready) = pair(&e).await;
    let token = token_of(&ready);
    // `Uploader.upload`: POST /upload?name=… with Authorization: Bearer and the content type of the file
    let c = reqwest::Client::new();
    let up: Value = c
        .post(format!("http://{}/upload?name=trang%2013.jpg", e.addr))
        .bearer_auth(&token)
        .header("Content-Type", "image/jpeg")
        .body(vec![0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let (id, kind, name) = (up["fileId"].as_str().unwrap(), up["kind"].as_str().unwrap(), up["name"].as_str().unwrap());
    assert_eq!((kind, name), ("image", "trang 13.jpg"));
    // the token in the query works like it does everywhere else; no token does not
    let r = c.post(format!("http://{}/upload?name=b.pdf&token={token}", e.addr)).header("Content-Type", "application/pdf").body(b"%PDF-1.4 x".to_vec()).send().await.unwrap();
    assert_eq!(r.status(), 200);
    let r = c.post(format!("http://{}/upload?name=b.pdf", e.addr)).header("Content-Type", "application/pdf").body(b"%PDF-1.4 x".to_vec()).send().await.unwrap();
    assert_eq!(r.status(), 401);

    // `sendChat()` with an empty field and one attachment: `user_text{text:"", files:[id]}` (no `draft`, no `via`)
    p.send(json!({"t": "user_text", "text": "", "files": [id]})).await;
    let f = until(&mut p, is_turn_end).await;
    let echo = f.iter().find(|x| x["t"] == "user").expect("the picture is echoed as a user event");
    assert_eq!((echo["text"].as_str(), echo["files"][0]["fileId"].as_str()), (Some(""), Some(id)));
    assert!(f.iter().any(|x| x["t"] == "chat" && x["md"].as_str().unwrap_or("").contains("Mock thấy tệp image")), "the tutor got the picture: {f:?}");
    // `GET /file/<id>?token=` shows it again
    let r = c.get(format!("http://{}/file/{id}?token={token}", e.addr)).send().await.unwrap();
    assert_eq!((r.status().as_u16(), r.headers()["content-type"].to_str().unwrap().to_string()), (200, "image/jpeg".to_string()));

    // nothing at all, or files the server never saw: not a turn
    settle(&mut p).await;
    p.send(json!({"t": "user_text", "text": "", "files": []})).await;
    p.send(json!({"t": "user_text", "text": "  ", "files": ["no-such-file"]})).await;
    let rest = p.drain_quiet(400).await;
    assert!(rest.iter().all(|x| x["t"] != "user" && x["t"] != "state"), "{rest:?}");
    assert!(rest.iter().any(|x| x["t"] == "notice" && x["code"] == "bad_file"));
}

// ------------------------------------------------------------------------- photo{requestId, error}

/// A live (camera) session whose tutor asks for a picture; the capture timeout is long, so any
/// quick answer comes from the error and not from the timeout.
async fn live_capture(e: &Env) -> (Phone, String, String) {
    let mut p = Phone::connect(e.addr).await;
    let mut hello = app_hello(Some("424242"), None, None, None, None);
    hello["settings"] = app_settings("live");
    p.send(hello).await;
    let ready = last_of(&mut p, "ready").await;
    assert_eq!(ready["mode"], "live");
    (p, token_of(&ready), ready["sessionId"].as_str().unwrap().to_string())
}

#[tokio::test]
async fn a_photo_error_ends_the_capture_at_once_with_a_text_the_tutor_can_use() {
    let e = serve().await;
    let (mut p, _, sid) = live_capture(&e).await;
    p.send(json!({"t": "user_text", "text": "chụp đề giúp tớ"})).await;
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    let rid = req["requestId"].as_str().unwrap();
    let t0 = Instant::now();
    // `photo{requestId, error}`: no jpeg, no w/h
    p.send(json!({"t": "photo", "requestId": rid, "error": "camera unavailable in background"})).await;
    let rest = until(&mut p, is_turn_end).await;
    assert!(t0.elapsed() < Duration::from_secs(3), "answered by the error, not by the 8 s timeout: {:?}", t0.elapsed());
    let says: Vec<&str> = rest.iter().filter(|f| f["t"] == "say").map(|f| f["text"].as_str().unwrap()).collect();
    assert!(says.contains(&"Tớ chưa chụp được ảnh."), "the tutor took the failure branch: {says:?}");
    assert!(rest.iter().all(|f| !(f["t"] == "notice" && f["code"] == "bad_photo")), "an error photo is not a bad photo");
    assert!(rest.iter().any(|f| f["t"] == "state" && f["state"] == "thinking"), "the pill leaves the capture state");
    assert!(!e.dir.join("tutor").join("photos").join(&sid).exists(), "nothing was saved as a photo");
    // and the next turn is normal: nothing is left waiting
    p.send(json!({"t": "user_text", "text": "thôi, tiếp đi"})).await;
    until(&mut p, is_turn_end).await;
}

#[tokio::test]
async fn the_capture_photo_tool_reports_the_reason_as_plain_text() {
    let e = serve().await;
    let (mut p, _, sid) = live_capture(&e).await;
    let call = tokio::spawn({
        let url = format!("http://{}/mcp/{sid}", e.addr);
        async move {
            reqwest::Client::new()
                .post(url)
                .json(&json!({"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "capture_photo", "arguments": {}}}))
                .send()
                .await
                .unwrap()
                .json::<Value>()
                .await
                .unwrap()
        }
    });
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    let t0 = Instant::now();
    // a messy reason: control characters and far too long: one short line reaches the tutor
    let reason = format!("camera permission\ndenied\t{}", "x".repeat(400));
    p.send(json!({"t": "photo", "requestId": req["requestId"], "error": reason})).await;
    let r = call.await.unwrap();
    assert!(t0.elapsed() < Duration::from_secs(2));
    let res = &r["result"];
    assert_eq!(res["isError"], true, "{r}");
    assert_eq!(res["content"].as_array().unwrap().len(), 1);
    assert_eq!(res["content"][0]["type"], "text", "never an image block");
    let text = res["content"][0]["text"].as_str().unwrap();
    assert!(text.contains("không chụp được ảnh") && text.contains("camera permission denied"), "{text}");
    assert!(text.contains("chưa nhìn thấy") && text.contains("đính kèm ảnh"), "tells the tutor what to do: {text}");
    assert!(!text.contains('\n') && text.chars().count() < 520, "short and one line: {text}");
    assert!(!text.contains(&"x".repeat(200)), "the reason is cut");
}

#[tokio::test]
async fn photo_errors_that_match_no_capture_are_ignored_and_the_old_image_path_still_works() {
    let e = serve().await;
    let (mut p, _, sid) = live_capture(&e).await;
    let c = reqwest::Client::new();
    let mcp = format!("http://{}/mcp/{sid}", e.addr);
    let call = |id: u64| {
        let (c, mcp) = (c.clone(), mcp.clone());
        tokio::spawn(async move {
            c.post(mcp)
                .json(&json!({"jsonrpc": "2.0", "id": id, "method": "tools/call", "params": {"name": "capture_photo", "arguments": {}}}))
                .send()
                .await
                .unwrap()
                .json::<Value>()
                .await
                .unwrap()
        })
    };

    // an error with no capture waiting, one with no requestId (a hand-taken shot that failed), one for an old request
    p.send(json!({"t": "photo", "requestId": "old-request", "error": "late"})).await;
    p.send(json!({"t": "photo", "error": "no camera"})).await;
    let f = p.drain_quiet(300).await;
    assert!(f.iter().all(|x| x["t"] != "notice" && x["t"] != "error"), "silently ignored: {f:?}");

    // a waiting capture is not answered by an error that names another request
    let pending = call(1);
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    p.send(json!({"t": "photo", "requestId": "someone-else", "error": "not mine"})).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!pending.is_finished(), "still waiting for its own answer");
    // the old path: an image with the right requestId resolves it as an image
    let jpeg = base64::engine::general_purpose::STANDARD.encode([0xFFu8, 0xD8, 0xFF, 0xD9]);
    p.send(json!({"t": "photo", "requestId": req["requestId"], "jpeg": jpeg, "w": 1, "h": 1})).await;
    let r = pending.await.unwrap();
    assert_eq!((r["result"]["content"][0]["type"].as_str(), r["result"]["content"][0]["data"].as_str()), (Some("image"), Some(jpeg.as_str())));

    // an image wins over an error field in the same frame (a phone that sends both has the picture)
    let both = call(2);
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    p.send(json!({"t": "photo", "requestId": req["requestId"], "jpeg": jpeg, "error": "ignored", "w": 1, "h": 1})).await;
    assert_eq!(both.await.unwrap()["result"]["content"][0]["type"], "image");

    // after an error the next capture works as before, and an error does not leave the session waiting
    let first = call(3);
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    p.send(json!({"t": "photo", "requestId": req["requestId"], "error": "session interrupted"})).await;
    assert_eq!(first.await.unwrap()["result"]["isError"], true);
    let second = call(4);
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    p.send(json!({"t": "photo", "requestId": req["requestId"], "jpeg": jpeg, "w": 1, "h": 1})).await;
    assert_eq!(second.await.unwrap()["result"]["content"][0]["type"], "image");
    // an empty reason still ends the capture
    let third = call(5);
    let req = until(&mut p, |x| x["t"] == "capture_request").await.pop().unwrap();
    p.send(json!({"t": "photo", "requestId": req["requestId"], "error": ""})).await;
    let r = third.await.unwrap();
    assert!(r["result"]["content"][0]["text"].as_str().unwrap().contains("không rõ lý do"), "{r}");
    // a photo frame with neither picture nor error is still a bad photo
    p.send(json!({"t": "photo", "requestId": "x"})).await;
    assert_eq!(last_of(&mut p, "notice").await["code"], "bad_photo");
}
