//! tvos-inputd: takes over remotes, infrared receivers and gamepads and re-emits canonical keys from one
//! virtual device. See docs/ARCHITECTURE.md section 7 and interfaces/dbus/org.tvos.Input1.xml.

mod cec;
mod devices;
mod engine;
mod keys;

use anyhow::Context;
use common::{failed, load_json, save_json, Error, Result};
use devices::{Event, Node};
use engine::{Engine, Keymap, Out};
use evdev::{uinput::VirtualDevice, AttributeSet, EventType, InputEvent, KeyCode};
use futures_util::StreamExt;
use keys::Kind;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::PathBuf;
use std::time::Duration;
use tokio::sync::{mpsc, oneshot, watch};
use tokio::time::{sleep_until, Instant};
use zbus::{interface, object_server::SignalEmitter};

const PATH: &str = "/org/tvos/Input1";
const LEARN_TIME: Duration = Duration::from_secs(10);

#[derive(Serialize, Deserialize)]
#[serde(default)]
struct Config {
    /// Device id to raw code (as text) to canonical name.
    mappings: BTreeMap<String, BTreeMap<String, String>>,
    cec: bool,
}

impl Default for Config {
    fn default() -> Self {
        Config { mappings: BTreeMap::new(), cec: true }
    }
}

fn config_path() -> PathBuf {
    std::env::var_os("TVOS_SYSTEM_STATE_DIR").map(PathBuf::from).unwrap_or_else(|| "/var/lib/tvos-system".into()).join("input.json")
}

struct Open {
    path: PathBuf,
    node: Node,
    id: String,
    kind: Kind,
    grab: watch::Sender<bool>,
    map: HashMap<u32, u16>,
    /// An air-mouse remote or a couch keyboard: letters, a pointer and remote buttons in one receiver.
    air_mouse: bool,
}

enum Command {
    List(oneshot::Sender<String>),
    SetKeymap(Keymap),
    SetMapping(String, BTreeMap<String, String>, oneshot::Sender<Result<()>>),
    Learn(String, oneshot::Sender<Result<()>>),
    Configure(Value, oneshot::Sender<Result<()>>),
    Press(u16),
}

struct Bus {
    tx: mpsc::UnboundedSender<Command>,
    keymap: Keymap,
    cec: cec::Cec,
}

impl Bus {
    async fn ask<T>(&self, f: impl FnOnce(oneshot::Sender<T>) -> Command) -> Result<T> {
        let (tx, rx) = oneshot::channel();
        self.tx.send(f(tx)).map_err(failed)?;
        rx.await.map_err(failed)
    }
}

#[interface(name = "org.tvos.Input1")]
impl Bus {
    async fn list_devices(&self) -> Result<String> {
        self.ask(Command::List).await
    }

    async fn set_keymap(&mut self, name: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        let k = Keymap::parse(name).ok_or_else(|| Error::InvalidArgument(format!("unknown keymap {name}")))?;
        if k != self.keymap {
            self.keymap = k;
            self.tx.send(Command::SetKeymap(k)).map_err(failed)?;
            self.keymap_changed(&e).await?;
        }
        Ok(())
    }

    async fn set_mapping(&self, device: &str, mapping: &str) -> Result<()> {
        let m: BTreeMap<String, String> = serde_json::from_str(mapping).map_err(|e| Error::InvalidArgument(e.to_string()))?;
        for (raw, name) in &m {
            if raw.parse::<u32>().is_err() || keys::by_name(name).is_none() {
                return Err(Error::InvalidArgument(format!("bad mapping {raw}: {name}")));
            }
        }
        self.ask(|r| Command::SetMapping(device.into(), m, r)).await?
    }

    async fn learn(&self, device: &str) -> Result<()> {
        self.ask(|r| Command::Learn(device.into(), r)).await?
    }

    async fn configure(&self, config: &str) -> Result<()> {
        let v = serde_json::from_str(config).map_err(|e| Error::InvalidArgument(e.to_string()))?;
        self.ask(|r| Command::Configure(v, r)).await?
    }

    async fn press(&self, name: &str) -> Result<()> {
        let code = keys::by_name(name).filter(|c| *c != 0).ok_or_else(|| Error::InvalidArgument(format!("unknown key {name}")))?;
        self.tx.send(Command::Press(code)).map_err(failed)
    }

