//! Who may control the TV: pairing, paired phones and their sessions. Pure logic: time is passed in, so it is testable.
use crate::crypto::{hex, mac, random, stream, unhex, verify, Key};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use base64::Engine;
use std::time::{Duration, Instant};

pub const PAIRING_TIME: Duration = Duration::from_secs(300);
const SESSION_TIME: Duration = Duration::from_secs(12 * 3600);
const SESSIONS_PER_PHONE: usize = 4;
pub const MAX_PHONES: usize = 20;
const MAX_TEXT: usize = 500;
/// A photo comes in pieces; the phone makes it small enough first.
const MAX_PHOTO: usize = 6 << 20;

/// What a phone may press: names of Input1.Press.
const KEYS: &[&str] = &[
    "up", "down", "left", "right", "ok", "back", "menu", "home", "quick_settings", "search", "play_pause", "stop", "rewind",
    "fast_forward", "previous", "next", "volume_up", "volume_down", "mute", "power",
];

#[derive(Clone, Serialize, Deserialize)]
pub struct Phone {
    pub id: String,
    pub name: String,
    key: String,
    /// Unix seconds.
    pub added: u64,
}

#[derive(Serialize, Deserialize)]
#[serde(default)]
pub struct Saved {
    pub enabled: bool,
    pub phones: Vec<Phone>,
}
impl Default for Saved {
    fn default() -> Self {
        Saved { enabled: true, phones: vec![] }
    }
}

struct Session {
    id: String,
    phone: String,
    mac: Key,
    enc: Key,
    /// For what the TV says, so that no key is used twice.
    reply_mac: Key,
    reply_enc: Key,
    photo: Vec<u8>,
    last: u64,
    used: Instant,
}

#[derive(Debug, PartialEq)]
pub enum Action {
    Key(String),
    /// Delete this many characters, then type.
    Text(usize, String),
    /// Finished typing.
    Submit,
    /// A new phone with this name; the list must be saved.
    Paired(String),
    /// Something the phone wants an answer to.
    Ask(Ask),
}

#[derive(Debug, PartialEq)]
pub enum Ask {
    Apps,
    Open(String),
    YouTube(String),
    Lists,
    /// The list's name and the new line.
    Add(String, String),
    Photo(Vec<u8>),
}

/// The address the YouTube app opens, for whatever YouTube's "Share" or a browser's address bar gives.
fn youtube(link: &str) -> Option<String> {
    let link = link.split_whitespace().find(|w| w.contains("youtu"))?;
    let rest = link.strip_prefix("https://").or_else(|| link.strip_prefix("http://")).unwrap_or(link);
    let (host, path) = rest.split_once('/')?;
    let id = |s: &str| {
        let id: String = s.chars().take_while(|c| c.is_ascii_alphanumeric() || "-_".contains(*c)).collect();
        (id.len() == 11).then(|| format!("https://www.youtube.com/watch?v={id}"))
    };
    match host.to_ascii_lowercase().as_str() {
        "youtu.be" => id(path),
        "youtube.com" | "www.youtube.com" | "m.youtube.com" | "music.youtube.com" => {
            let (page, query) = path.split_once('?').unwrap_or((path, ""));
            if let Some(v) = query.split('&').find_map(|p| p.strip_prefix("v=")) { return id(v) }
            if let Some(v) = ["shorts/", "live/", "embed/"].iter().find_map(|p| page.strip_prefix(p)) { return id(v) }
            path.chars().all(|c| c.is_ascii_graphic()).then(|| format!("https://www.youtube.com/{path}"))
        }
        _ => None,
    }
}

#[derive(Default)]
pub struct Hub {
    pub saved: Saved,
    pairing: Option<(String, Instant)>,
    sessions: Vec<Session>,
}

type Answer = (u16, Value, Option<Action>);
fn no(status: u16, why: &str) -> Answer {
    (status, json!({ "error": why }), None)
}

/// Names come from the network and are shown on the TV, so markup and control characters are dropped.
fn clean_name(s: &str) -> String {
    let s: String = s.chars().filter(|c| c.is_alphanumeric() || " -_.'()".contains(*c)).take(40).collect();
    if s.trim().is_empty() { "Phone".into() } else { s.trim().into() }
}

impl Hub {
    pub fn new(saved: Saved) -> Self {
        Hub { saved, ..Default::default() }
    }

