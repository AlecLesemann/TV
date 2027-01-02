//! tvos-remoted: lets a paired phone on the home network act as a remote and keyboard (org.tvos.Remote1).
//! Keys go through Input1, like those of any other remote; text is typed into the focused window by wtype.
mod crypto;
mod http;
mod hub;

use common::{failed, load_json, save_json, state_dir, Error, Result};
use futures_util::StreamExt;
use hub::{Action, Ask, Hub, Saved};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::os::unix::fs::PermissionsExt;
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::io::AsyncWriteExt;
use tokio::net::TcpListener;
use tokio::sync::{mpsc, oneshot, watch};
use zbus::{interface, object_server::SignalEmitter, Connection};

const PATH: &str = "/org/tvos/Remote1";
const PORT: u16 = 8790;
const MAX_CLIENTS_PER_ADDRESS: usize = 8;
const MAX_CLIENTS: usize = 32;

fn port() -> u16 {
    std::env::var("TVOS_REMOTE_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(PORT)
}

/// The address other devices on the network reach us at. Connecting a UDP socket only picks the route; nothing is sent.
fn address() -> Option<IpAddr> {
    let s = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    s.connect((Ipv4Addr::new(192, 0, 2, 1), 9)).ok()?;
    s.local_addr().ok().map(|a| a.ip()).filter(|a| !a.is_unspecified())
}

fn rows(qr: &qrcodegen::QrCode) -> Vec<String> {
    (0..qr.size()).map(|y| (0..qr.size()).map(|x| if qr.get_module(x, y) { '1' } else { '0' }).collect()).collect()
}

#[derive(Clone)]
struct Remote {
    hub: Arc<Mutex<Hub>>,
    /// Counts up when the port may have to open or close; connections of an older count end.
    epoch: watch::Sender<u64>,
}

impl Remote {
    fn save(&self) -> Result<()> {
        let path = state_dir().join("phones.json");
        // Holds the phones' keys, so nobody but the TV user may read it, not even for a moment.
        let tmp = path.with_extension("tmp");
        std::fs::write(&tmp, b"").and_then(|_| std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600))).map_err(failed)?;
        save_json(&path, &self.hub.lock().unwrap().saved).map_err(failed)
    }
    fn refresh(&self) {
        self.epoch.send_modify(|n| *n += 1);
    }
}

#[interface(name = "org.tvos.Remote1")]
impl Remote {
    fn status(&self) -> String {
        let h = self.hub.lock().unwrap();
        let phones: Vec<Value> = h.saved.phones.iter().map(|p| json!({"id": p.id, "name": p.name, "added": p.added})).collect();
        json!({"enabled": h.saved.enabled, "pairing": h.pairing(Instant::now()), "phones": phones}).to_string()
    }

    async fn set_enabled(&self, on: bool, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        {
            let mut h = self.hub.lock().unwrap();
            h.saved.enabled = on;
            if !on {
                h.stop_pairing();
                h.end_sessions();
            }
        }
        self.save()?;
        self.refresh();
        Ok(Self::changed(&e).await?)
    }