    async fn tv_power(&self, on: bool) -> Result<()> {
        let cec = self.cec.clone();
        // Transmitting waits for the bus, which can take a second.
        tokio::task::spawn_blocking(move || cec.tv_power(on))
            .await
            .map_err(failed)?
            .map_err(|e| if e.kind() == std::io::ErrorKind::NotFound { Error::NotSupported(e.to_string()) } else { failed(e) })
    }

    #[zbus(signal)]
    async fn devices_changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn learned(e: &SignalEmitter<'_>, device: &str, code: u32) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn tv_standby(e: &SignalEmitter<'_>) -> zbus::Result<()>;

    #[zbus(property)]
    fn keymap(&self) -> &str {
        self.keymap.name()
    }

    #[zbus(property)]
    fn cec_available(&self) -> bool {
        self.cec.available()
    }
}

/// Without the suffix that the kernel gives each interface of a composite device.
fn plain_name(name: &str, interfaces: usize) -> &str {
    let suffixes = [" Keyboard", " Mouse", " Consumer Control", " System Control"];
    let short = suffixes.iter().find_map(|s| name.strip_suffix(s)).filter(|_| interfaces > 1);
    short.unwrap_or(name)
}

struct Daemon {
    engine: Engine,
    out: VirtualDevice,
    open: HashMap<u64, Open>,
    rejected: HashSet<PathBuf>,
    next_key: u64,
    events: mpsc::UnboundedSender<(u64, Event)>,
    config: Config,
    learning: Option<(String, Instant)>,
}

impl Daemon {
    fn emit(&mut self, out: Vec<Out>) {
        // One packet per change, or a tap would collapse into nothing.
        for (code, down) in out {
            if let Err(e) = self.out.emit(&[InputEvent::new(EventType::KEY.0, code, down as i32)]) {
                eprintln!("virtual remote: {e}");
            }
        }
    }

    /// Opens new nodes. Returns whether any appeared.
    fn scan(&mut self) -> bool {
        let mut found = false;
        let Ok(dir) = std::fs::read_dir("/dev/input") else { return false };
        let paths: HashSet<PathBuf> =
            dir.flatten().map(|e| e.path()).filter(|p| p.file_name().is_some_and(|n| n.to_string_lossy().starts_with("event"))).collect();
        self.rejected.retain(|p| paths.contains(p));
        for path in paths {
            if self.rejected.contains(&path) || self.open.values().any(|o| o.path == path) {
                continue;
            }
            let Some((dev, node)) = devices::probe(&path) else {
                self.rejected.insert(path);
                continue;
            };
            devices::enable_wakeup(&node);
            if node.kind == Kind::Infrared {
                devices::enable_all_protocols(&node);
            }
            let key = self.next_key;
            self.next_key += 1;
            let (grab, rx) = watch::channel(false);
            devices::spawn_reader(key, dev, &node, rx, self.events.clone());
            let kind = node.kind;
            self.open.insert(key, Open { path, node, id: String::new(), kind, grab, map: HashMap::new(), air_mouse: false });
            found = true;
        }
        if found {
            self.regroup();
        }
        found
    }

    /// Joins the interfaces of one physical device, and recomputes ids, kinds, mappings and grabs.
    fn regroup(&mut self) {
        let mut groups: HashMap<(u16, u16, String), Vec<u64>> = HashMap::new();
        for (k, o) in &self.open {
            let physical = if o.node.physical.is_empty() { o.path.display().to_string() } else { o.node.physical.clone() };
            groups.entry((o.node.vendor, o.node.product, physical)).or_default().push(*k);
        }
        for ((vendor, product, _), members) in groups {
            let nodes: Vec<&Node> = members.iter().map(|k| &self.open[k].node).collect();
            let name = nodes.iter().map(|n| plain_name(&n.name, nodes.len())).min_by_key(|n| (n.len(), *n)).unwrap_or("").to_string();
            let any = |k: Kind| nodes.iter().any(|n| n.kind == k);
            // A remote with a keyboard interface that is not called a remote is a wireless keyboard.
            let kind = [Kind::Gamepad, Kind::Infrared, Kind::Cec, Kind::Keyboard, Kind::Remote, Kind::Mouse]
                .into_iter()
                .find(|k| any(*k))
                .unwrap_or(Kind::Remote);
            let has = |f: fn(&Node) -> bool| nodes.iter().any(|n| f(n));
            let air_mouse = has(|n| n.letters) && has(|n| n.pointer) && has(|n| n.remote_keys);
            let id = format!("{vendor:04x}:{product:04x}:{name}");
            let map: HashMap<u32, u16> = self
                .config
                .mappings
                .get(&id)
                .into_iter()
                .flatten()
                .filter_map(|(raw, name)| Some((raw.parse().ok()?, keys::by_name(name)?)))
                .collect();
            for k in members {
                let o = self.open.get_mut(&k).unwrap();
                o.id = id.clone();
                o.kind = kind;
                o.air_mouse = air_mouse;
                o.map = map.clone();
            }
        }
        self.update_grabs();
    }