    pub fn start_pairing(&mut self, now: Instant) -> String {
        let code = crate::crypto::code();
        self.pairing = Some((code.clone(), now + PAIRING_TIME));
        code
    }
    pub fn stop_pairing(&mut self) {
        self.pairing = None;
    }
    pub fn pairing(&self, now: Instant) -> bool {
        self.pairing.as_ref().is_some_and(|(_, until)| now < *until)
    }
    /// Without a phone to serve there is no reason to have a port open.
    pub fn listening(&self, now: Instant) -> bool {
        self.pairing(now) || self.saved.enabled && !self.saved.phones.is_empty()
    }
    pub fn forget(&mut self, id: &str) -> bool {
        let n = self.saved.phones.len();
        self.saved.phones.retain(|p| p.id != id);
        self.sessions.retain(|s| s.phone != id);
        n != self.saved.phones.len()
    }
    pub fn end_sessions(&mut self) {
        self.sessions.clear();
    }

    pub fn handle(&mut self, path: &str, v: &Value, now: Instant, unix: u64) -> Answer {
        let text = |k: &str| v.get(k).and_then(Value::as_str).unwrap_or("");
        // Exactly 16 bytes, so that a value cannot run into the next one in a MAC.
        let nonce = |k: &str| Some(text(k)).filter(|n| n.len() == 32 && unhex(n).is_some());
        match path {
            "/pair" => {
                let Some(n) = nonce("n") else { return no(400, "bad request") };
                let Some((code, until)) = self.pairing.clone() else { return no(403, "closed") };
                if now >= until {
                    return no(403, "closed");
                }
                let secret = mac(code.as_bytes(), &["tvos-pair"]);
                if !verify(&secret, &["pair", n, text("name")], text("mac")) {
                    return no(403, "code");
                }
                if self.saved.phones.len() >= MAX_PHONES {
                    return no(403, "full");
                }
                self.pairing = None; // a code works once
                let (id, mine, name) = (hex(&random::<16>()), hex(&random::<16>()), clean_name(text("name")));
                let key = hex(&mac(&secret, &["key", n, &mine, &id]));
                self.saved.phones.push(Phone { id: id.clone(), name: name.clone(), key, added: unix });
                let proof = hex(&mac(&secret, &["paired", n, &mine, &id]));
                (200, json!({ "id": id, "n": mine, "mac": proof }), Some(Action::Paired(name)))
            }
            // A session starts without proof, and is useless without the phone's key.
            "/hello" => {
                let Some(n) = nonce("n") else { return no(400, "bad request") };
                if !self.saved.enabled && !self.pairing(now) {
                    return no(403, "off");
                }
                let Some(p) = self.saved.phones.iter().find(|p| p.id == text("id")) else { return no(403, "unknown") };
                let Some(key) = unhex(&p.key) else { return no(403, "unknown") };
                let (sid, mine) = (hex(&random::<16>()), hex(&random::<16>()));
                let derive = |what: &str| mac(&key, &[what, n, &mine, &sid]);
                self.sessions.retain(|s| now.duration_since(s.used) < SESSION_TIME);
                while self.sessions.iter().filter(|s| s.phone == p.id).count() >= SESSIONS_PER_PHONE {
                    // Never-used ones go first, so that someone who only knows an id cannot push out the phone.
                    let oldest = self.sessions.iter().enumerate().filter(|(_, s)| s.phone == p.id).min_by_key(|(_, s)| (s.last > 0, s.used)).map(|(i, _)| i);
                    self.sessions.remove(oldest.unwrap());
                }
                let proof = hex(&derive("hello"));
                self.sessions.push(Session { id: sid.clone(), phone: p.id.clone(), mac: derive("mac"), enc: derive("enc"), reply_mac: derive("reply-mac"), reply_enc: derive("reply-enc"), photo: vec![], last: 0, used: now });
                (200, json!({ "s": sid, "n": mine, "mac": proof }), None)
            }
            "/do" => {
                let Some(c) = v.get("c").and_then(Value::as_u64) else { return no(400, "bad request") };
                let Some(s) = self.sessions.iter_mut().find(|s| s.id == text("s") && now.duration_since(s.used) < SESSION_TIME) else {
                    return no(409, "session");
                };
                if !verify(&s.mac, &[&s.id, &c.to_string(), text("d")], text("m")) {
                    return no(403, "mac");
                }
                if c <= s.last {
                    return no(403, "replay");
                }
                s.last = c;
                s.used = now;
                let Some(mut d) = unhex(text("d")) else { return no(400, "bad request") };
                stream(&s.enc, c, &mut d);
                let d = serde_json::from_slice::<Value>(&d).unwrap_or_default();
                if let Some(piece) = d.get("photo").and_then(Value::as_str) {
                    if d.get("first").is_some() { s.photo.clear(); }
                    match base64::engine::general_purpose::STANDARD.decode(piece) {
                        Ok(b) if s.photo.len() + b.len() <= MAX_PHOTO => s.photo.extend(b),
                        _ => { s.photo = vec![]; return no(413, "photo") }
                    }
                    if d.get("last").is_none() { return (200, json!({}), None) }
                    let photo = std::mem::take(&mut s.photo);
                    // Phones send what they drew themselves: always a JPEG.
                    if !photo.starts_with(&[0xff, 0xd8, 0xff]) { return no(400, "photo") }
                    return (200, json!({}), Some(Action::Ask(Ask::Photo(photo))));
                }
                match command(&d) {
                    Some(a) => (200, json!({}), Some(a)),
                    None => no(400, "bad command"),
                }
            }
            _ => no(404, "not found"),
        }
    }