    async fn start_pairing(&self, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<String> {
        let ip = address().ok_or_else(|| Error::NotSupported("The TV isn't connected to a network.".into()))?;
        let code = {
            let mut h = self.hub.lock().unwrap();
            if h.saved.phones.len() >= hub::MAX_PHONES {
                return Err(Error::Denied("Too many phones are connected. Remove one first.".into()));
            }
            h.saved.enabled = true;
            h.start_pairing(Instant::now())
        };
        self.save()?;
        self.refresh();
        let url = format!("http://{ip}:{}/", port());
        // What follows # stays in the phone; browsers never send it.
        let qr = qrcodegen::QrCode::encode_text(&format!("{url}#{code}"), qrcodegen::QrCodeEcc::Medium).map_err(failed)?;
        Self::changed(&e).await?;
        Ok(json!({"url": url, "code": code, "qr": rows(&qr), "seconds": hub::PAIRING_TIME.as_secs()}).to_string())
    }

    /// Any text as a code to scan: rows of 0 and 1.
    fn qr_code(&self, text: &str) -> Result<String> {
        let qr = qrcodegen::QrCode::encode_text(text, qrcodegen::QrCodeEcc::Medium).map_err(|_| Error::InvalidArgument("too long".into()))?;
        Ok(json!(rows(&qr)).to_string())
    }

    async fn stop_pairing(&self, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        self.hub.lock().unwrap().stop_pairing();
        self.refresh();
        Ok(Self::changed(&e).await?)
    }

    async fn forget(&self, id: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        if !self.hub.lock().unwrap().forget(id) {
            return Err(Error::NotFound(id.into()));
        }
        self.save()?;
        self.refresh();
        Ok(Self::changed(&e).await?)
    }

    #[zbus(signal)]
    async fn changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn paired(e: &SignalEmitter<'_>, name: &str) -> zbus::Result<()>;
}

/// What to do, and where the phone waits for an answer.
type Job = (Action, Option<oneshot::Sender<Value>>);

/// Opens the port while somebody may use it.
async fn listen(remote: Remote, actions: mpsc::Sender<Job>) {
    let mut epoch = remote.epoch.subscribe();
    let clients: Arc<Mutex<HashMap<IpAddr, usize>>> = Default::default();
    loop {
        epoch.borrow_and_update();
        if !remote.hub.lock().unwrap().listening(Instant::now()) {
            if epoch.changed().await.is_err() { return }
            continue;
        }
        // IPv4 only: with IPv6 the port could be open to the internet.
        let socket = match TcpListener::bind((Ipv4Addr::UNSPECIFIED, port())).await {
            Ok(s) => s,
            Err(e) => {
                eprintln!("port {}: {e}", port());
                tokio::time::sleep(Duration::from_secs(5)).await;
                continue;
            }
        };
        loop {
            let wanted = || remote.hub.lock().unwrap().listening(Instant::now());
            tokio::select! {
                _ = epoch.changed() => if !wanted() { break },
                // Pairing ends by itself.
                _ = tokio::time::sleep(Duration::from_secs(20)) => if !wanted() { remote.refresh(); break },
                c = socket.accept() => {
                    let Ok((stream, peer)) = c else { tokio::time::sleep(Duration::from_millis(200)).await; continue };
                    let ip = peer.ip();
                    {
                        let mut all = clients.lock().unwrap();
                        if !(http::is_local(ip) || stream.local_addr().is_ok_and(|a| a.ip() == ip)) || all.values().sum::<usize>() >= MAX_CLIENTS || all.get(&ip).is_some_and(|n| *n >= MAX_CLIENTS_PER_ADDRESS) { continue }
                        *all.entry(ip).or_default() += 1;
                    }
                    let (remote, actions, clients, mut epoch) = (remote.clone(), actions.clone(), clients.clone(), remote.epoch.subscribe());
                    tokio::spawn(async move {
                        let hub = remote.hub.clone();
                        let serve = http::Client::new(stream).serve(move |path, v| {
                            let (actions, hub) = (actions.clone(), hub.clone());
                            async move {
                            // Room first: a command that is accepted is carried out.
                            let Ok(slot) = actions.try_reserve() else { return (429, json!({"error": "busy"})) };
                            let unix = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
                            let (status, answer, action) = hub.lock().unwrap().handle(&path, &v, Instant::now(), unix);
                            match action {
                                Some(a @ Action::Ask(_)) => {
                                    let (tell, told) = oneshot::channel();
                                    slot.send((a, Some(tell)));
                                    let answer = match tokio::time::timeout(Duration::from_secs(5), told).await {
                                        Ok(Ok(v)) => v,
                                        _ => json!({"error": "The TV didn't answer."}),
                                    };
                                    let (s, c) = (v["s"].as_str().unwrap_or(""), v["c"].as_u64().unwrap_or(0));
                                    let sealed = hub.lock().unwrap().seal(s, c, &answer);
                                    return sealed.map_or((409, json!({"error": "session"})), |a| (200, a));
                                }
                                Some(a) => slot.send((a, None)),
                                None => {}
                            }
                            (status, answer)
                            }
                        });
                        let closed = async {
                            while epoch.changed().await.is_ok() {
                                if !remote.hub.lock().unwrap().listening(Instant::now()) { break }
                            }
                        };
                        tokio::select! { _ = serve => {}, _ = closed => {} }
                        let mut all = clients.lock().unwrap();
                        if let Some(n) = all.get_mut(&ip) {
                            *n -= 1;
                            if *n == 0 { all.remove(&ip); }
                        }
                    });
                }
            }
        }
    }
}

/// Types into the focused window. The text goes through a pipe, as arguments are visible to other programs.
async fn wtype(args: &[&str], text: &str) -> anyhow::Result<()> {
    let mut cmd = tokio::process::Command::new("wtype");
    cmd.args(args).stdin(Stdio::piped()).stdout(Stdio::null()).kill_on_drop(true);
    if !text.is_empty() {
        cmd.arg("-");
    }
    if std::env::var_os("WAYLAND_DISPLAY").is_none() {
        cmd.env("WAYLAND_DISPLAY", "wayland-1");
    }
    let mut child = cmd.spawn()?;
    if let Some(mut pipe) = child.stdin.take() {
        pipe.write_all(text.as_bytes()).await?;
    }
    let done = tokio::time::timeout(Duration::from_secs(5), child.wait()).await??;
    anyhow::ensure!(done.success(), "wtype: {done}");
    Ok(())
}

/// Calls one of the TV's services and reads its JSON answer.
async fn service(bus: &Connection, name: &str, method: &str, args: &(impl serde::Serialize + zbus::zvariant::DynamicType)) -> anyhow::Result<Value> {
    let full = format!("org.tvos.{name}");
    let call = bus.call_method(Some(full.as_str()), format!("/org/tvos/{name}"), Some(full.as_str()), method, args);
    let m = tokio::time::timeout(Duration::from_secs(4), call).await??;
    Ok(m.body().deserialize::<String>().ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default())
}

/// What a phone asks for, from the profile that is in use on the TV. The services check what that profile may do.
async fn answer(a: Ask, bus: &Connection) -> anyhow::Result<Value> {
    Ok(match a {
        Ask::Apps => {
            let all = service(bus, "Apps1", "List", &()).await?;
            let shown = all.as_array().into_iter().flatten().filter(|a| a["installed"] == true && a["hidden"] != true && a["kind"] != "runtime");
            json!({"apps": shown.map(|a| json!({"id": a["id"], "name": a["name"], "color": a["color"]})).collect::<Vec<_>>()})
        }
        Ask::Open(id) => service(bus, "Apps1", "Launch", &(id, "{}")).await.map(|_| json!({}))?,
        Ask::YouTube(url) => service(bus, "Apps1", "Launch", &("youtube", json!({"url": url}).to_string())).await.map(|_| json!({}))?,
        Ask::Lists => json!({"lists": service(bus, "Settings1", "Get", &("tools.lists",)).await?}),
        Ask::Add(name, line) => {
            let mut lists = service(bus, "Settings1", "Get", &("tools.lists",)).await?;
            let list = lists.as_array_mut().and_then(|l| l.iter_mut().find(|l| l[0] == name.as_str())).and_then(|l| l[1].as_array_mut());
            let list = list.ok_or_else(|| anyhow::anyhow!("The TV has no list called {name}."))?;
            anyhow::ensure!(list.len() < 200, "That list is full.");
            list.push(json!([line, false]));
            service(bus, "Settings1", "Set", &("tools.lists", lists.to_string())).await?;
            json!({"lists": lists})
        }
        Ask::Photo(bytes) => {
            let dir = std::env::var_os("TVOS_MEDIA_DIR").map_or_else(|| state_dir().join("media"), Into::into).join("Photos");
            std::fs::create_dir_all(&dir)?;
            let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
            let path = dir.join(format!("From a phone {now}.jpg"));
            std::fs::write(&path, bytes)?;
            service(bus, "Settings1", "Set", &("background.photo", json!(path.to_string_lossy()).to_string())).await?;
            service(bus, "Settings1", "Set", &("background.kind", "\"photo\"")).await?;
            // The library finds it too.
            let _ = service(bus, "Media1", "Scan", &("local",)).await;
            json!({})
        }
    })
}

/// The part of an error that a person can read.
fn reason(e: &anyhow::Error) -> String {
    match e.downcast_ref::<zbus::Error>() {
        Some(zbus::Error::MethodError(name, Some(text), _)) if name.as_str().starts_with("org.tvos.") => text.clone(),
        Some(_) => "That didn't work on the TV.".into(),
        None => e.to_string(),
    }
}

async fn act(a: Action, remote: &Remote, session: &Connection, system: Option<&Connection>, e: &SignalEmitter<'_>) -> anyhow::Result<()> {
    let input = "org.tvos.Input1";
    match a {
        Action::Key(k) => {
            let sys = system.ok_or_else(|| anyhow::anyhow!("no system bus"))?;
            sys.call_method(Some(input), "/org/tvos/Input1", Some(input), "Press", &(k,)).await?;
        }
        Action::Text(back, text) => {
            let args = ["-k", "BackSpace"].repeat(back);
            if back > 0 || !text.is_empty() {
                wtype(&args, &text).await?;
            }
        }
        // The TV's own keyboard takes Tab as Done, because Enter presses its highlighted key. Websites expect Enter.
        Action::Submit => {
            let native = match system {
                Some(s) => zbus::Proxy::new(s, input, "/org/tvos/Input1", input).await?.get_property::<String>("Keymap").await.is_ok_and(|k| k == "native"),
                None => true,
            };
            wtype(&["-k", if native { "Tab" } else { "Return" }], "").await?;
        }
        Action::Ask(_) => {} // answered in main()
        Action::Paired(name) => {
            remote.save()?;
            remote.refresh();
            Remote::changed(e).await?;
            Remote::paired(e, &name).await?;
            let toast = (format!("{name} can now control the TV"), r#"{"icon":"device-mobile"}"#);
            session.call_method(Some("org.tvos.Shell1"), "/org/tvos/Shell1", Some("org.tvos.Shell1"), "Toast", &toast).await?;
        }
    }
    Ok(())
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let saved: Saved = load_json(&state_dir().join("phones.json"));
    let remote = Remote { hub: Arc::new(Mutex::new(Hub::new(saved))), epoch: watch::channel(0).0 };
    let session = zbus::connection::Builder::session()?.serve_at(PATH, remote.clone())?.name("org.tvos.Remote1")?.build().await?;
    let system = Connection::system().await.map_err(|e| eprintln!("no system bus: {e}")).ok();
    let emitter = session.object_server().interface::<_, Remote>(PATH).await?.signal_emitter().clone();
    let (tx, mut rx) = mpsc::channel(64);
    tokio::spawn(listen(remote.clone(), tx));
    let mut lost = zbus::MessageStream::from(&session);
    loop {
        tokio::select! {
            // One at a time, so that letters and keys keep their order.
            Some(job) = rx.recv() => match job {
                (Action::Ask(a), Some(tell)) => {
                    let _ = tell.send(answer(a, &session).await.unwrap_or_else(|e| json!({"error": reason(&e)})));
                }
                (a, _) => if let Err(e) = act(a, &remote, &session, system.as_ref(), &emitter).await { eprintln!("{e}") },
            },
            m = lost.next() => if m.is_none() { anyhow::bail!("the session bus went away") },
            else => return Ok(()),
        }
    }
}