    fn update_grabs(&mut self) {
        let game = self.engine.keymap() == Keymap::Game;
        let learning = self.learning.as_ref().map(|(d, _)| d.clone());
        let mut released = vec![];
        for (key, o) in &self.open {
            let wanted = match o.kind {
                Kind::Mouse => false,
                Kind::Gamepad => !game,
                // Only the media-key part of a plain keyboard, unless the user remapped it.
                Kind::Keyboard => !o.node.letters || o.air_mouse || !o.map.is_empty(),
                _ => true,
            };
            let learn = learning.as_ref().is_some_and(|d| d.is_empty() || *d == o.id);
            let grab = o.node.can_grab && (wanted || learn);
            if o.grab.send_if_modified(|g| std::mem::replace(g, grab) != grab) {
                released.push(*key);
            }
        }
        for key in released {
            let out = self.engine.release_device(key);
            self.emit(out);
        }
    }

    fn list(&self) -> String {
        let mut by_id: BTreeMap<&str, &Open> = BTreeMap::new();
        for o in self.open.values() {
            by_id.entry(&o.id).or_insert(o);
        }
        let list: Vec<Value> = by_id
            .into_iter()
            .map(|(id, o)| {
                let name = id.splitn(3, ':').nth(2).unwrap_or(id);
                json!({"id": id, "name": name, "kind": o.kind.name(), "bus": o.node.bus,
                       "mapping": self.config.mappings.get(id).cloned().unwrap_or_default()})
            })
            .collect();
        Value::from(list).to_string()
    }

    /// Returns a learned (device, code).
    fn event(&mut self, key: u64, ev: Event) -> Option<(String, u32)> {
        let now = Instant::now().into_std();
        let o = self.open.get(&key)?;
        let (source, raw, down) = match ev {
            Event::Key(s, raw, down) => (s, raw, down),
            Event::Scan(code) => (engine::Source::Scan, keys::scancode_raw(code), true),
            Event::Gone => return None,
        };
        if down && self.learning.as_ref().is_some_and(|(d, _)| d.is_empty() || *d == o.id) && o.kind != Kind::Mouse {
            return Some((o.id.clone(), raw));
        }
        // Releases always go through, so that nothing stays held. In a game, Home is still taken from the pad.
        let game_pad = o.kind == Kind::Gamepad && self.engine.keymap() == Keymap::Game;
        // Air-mouse receivers can put media keys beside the pointer or the letters, where we must not grab. There the
        // compositor sees ordinary keys itself, but not the high codes, so only those are translated.
        let high_key = raw >= 248 && o.kind != Kind::Gamepad;
        if down && !*o.grab.borrow() && !game_pad && !high_key {
            return None;
        }
        let out = if source == engine::Source::Scan {
            self.engine.scan(key, &o.map, raw, now)
        } else {
            self.engine.key(key, o.kind, &o.map, source, raw, down, now)
        };
        self.emit(out);
        None
    }

    fn save(&self) -> Result<()> {
        save_json(&config_path(), &self.config).map_err(failed)
    }
}