    /// Encrypts the answer to command `c` of session `s`.
    pub fn seal(&self, s: &str, c: u64, answer: &Value) -> Option<Value> {
        let s = self.sessions.iter().find(|x| x.id == s)?;
        let mut d = answer.to_string().into_bytes();
        stream(&s.reply_enc, c, &mut d);
        let d = hex(&d);
        Some(json!({ "m": hex(&mac(&s.reply_mac, &[&s.id, &c.to_string(), &d])), "d": d }))
    }
}

fn command(v: &Value) -> Option<Action> {
    if let Some(k) = v.get("key").and_then(Value::as_str) {
        return KEYS.contains(&k).then(|| Action::Key(k.into()));
    }
    let word = |k: &str, max: usize| v.get(k).and_then(Value::as_str).map(|s| s.chars().filter(|c| !c.is_control()).take(max).collect::<String>()).filter(|s| !s.trim().is_empty());
    if let Some(what) = v.get("ask").and_then(Value::as_str) {
        return Some(Action::Ask(match what {
            "apps" => Ask::Apps,
            "lists" => Ask::Lists,
            _ => return None,
        }));
    }
    if let Some(id) = word("open", 100) {
        return Some(Action::Ask(Ask::Open(id)));
    }
    if let Some(link) = word("youtube", 2000) {
        return youtube(&link).map(|l| Action::Ask(Ask::YouTube(l)));
    }
    if let Some(list) = word("list", 60) {
        return Some(Action::Ask(Ask::Add(list, word("add", 120)?.trim().into())));
    }
    if v.get("submit").is_some() {
        return Some(Action::Submit);
    }
    let text: String = v.get("text")?.as_str()?.chars().filter(|c| !c.is_control()).collect();
    let back = v.get("back").and_then(Value::as_u64).unwrap_or(0) as usize;
    (text.chars().count() <= MAX_TEXT && back <= MAX_TEXT).then_some(Action::Text(back, text))
}

#[cfg(test)]
mod tests {
    use super::*;
    const N: &str = "000102030405060708090a0b0c0d0e0f";

    fn pair(h: &mut Hub, code: &str, now: Instant) -> Option<(String, Vec<u8>)> {
        let s = mac(code.as_bytes(), &["tvos-pair"]);
        let (st, r, _) = h.handle("/pair", &json!({"n": N, "name": "<b>A</b>", "mac": hex(&mac(&s, &["pair", N, "<b>A</b>"]))}), now, 1);
        if st != 200 { return None }
        let (id, n) = (r["id"].as_str().unwrap(), r["n"].as_str().unwrap());
        assert!(verify(&s, &["paired", N, n, id], r["mac"].as_str().unwrap()));
        Some((id.into(), mac(&s, &["key", N, n, id]).to_vec()))
    }
    fn hello(h: &mut Hub, id: &str, key: &[u8], now: Instant) -> (String, Key, Key) {
        let (st, r, _) = h.handle("/hello", &json!({"id": id, "n": N}), now, 1);
        assert_eq!(st, 200);
        let (s, n) = (r["s"].as_str().unwrap(), r["n"].as_str().unwrap());
        (s.into(), mac(key, &["mac", N, n, s]), mac(key, &["enc", N, n, s]))
    }
    fn packet(s: &(String, Key, Key), c: u64, cmd: Value) -> Value {
        let mut d = cmd.to_string().into_bytes();
        stream(&s.2, c, &mut d);
        let d = hex(&d);
        json!({"s": s.0, "c": c, "d": d, "m": hex(&mac(&s.1, &[&s.0, &c.to_string(), &d]))})
    }