fn virtual_remote() -> std::io::Result<VirtualDevice> {
    let keys: AttributeSet<KeyCode> = (1..248).map(KeyCode).collect();
    VirtualDevice::builder()?.name(devices::VIRTUAL_NAME).with_keys(&keys)?.build()
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let out = virtual_remote().context("cannot create a device through /dev/uinput")?;
    let (event_tx, mut event_rx) = mpsc::unbounded_channel();
    let (cmd_tx, mut cmd_rx) = mpsc::unbounded_channel();
    let (standby_tx, mut standby_rx) = mpsc::unbounded_channel();
    let cec = cec::Cec::new(standby_tx);
    let config: Config = load_json(&config_path());
    let mut d = Daemon {
        engine: Engine::new(),
        out,
        open: HashMap::new(),
        rejected: HashSet::new(),
        next_key: 0,
        events: event_tx,
        config,
        learning: None,
    };
    // Watch before the first scan, or a device appearing in between would be missed.
    let _ = std::fs::create_dir_all("/dev/input");
    let ino = inotify::Inotify::init()?;
    ino.watches().add("/dev/input", inotify::WatchMask::CREATE | inotify::WatchMask::ATTRIB)?;
    ino.watches().add("/dev", inotify::WatchMask::CREATE | inotify::WatchMask::DELETE)?;
    let mut buffer = [0; 1024];
    let mut changes = ino.into_event_stream(&mut buffer)?;
    d.scan();
    cec.refresh(d.config.cec);

    let bus = zbus::connection::Builder::system()?
        .serve_at(PATH, Bus { tx: cmd_tx, keymap: Keymap::Native, cec: cec.clone() })?
        .name("org.tvos.Input1")?
        .build()
        .await?;
    let iface = bus.object_server().interface::<_, Bus>(PATH).await?;
    let emitter = iface.signal_emitter().clone();

    let mut rescan: Option<Instant> = None;
    loop {
        let far = Instant::now() + Duration::from_secs(3600);
        let hold = d.engine.next_deadline().map(Instant::from_std);
        let learn = d.learning.as_ref().map(|(_, t)| *t);
        let next = [hold, learn, rescan].into_iter().flatten().min().unwrap_or(far);
        tokio::select! {
            // Key events first: they are what the user feels.
            biased;
            Some((key, ev)) = event_rx.recv() => {
                if let Event::Gone = ev {
                    let out = d.engine.release_device(key);
                    d.emit(out);
                    d.open.remove(&key);
                    d.regroup();
                    Bus::devices_changed(&emitter).await?;
                } else if let Some((device, code)) = d.event(key, ev) {
                    d.learning = None;
                    d.update_grabs();
                    Bus::learned(&emitter, &device, code).await?;
                }
            }
            Some(cmd) = cmd_rx.recv() => match cmd {
                Command::List(r) => { let _ = r.send(d.list()); }
                Command::SetKeymap(k) => { d.engine.set_keymap(k); d.update_grabs(); }
                Command::SetMapping(id, m, r) => {
                    let known = d.open.values().any(|o| o.id == id) || d.config.mappings.contains_key(&id);
                    let result = if !known {
                        Err(Error::NotFound(id))
                    } else {
                        if m.is_empty() { d.config.mappings.remove(&id); } else { d.config.mappings.insert(id, m); }
                        d.regroup();
                        d.save()
                    };
                    let ok = result.is_ok();
                    let _ = r.send(result);
                    if ok { Bus::devices_changed(&emitter).await?; }
                }
                Command::Learn(id, r) => {
                    let known = id.is_empty() || d.open.values().any(|o| o.id == id);
                    let _ = r.send(if known { Ok(()) } else { Err(Error::NotFound(id.clone())) });
                    if known {
                        d.learning = Some((id, Instant::now() + LEARN_TIME));
                        d.update_grabs();
                    }
                }
                Command::Press(code) => {
                    // A remote with one button that means this key, so that the keymap applies.
                    let (map, now) = (HashMap::from([(0, code)]), std::time::Instant::now());
                    let mut out = d.engine.key(u64::MAX, Kind::Remote, &map, engine::Source::Key, 0, true, now);
                    out.extend(d.engine.key(u64::MAX, Kind::Remote, &map, engine::Source::Key, 0, false, now));
                    d.emit(out);
                }
                Command::Configure(v, r) => {
                    let mut result = Ok(());
                    if let Some(on) = v.get("cec").and_then(Value::as_bool) {
                        cec.refresh(on);
                        if on != d.config.cec {
                            d.config.cec = on;
                            result = d.save();
                        }
                    }
                    let _ = r.send(result);
                }
            },
            Some(()) = standby_rx.recv() => Bus::tv_standby(&emitter).await?,
            Some(_) = changes.next() => {
                // Give the kernel and udev a moment to finish the node.
                rescan.get_or_insert(Instant::now() + Duration::from_millis(150));
            }
            _ = sleep_until(next) => {
                let now = Instant::now();
                let out = d.engine.tick(now.into_std());
                d.emit(out);
                if learn.is_some_and(|t| t <= now) {
                    if let Some((id, _)) = d.learning.take() {
                        d.update_grabs();
                        Bus::learned(&emitter, &id, 0).await?;
                    }
                }
                if rescan.is_some_and(|t| t <= now) {
                    rescan = None;
                    let had_cec = cec.available();
                    cec.refresh(d.config.cec);
                    if had_cec != cec.available() { iface.get().await.cec_available_changed(&emitter).await?; }
                    if d.scan() { Bus::devices_changed(&emitter).await?; }
                }
            }
        }
    }
}