    #[test]
    fn pairing() {
        let (mut h, now) = (Hub::default(), Instant::now());
        assert!(!h.listening(now));
        assert!(pair(&mut h, "", now).is_none(), "closed");
        let code = h.start_pairing(now);
        assert!(h.listening(now));
        assert!(pair(&mut h, "0000000000000000", now).is_none(), "wrong code");
        assert!(pair(&mut h, &code, now + PAIRING_TIME).is_none(), "too late");
        assert!(pair(&mut h, &code, now).is_some());
        assert_eq!(h.saved.phones[0].name, "bAb");
        assert!(pair(&mut h, &code, now).is_none(), "a code works once");
        assert!(h.listening(now));
        h.saved.enabled = false;
        assert!(!h.listening(now));
    }

    #[test]
    fn links() {
        let v = Some("https://www.youtube.com/watch?v=dQw4w9WgXcQ".to_string());
        for l in ["https://youtu.be/dQw4w9WgXcQ?si=abc", "Look: https://m.youtube.com/watch?app=x&v=dQw4w9WgXcQ&t=1s", "youtube.com/shorts/dQw4w9WgXcQ"] { assert_eq!(youtube(l), v, "{l}"); }
        assert_eq!(youtube("https://www.youtube.com/@nasa"), Some("https://www.youtube.com/@nasa".into()));
        for l in ["https://evil.example/youtube.com/watch?v=dQw4w9WgXcQ", "https://youtu.be/short", "hello"] { assert_eq!(youtube(l), None, "{l}"); }
    }

    #[test]
    fn photos_and_answers() {
        let (mut h, now) = (Hub::default(), Instant::now());
        let code = h.start_pairing(now);
        let (id, key) = pair(&mut h, &code, now).unwrap();
        let s = hello(&mut h, &id, &key, now);
        let b = |x: &[u8]| base64::engine::general_purpose::STANDARD.encode(x);
        assert_eq!(h.handle("/do", &packet(&s, 1, json!({"photo": b(&[0xff, 0xd8]), "first": 1})), now, 1).2, None);
        assert_eq!(h.handle("/do", &packet(&s, 2, json!({"photo": b(&[0xff, 7]), "last": 1})), now, 1).2, Some(Action::Ask(Ask::Photo(vec![0xff, 0xd8, 0xff, 7]))));
        assert_eq!(h.handle("/do", &packet(&s, 3, json!({"photo": b(b"GIF8"), "first": 1, "last": 1})), now, 1).0, 400);
        assert_eq!(h.handle("/do", &packet(&s, 4, json!({"list": "Shopping", "add": " milk "})), now, 1).2, Some(Action::Ask(Ask::Add("Shopping".into(), "milk".into()))));
        let sealed = h.seal(&s.0, 4, &json!({"ok": true})).unwrap();
        assert!(!sealed.to_string().contains("ok") && h.seal("x", 4, &json!({})).is_none());
    }

    #[test]
    fn commands() {
        let (mut h, now) = (Hub::default(), Instant::now());
        let code = h.start_pairing(now);
        let (id, key) = pair(&mut h, &code, now).unwrap();
        let s = hello(&mut h, &id, &key, now);
        let go = |h: &mut Hub, p: &Value| { let (st, _, a) = h.handle("/do", p, now, 1); (st, a) };
        let p = packet(&s, 1, json!({"key": "up"}));
        assert_eq!(go(&mut h, &p), (200, Some(Action::Key("up".into()))));
        assert_eq!(go(&mut h, &p), (403, None), "replayed");
        let mut forged = packet(&s, 2, json!({"key": "up"}));
        forged["c"] = json!(3);
        assert_eq!(go(&mut h, &forged), (403, None), "renumbered");
        assert_eq!(go(&mut h, &packet(&(s.0.clone(), [0; 32], s.2), 9, json!({"key": "up"}))), (403, None), "wrong key");
        assert_eq!(go(&mut h, &packet(&s, 4, json!({"text": "hé\n", "back": 2}))), (200, Some(Action::Text(2, "hé".into()))));
        assert_eq!(go(&mut h, &packet(&s, 5, json!({"key": "none"}))).0, 400);
        assert_eq!(go(&mut h, &packet(&s, 6, json!({"text": "x".repeat(501)}))).0, 400);
        // Strangers who know the id cannot push out the session in use.
        for _ in 0..9 { hello(&mut h, &id, &key, now); }
        assert_eq!(go(&mut h, &packet(&s, 7, json!({"submit": 1}))), (200, Some(Action::Submit)));
        assert!(h.sessions.len() <= SESSIONS_PER_PHONE);
        h.forget(&id);
        assert_eq!(go(&mut h, &packet(&s, 8, json!({"key": "up"}))).0, 409, "forgotten phones stop at once");
        assert_eq!(h.handle("/hello", &json!({"id": id, "n": N}), now, 1).0, 403);
    }
}
