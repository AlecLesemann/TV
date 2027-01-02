//! App lifecycle and the org.tvos.Apps1 interface.
use crate::{catalog::{self, Kind, Manifest}, install, logos, sandbox, state::State, sway, units::{self, Owner, Units}};
use common::{failed, Error, Result};
use futures_util::StreamExt;
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap}, path::PathBuf, sync::{Arc, Mutex, MutexGuard},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use zbus::{proxy::CacheProperties, zvariant, Connection, Proxy};

const PATH: &str = "/org/tvos/Apps1";
const IFACE: &str = "org.tvos.Apps1";
/// An app that shows nothing for this long has failed to open. The first start of a web app from a hard disk
/// is slow, so be patient. `TVOS_OPEN_TIMEOUT` (seconds) overrides it in tests.
fn open_timeout() -> Duration {
    Duration::from_secs(std::env::var("TVOS_OPEN_TIMEOUT").ok().and_then(|v| v.parse().ok()).unwrap_or(90))
}
/// Below this much available memory (KiB), background apps close, least recently used first.
const LOW_MEMORY: u64 = 700 * 1024;
/// Up to this much total memory (KiB) only one app stays open behind the current one; otherwise three.
const SMALL_PC: u64 = 7 * 1024 * 1024;

struct Running { state: &'static str, windows: BTreeSet<i64>, closing: bool, frozen: bool, active: bool, serial: u64, used: Instant, from: String }

#[derive(Default)]
struct Inner {
    apps: BTreeMap<String, Manifest>,
    saved: State,
    running: HashMap<String, Running>,
    crashed: BTreeSet<String>,
    flatpaks: BTreeSet<String>,
    updates: BTreeSet<String>,
    jobs: BTreeSet<String>,
    foreground: String,
    /// The app the user asked for last; it comes forward when its window opens.
    wanted: String,
    profile: String,
    allowed: Option<Vec<String>>,
    serial: u64,
}

impl Inner {
    /// The native app in front may be opening the next one as a part of itself, as YouTube does with its player.
    fn opener(&self, id: &str) -> bool { self.foreground == id && self.apps.get(id).is_some_and(|m| m.kind == Kind::Native) }
    fn app(&self, id: &str) -> Result<Manifest> { self.apps.get(id).cloned().ok_or_else(|| Error::NotFound(format!("no app called {id}"))) }
    fn installed(&self, m: &Manifest) -> bool {
        match m.kind {
            Kind::Native => !self.saved.removed.contains(&m.id),
            Kind::Web => self.saved.installed.contains(&m.id) || (m.preinstalled && !self.saved.removed.contains(&m.id)),
            Kind::Flatpak => self.flatpaks.contains(&m.flatpak_ref),
            Kind::Runtime => install::chrome_version().is_some(),
        }
    }
    fn permitted(&self, m: &Manifest) -> bool { m.hidden || self.allowed.as_ref().is_none_or(|a| a.contains(&m.id)) }
    fn json(&self, m: &Manifest) -> Value {
        let mut v = m.raw.clone();
        let state = self.running.get(&m.id).map(|r| r.state).unwrap_or(if self.crashed.contains(&m.id) { "crashed" } else { "stopped" });
        v.insert("installed".into(), self.installed(m).into());
        v.insert("installing".into(), self.jobs.contains(&m.id).into());
        v.insert("state".into(), state.into());
        v.insert("allowed".into(), self.permitted(m).into());
        v.insert("update_available".into(), self.updates.contains(&m.id).into());
        v.insert("last_opened".into(), self.saved.opened.get(&self.profile).and_then(|o| o.get(&m.id)).copied().unwrap_or(0).into());
        if let Some(p) = m.icon_path() { v.insert("icon_path".into(), p.into()); }
        if let Some(p) = m.banner_path() { v.insert("banner_path".into(), p.into()); }
        if let Some(p) = logos::path(m) {
            // The banner is lettering that stands in until the logo is here.
            v.insert("icon_path".into(), p.to_string_lossy().into());
            v.remove("banner_path");
            if m.logo.as_ref().is_some_and(|l| l.fill) { v.insert("banner_path".into(), p.to_string_lossy().into()); }
            if let Some(c) = m.logo.as_ref().map(|l| l.color.as_str()).filter(|c| !c.is_empty()) { v.insert("color".into(), c.into()); }
        }
        if m.kind == Kind::Web && install::chrome_version().is_none() { v.insert("needs".into(), "chrome".into()); }
        v.into()
    }
}

#[derive(Clone)]
pub struct Apps { inner: Arc<Mutex<Inner>>, conn: Connection, system: Option<Connection>, units: Units }

fn now() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0) }
fn state_file() -> PathBuf { common::state_dir().join("apps.json") }
fn profiles_dir() -> PathBuf { common::state_dir().join("profiles") }
fn workspace(id: &str) -> String { format!("workspace --no-auto-back-and-forth \"app:{id}\"") }

fn memory(field: &str) -> u64 {
    std::fs::read_to_string("/proc/meminfo").ok()
        .and_then(|t| t.lines().find_map(|l| l.strip_prefix(field)?.split_whitespace().next()?.parse().ok()))
        .unwrap_or(u64::MAX)
}

fn percent_encode(s: &str) -> String {
    s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
}

fn score(m: &Manifest, q: &str) -> Option<f64> {
    let name = m.name.to_lowercase();
    if name == q { return Some(1.0); }
    if name.starts_with(q) { return Some(0.9); }
    if name.split(|c: char| !c.is_alphanumeric()).any(|w| w.starts_with(q)) { return Some(0.7); }
    if name.contains(q) { return Some(0.5); }
    (q.len() >= 4 && m.description.to_lowercase().contains(q)).then_some(0.3)
}

impl Apps {
    pub async fn new(conn: Connection) -> anyhow::Result<Self> {
        let units = Units::new(&conn).await?;
        let mut inner = Inner {
            apps: catalog::load(&common::data_dir().join("apps")),
            saved: common::load_json(&state_file()),
            profile: "default".into(),
            ..Default::default()
        };
        // Before 0.3 these were websites themselves: their sign-ins move to the web app beside them.
        for m in inner.apps.values().filter(|m| !m.companion.is_empty()) { install::move_browser(&profiles_dir(), &m.id, &m.companion); }
        inner.flatpaks = install::flatpak_installed().await.into_iter().collect();
        // Apps keep running when appd restarts, so pick them up again.
        for id in units.running().await? {
            if inner.apps.contains_key(&id) {
                inner.running.insert(id, Running { state: "running", windows: BTreeSet::new(), closing: false, frozen: false, active: true, serial: 0, used: Instant::now(), from: String::new() });
            }
        }
        let system = zbus::Connection::system().await.map_err(|e| eprintln!("no system bus: {e}")).ok();
        Ok(Self { inner: Arc::new(Mutex::new(inner)), conn, system, units })
    }

    fn lock(&self) -> MutexGuard<'_, Inner> { self.inner.lock().unwrap_or_else(|e| e.into_inner()) }

    async fn emit<B: serde::Serialize + zvariant::DynamicType>(&self, name: &str, body: &B) {
        if let Err(e) = self.conn.emit_signal(None::<&str>, PATH, IFACE, name, body).await { eprintln!("signal {name}: {e}"); }
    }
    async fn state_changed(&self, id: &str, state: &str, detail: &str) {
        eprintln!("{id}: {state} {detail}");
        self.emit("StateChanged", &(id, state, detail)).await;
    }
    fn save(&self) {
        if let Err(e) = common::save_json(&state_file(), &self.lock().saved) { eprintln!("could not save state: {e}"); }
    }

    // ---- Profiles ----

    async fn refresh_profile(&self) {
        let read = async {
            let p: Proxy = zbus::proxy::Builder::new(&self.conn).destination("org.tvos.Profiles1")?.path("/org/tvos/Profiles1")?
                .interface("org.tvos.Profiles1")?.cache_properties(CacheProperties::No).build().await?;
            let active: String = p.get_property("Active").await?;
            let list: String = p.call("List", &()).await?;
            zbus::Result::Ok((active, list))
        };
        // Keep the last known answer when settingsd is restarting.
        let Ok(Ok((active, list))) = tokio::time::timeout(Duration::from_secs(2), read).await else { return };
        if active.is_empty() || !active.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_') { return; }
        let list: Vec<Value> = serde_json::from_str(&list).unwrap_or_default();
        let allowed = list.iter().find(|p| p["id"] == active.as_str()).and_then(|p| p["allowed_apps"].as_array())
            .map(|a| a.iter().filter_map(|v| v.as_str().map(Into::into)).collect());
        let mut i = self.lock();
        i.profile = active;
        i.allowed = allowed;
    }

    // ---- Windows ----

    /// Puts a window full-screen on its app's workspace, and in front when the user is waiting for it.
    async fn place(&self, con: i64, pid: u32) {
        let id = match units::owner(pid) {
            Some(Owner::App(id)) => id,
            Some(Owner::Flatpak(r)) => match self.lock().apps.values().find(|m| m.flatpak_ref == r) { Some(m) => m.id.clone(), None => return },
            None => return,
        };
        let (front, opened) = {
            let mut i = self.lock();
            let front = i.wanted == id;
            let Some(r) = i.running.get_mut(&id) else { return };
            r.windows.insert(con);
            let opened = r.state == "starting";
            r.state = "running";
            (front, opened)
        };
        if let Err(e) = sway::command(&format!("[con_id={con}] move container to workspace \"app:{id}\", border none, fullscreen enable")).await { eprintln!("{e:#}"); }
        if front {
            if let Err(e) = sway::command(&format!("{}; [con_id={con}] focus", workspace(&id))).await { eprintln!("{e:#}"); }
        }
        if opened { self.state_changed(&id, "running", "").await; }
        if !front { self.background(&id).await; }
    }

    async fn window_closed(&self, con: i64) {
        // A pop-up closed: give the full screen back to the window below it.
        let next = self.lock().running.values_mut().find_map(|r| r.windows.remove(&con).then(|| r.windows.last().copied()).flatten());
        if let Some(n) = next { let _ = sway::command(&format!("[con_id={n}] fullscreen enable")).await; }
    }

    async fn workspace_focused(&self, name: &str) {
        let id = name.strip_prefix("app:").unwrap_or("").to_owned();
        let (before, keymap) = {
            let mut i = self.lock();
            if i.foreground == id { return; }
            let keymap = i.apps.get(&id).map(|m| m.keymap.clone()).unwrap_or_else(|| "native".into());
            (std::mem::replace(&mut i.foreground, id.clone()), keymap)
        };
        self.emit("ForegroundChanged", &(&id,)).await;
        let changed: HashMap<&str, zvariant::Value> = HashMap::from([("Foreground", id.as_str().into())]);
        let _ = self.conn.emit_signal(None::<&str>, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged", &(IFACE, changed, Vec::<&str>::new())).await;
        self.set_keymap(&keymap).await;
        if !before.is_empty() { self.background(&before).await; }
    }

    async fn set_keymap(&self, name: &str) {
        let Some(system) = &self.system else { return };
        let body = (name,);
        let call = system.call_method(Some("org.tvos.Input1"), "/org/tvos/Input1", Some("org.tvos.Input1"), "SetKeymap", &body);
        if let Ok(Err(e)) = tokio::time::timeout(Duration::from_secs(2), call).await { eprintln!("keymap: {e}"); }
    }

    /// Video sites stop completely in the background: no sound, no CPU use, and they resume at once. Music plays on.
    async fn background(&self, id: &str) {
        {
            let mut i = self.lock();
            if !i.apps.get(id).is_some_and(|m| m.kind == Kind::Web && m.category != "music") { return; }
            let Some(r) = i.running.get_mut(id) else { return };
            if r.frozen || r.closing || r.state != "running" { return; }
            r.frozen = true;
        }
        if let Err(e) = self.units.freeze(id).await {
            eprintln!("freeze {id}: {e}");
            if let Some(r) = self.lock().running.get_mut(id) { r.frozen = false; }
        } else if self.lock().foreground == id { self.thaw(id).await; } // reopened meanwhile
    }
    async fn thaw(&self, id: &str) {
        let was = self.lock().running.get_mut(id).is_some_and(|r| std::mem::take(&mut r.frozen));
        if was { if let Err(e) = self.units.thaw(id).await { eprintln!("thaw {id}: {e}"); } }
    }

    async fn show_home(&self) -> anyhow::Result<()> {
        self.lock().wanted.clear();
        sway::command("workspace --no-auto-back-and-forth home").await
    }

    // ---- Start and stop ----

    async fn free_memory(&self, keep: &str) {
        let most = if memory("MemTotal:") <= SMALL_PC { 1 } else { 3 };
        loop {
            let others = self.lock().running.iter().filter(|(id, r)| *id != keep && !r.closing).count();
            if others <= most && memory("MemAvailable:") >= LOW_MEMORY { return; }
            let oldest = { let i = self.lock(); i.running.iter().filter(|(id, r)| *id != keep && !r.closing && !i.opener(id)).min_by_key(|(_, r)| r.used).map(|(id, _)| id.clone()) };
            let Some(id) = oldest else { return };
            eprintln!("closing {id} to free memory");
            if self.stop_and_wait(&id).await.is_err() { return; }
        }
    }

    async fn stop(&self, id: &str) -> Result<()> {
        {
            let mut i = self.lock();
            let Some(r) = i.running.get_mut(id) else { return Ok(()) };
            r.closing = true;
            r.frozen = false;
        }
        self.units.stop(id).await.map_err(failed)
    }
    async fn stop_and_wait(&self, id: &str) -> Result<()> {
        self.stop(id).await?;
        for _ in 0..200 {
            if !self.lock().running.contains_key(id) { return Ok(()); }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        Err(Error::Failed(format!("{id} did not close")))
    }
    async fn stop_all(&self) {
        let ids: Vec<String> = self.lock().running.keys().cloned().collect();
        futures_util::future::join_all(ids.iter().map(|id| self.stop_and_wait(id))).await;
    }

    async fn exited(&self, id: &str, failure: bool) {
        let flatpak = self.lock().apps.get(id).filter(|m| m.kind == Kind::Flatpak).map(|m| m.flatpak_ref.clone());
        if let Some(r) = flatpak { install::flatpak_kill(&r).await; } // whatever outlived the unit
        let reason = if failure { self.units.failure(id).await } else { String::new() };
        let (known, front) = {
            let mut i = self.lock();
            let known = i.running.remove(id);
            let front = i.foreground == id || i.wanted == id;
            if front { i.wanted.clear(); }
            if known.as_ref().is_some_and(|r| failure && !r.closing) { i.crashed.insert(id.into()); }
            (known, front)
        };
        let Some(r) = known else { return };
        if front {
            // An app opened from another one, such as the player from the library, returns there.
            let back = !failure && !r.closing && self.lock().running.get(&r.from).is_some_and(|f| f.state == "running" && !f.closing);
            if back { self.lock().wanted = r.from.clone(); self.thaw(&r.from).await; }
            let shown = if back { sway::command(&workspace(&r.from)).await } else { self.show_home().await };
            if let Err(e) = shown { eprintln!("{e:#}"); }
        }
        if failure && !r.closing { self.state_changed(id, "crashed", &reason).await; } else { self.state_changed(id, "stopped", "").await; }
    }

    fn command_line(&self, m: &Manifest, url: &str, options: &str, profile: &str) -> anyhow::Result<(Vec<String>, Vec<String>)> {
        let wayland = sway::wayland_socket()?;
        let data = profiles_dir().join(profile).join("apps").join(&m.id);
        let mut env = vec![
            format!("WAYLAND_DISPLAY={}", wayland.file_name().unwrap_or_default().to_string_lossy()),
            "XDG_SESSION_TYPE=wayland".into(), "XDG_CURRENT_DESKTOP=sway".into(),
        ];
        // Some apps, Plex among them, still need X11, which sway provides through Xwayland.
        if let Some(d) = sway::x11_display() { env.push(format!("DISPLAY={d}")); }
        let argv = match m.kind {
            Kind::Native => {
                env.push("QT_QPA_PLATFORM=wayland".into());
                m.exec.iter().cloned().chain(["--options".into(), options.into()]).collect()
            }
            Kind::Web => {
                std::fs::create_dir_all(&data)?;
                sandbox::web(&sandbox::WebApp {
                    id: &m.id, url, user_agent: &m.user_agent, data: &data, runtimes: &install::runtimes(), runtime_dir: &sway::runtime_dir(),
                    wayland: &wayland, libexec: &install::libexec(), lang: &std::env::var("LANG").unwrap_or_else(|_| "en_CA.UTF-8".into()),
                })
            }
            Kind::Flatpak => {
                // A home of its own keeps each profile's sign-in apart.
                std::fs::create_dir_all(&data)?;
                env.push(format!("HOME={}", data.display()));
                env.push(format!("FLATPAK_USER_DIR={}", install::flatpak_dir().display()));
                vec!["/usr/bin/flatpak".into(), "run".into(), "--user".into(), "--die-with-parent".into(), m.flatpak_ref.clone()]
            }
            Kind::Runtime => anyhow::bail!("not an app"),
        };
        Ok((argv, env))
    }

    async fn launch(&self, id: &str, options: &str) -> Result<()> {
        let parsed: Value = serde_json::from_str(options).map_err(|e| Error::InvalidArgument(e.to_string()))?;
        let given = parsed.as_object().ok_or_else(|| Error::InvalidArgument("options must be a JSON object".into()))?;
        self.refresh_profile().await;
        let (m, profile, running) = {
            let i = self.lock();
            let m = i.app(id)?;
            if !i.permitted(&m) { return Err(Error::Denied(format!("{} is not allowed for this profile", m.name))); }
            if m.kind == Kind::Runtime { return Err(Error::NotSupported(format!("{} is not opened by itself", m.name))); }
            if !i.installed(&m) { return Err(Error::NotFound(format!("{} is not installed", m.name))); }
            if m.kind == Kind::Web && install::chrome_version().is_none() { return Err(Error::NotSupported(format!("{} needs Google Chrome, which is not installed yet", m.name))); }
            (m, i.profile.clone(), i.running.get(id).map(|r| (r.state, r.closing)))
        };
        let link = match given.get("url") {
            Some(u) if m.kind == Kind::Web => {
                let u = u.as_str().filter(|u| m.owns_url(u)).ok_or_else(|| Error::InvalidArgument(format!("this address does not belong to {}", m.name)))?;
                Some(u.to_owned())
            }
            _ => None,
        };
        match running {
            // A sandboxed browser cannot be handed another address, so it starts again there.
            Some(_) if link.is_some() => self.stop_and_wait(id).await?,
            Some((_, true)) => self.stop_and_wait(id).await?,
            Some((state, false)) => {
                self.touch(id, &profile);
                self.thaw(id).await;
                if state == "running" { sway::command(&workspace(id)).await.map_err(failed)?; }
                if !given.is_empty() { self.emit("OptionsReceived", &(id, options)).await; }
                return Ok(());
            }
            None => {}
        }
        self.free_memory(id).await;
        let (argv, env) = self.command_line(&m, link.as_deref().unwrap_or(&m.url), options, &profile).map_err(failed)?;
        let serial = {
            let mut i = self.lock();
            if i.running.contains_key(id) { return Ok(()); } // launched twice at the same moment
            i.serial += 1;
            i.crashed.remove(id);
            let serial = i.serial;
            let from = i.foreground.clone();
            i.running.insert(id.into(), Running { state: "starting", windows: BTreeSet::new(), closing: false, frozen: false, active: false, serial, used: Instant::now(), from });
            serial
        };
        self.touch(id, &profile);
        self.state_changed(id, "starting", "").await;
        let quit = install::libexec().join("app-stop").to_string_lossy().into_owned();
        let stop = match m.kind { Kind::Web => vec![quit], Kind::Flatpak => vec![quit, m.flatpak_ref.clone()], _ => vec![] };
        if let Err(e) = self.units.start(id, &m.name, &argv, &env, &stop).await {
            self.lock().running.remove(id);
            self.state_changed(id, "crashed", "could not start").await;
            return Err(failed(e));
        }
        let (me, id) = (self.clone(), id.to_owned());
        tokio::spawn(async move {
            tokio::time::sleep(open_timeout()).await;
            let stuck = me.lock().running.get(&id).is_some_and(|r| r.serial == serial && r.state == "starting" && !r.closing);
            if stuck {
                let _ = me.stop_and_wait(&id).await;
                me.lock().crashed.insert(id.clone());
                me.state_changed(&id, "crashed", "it did not open in time").await;
            }
        });
        Ok(())
    }

    fn touch(&self, id: &str, profile: &str) {
        {
            let mut i = self.lock();
            i.wanted = id.into();
            if let Some(r) = i.running.get_mut(id) { r.used = Instant::now(); }
            i.saved.opened.entry(profile.into()).or_default().insert(id.into(), now());
        }
        self.save();
    }

    // ---- Install, update, uninstall ----

    /// Runs one job per app in the background and reports how it went.
    fn job<F, Fut>(&self, id: &str, start: &str, work: F) -> Result<()>
    where F: FnOnce(Apps, Manifest) -> Fut + Send + 'static, Fut: std::future::Future<Output = anyhow::Result<&'static str>> + Send {
        let m = self.lock().app(id)?;
        if !self.lock().jobs.insert(id.into()) { return Err(Error::Failed(format!("{} is busy", m.name))); }
        let (me, start) = (self.clone(), start.to_owned());
        tokio::spawn(async move {
            me.emit("InstallProgress", &(&m.id, 0, start)).await;
            let id = m.id.clone();
            let result = work(me.clone(), m).await;
            me.lock().jobs.remove(&id);
            match result {
                Ok(done) => {
                    me.lock().updates.remove(&id);
                    me.emit("InstallProgress", &(&id, 100, done)).await;
                }
                Err(e) => {
                    eprintln!("{id}: {e:#}");
                    me.emit("InstallProgress", &(&id, -1, format!("{e:#}"))).await;
                }
            }
            me.emit("AppsChanged", &()).await;
        });
        Ok(())
    }

    /// Progress callback that turns into InstallProgress signals, in order.
    fn reporter(&self, id: &str) -> impl FnMut(i32, String) + Send {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<(i32, String)>();
        let (me, id) = (self.clone(), id.to_owned());
        tokio::spawn(async move { while let Some((n, text)) = rx.recv().await { if me.lock().jobs.contains(&id) { me.emit("InstallProgress", &(&id, n, text)).await; } } });
        move |n, text| { let _ = tx.send((n.clamp(0, 99), text)); }
    }

    async fn refresh_flatpaks(&self) {
        let list = install::flatpak_installed().await.into_iter().collect();
        self.lock().flatpaks = list;
    }

    fn start_install(&self, id: &str) -> Result<()> {
        let m = self.lock().app(id)?;
        if m.kind == Kind::Native && !m.removable { return Err(Error::NotSupported(format!("{} is part of the system", m.name))); }
        self.job(id, "Starting", |me, m| async move {
            match m.kind {
                // A native app stays in the system when it is removed, and only has to come back into view.
                Kind::Web | Kind::Native => {
                    let mut i = me.lock();
                    i.saved.removed.remove(&m.id);
                    if !m.preinstalled { i.saved.installed.insert(m.id.clone()); }
                    drop(i);
                    me.save();
                }
                Kind::Flatpak => {
                    install::flatpak_install(&m.flatpak_ref, me.reporter(&m.id)).await?;
                    me.refresh_flatpaks().await;
                }
                _ => install::chrome(me.reporter(&m.id)).await?,
            }
            Ok("Installed")
        })
    }

    fn start_update(&self, id: &str) -> Result<()> {
        let m = self.lock().app(id)?;
        if !self.lock().installed(&m) { return Err(Error::NotFound(format!("{} is not installed", m.name))); }
        self.job(id, "Checking for updates", |me, m| async move {
            match m.kind {
                Kind::Flatpak => install::flatpak_update(&m.flatpak_ref, me.reporter(&m.id)).await?,
                Kind::Runtime => install::chrome(me.reporter(&m.id)).await?,
                _ => {} // Web apps are always current, and native ones update with the system.
            }
            Ok("Up to date")
        })
    }

    fn start_uninstall(&self, id: &str) -> Result<()> {
        let m = self.lock().app(id)?;
        if !m.removable { return Err(Error::NotSupported(format!("{} cannot be removed", m.name))); }
        self.job(id, "Removing", |me, m| async move {
            if m.kind == Kind::Runtime {
                let web: Vec<String> = { let i = me.lock(); i.running.keys().filter(|id| i.apps.get(*id).is_some_and(|m| m.kind == Kind::Web)).cloned().collect() };
                for id in web { me.stop_and_wait(&id).await?; }
                for e in std::fs::read_dir(install::runtimes())?.flatten() {
                    let p = e.path();
                    if p.is_symlink() { std::fs::remove_file(p)?; } else if p.is_dir() { std::fs::remove_dir_all(p)?; }
                }
                return Ok("Removed");
            }
            me.stop_and_wait(&m.id).await?;
            if !m.companion.is_empty() {
                me.stop_and_wait(&m.companion).await?;
                install::remove_data(&profiles_dir(), &m.companion)?; // the sign-in
            }
            if m.kind == Kind::Flatpak {
                install::flatpak_remove(&m.flatpak_ref).await?;
                me.refresh_flatpaks().await;
            }
            install::remove_data(&profiles_dir(), &m.id)?;
            {
                let mut i = me.lock();
                i.saved.installed.remove(&m.id);
                if m.preinstalled { i.saved.removed.insert(m.id.clone()); }
                for o in i.saved.opened.values_mut() { o.remove(&m.id); }
                i.crashed.remove(&m.id);
            }
            me.save();
            Ok("Removed")
        })
    }

    async fn check_updates(&self) {
        let refs = install::flatpak_updates().await;
        let chrome = match install::chrome_version() { Some(v) => install::chrome_offered().await.is_some_and(|o| o != v), None => false };
        let changed = {
            let mut i = self.lock();
            let new: BTreeSet<String> = i.apps.values().filter(|m| (m.kind == Kind::Runtime && chrome) || (m.kind == Kind::Flatpak && refs.contains(&m.flatpak_ref))).map(|m| m.id.clone()).collect();
            let changed = new != i.updates;
            i.updates = new;
            changed
        };
        if changed { self.emit("AppsChanged", &()).await; }
    }

    async fn automatic_updates(&self) -> bool {
        let r = self.conn.call_method(Some("org.tvos.Settings1"), "/org/tvos/Settings1", Some("org.tvos.Settings1"), "Get", &("updates.automatic",)).await;
        r.ok().and_then(|m| m.body().deserialize::<String>().ok()).is_none_or(|v| v != "false")
    }

    /// Gets missing logos, retrying more and more slowly while the TV is offline.
    async fn fetch_logos(&self) {
        let mut wait = 10;
        loop {
            let missing: Vec<Manifest> = self.lock().apps.values().filter(|m| m.logo.is_some() && logos::path(m).is_none()).cloned().collect();
            if missing.is_empty() { return; }
            let mut got = false;
            for m in missing {
                match logos::fetch(&m).await { Ok(()) => got = true, Err(e) => eprintln!("logo of {}: {e:#}", m.id) }
            }
            if got { self.emit("AppsChanged", &()).await; }
            tokio::time::sleep(Duration::from_secs(wait)).await;
            wait = (wait * 2).min(6 * 3600);
        }
    }

    // ---- Background work ----

    pub fn spawn_tasks(&self) {
        let me = self.clone();
        tokio::spawn(async move {
            loop {
                if let Err(e) = me.watch_windows().await { eprintln!("sway: {e:#}"); }
                tokio::time::sleep(Duration::from_secs(1)).await;
            }
        });
        let me = self.clone();
        tokio::spawn(async move {
            match me.units.changes().await {
                Ok(s) => {
                    let mut s = std::pin::pin!(s);
                    while let Some((id, state)) = s.next().await {
                        // A new unit reports "inactive" once before it starts; that is not an exit.
                        let was_active = me.lock().running.get_mut(&id).is_some_and(|r| {
                            let before = r.active;
                            r.active |= state != "inactive";
                            before
                        });
                        if state == "failed" || (state == "inactive" && was_active) { me.exited(&id, state == "failed").await; }
                    }
                }
                Err(e) => eprintln!("systemd: {e:#}"),
            }
            // Without this stream appd is blind; systemd restarts it.
            std::process::exit(1);
        });
        let me = self.clone();
        tokio::spawn(async move { if let Err(e) = me.watch_profiles().await { eprintln!("profiles: {e:#}"); } });
        let me = self.clone();
        tokio::spawn(async move { if let Err(e) = me.watch_power_off().await { eprintln!("power-off: {e:#}"); } });
        let me = self.clone();
        tokio::spawn(async move { me.fetch_logos().await });
        let me = self.clone();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(300)).await;
            loop {
                me.check_updates().await;
                if me.automatic_updates().await && me.lock().foreground.is_empty() {
                    let ids: Vec<String> = me.lock().updates.iter().cloned().collect();
                    for id in ids { let _ = me.start_update(&id); }
                }
                tokio::time::sleep(Duration::from_secs(6 * 3600)).await;
            }
        });
    }

    /// Asks logind to wait at power-off and restart until the apps have quit properly, so that they save sign-ins.
    /// Leaving it to systemd would not do: it cannot stop frozen apps, and the compositor goes at the same time.
    async fn watch_power_off(&self) -> anyhow::Result<()> {
        let Some(conn) = &self.system else { return Ok(()) };
        let login = Proxy::new(conn, "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager").await?;
        let mut signals = login.receive_signal("PrepareForShutdown").await?;
        loop {
            let lock: zvariant::OwnedFd = login.call("Inhibit", &("shutdown", "TV apps", "Closing apps", "delay")).await?;
            while !signals.next().await.ok_or_else(|| anyhow::anyhow!("system bus lost"))?.body().deserialize::<bool>()? {}
            self.stop_all().await;
            drop(lock);
            // Still here after a while: the power-off was called off.
            tokio::time::sleep(Duration::from_secs(60)).await;
        }
    }

    async fn watch_windows(&self) -> anyhow::Result<()> {
        let mut ipc = sway::Ipc::connect().await?;
        ipc.subscribe().await?;
        for (con, pid) in sway::windows().await? { self.place(con, pid).await; }
        self.workspace_focused(&sway::focused_workspace().await?).await;
        loop {
            let (kind, e) = ipc.receive().await?;
            match (kind & 0x7fff_ffff, e["change"].as_str().unwrap_or("")) {
                (3, "new") => {
                    let c = &e["container"];
                    if let (Some(id), Some(pid)) = (c["id"].as_i64(), c["pid"].as_u64()) { self.place(id, pid as u32).await; }
                }
                (3, "close") => if let Some(id) = e["container"]["id"].as_i64() { self.window_closed(id).await; },
                (0, "focus") => if let Some(name) = e["current"]["name"].as_str() { self.workspace_focused(name).await; },
                _ => {}
            }
        }
    }

    async fn watch_profiles(&self) -> anyhow::Result<()> {
        let p = Proxy::new(&self.conn, "org.tvos.Profiles1", "/org/tvos/Profiles1", "org.tvos.Profiles1").await?;
        let mut signals = p.receive_all_signals().await?;
        self.refresh_profile().await;
        while let Some(m) = signals.next().await {
            let before = self.lock().profile.clone();
            self.refresh_profile().await;
            if m.header().member().is_some_and(|n| n == "ActiveChanged") && self.lock().profile != before {
                // The next person must not land in somebody else's signed-in apps.
                let _ = self.show_home().await;
                self.stop_all().await;
            }
            self.emit("AppsChanged", &()).await;
        }
        Ok(())
    }
}

#[zbus::interface(name = "org.tvos.Apps1")]
impl Apps {
    #[zbus(name = "List")]
    async fn m_list(&self) -> Result<String> {
        let i = self.lock();
        Ok(Value::Array(i.apps.values().map(|m| i.json(m)).collect()).to_string())
    }
    #[zbus(name = "Get")]
    async fn m_get(&self, id: &str) -> Result<String> {
        let i = self.lock();
        Ok(i.json(&i.app(id)?).to_string())
    }
    #[zbus(name = "Launch")]
    async fn m_launch(&self, id: &str, options: &str) -> Result<()> { self.launch(id, if options.is_empty() { "{}" } else { options }).await }
    #[zbus(name = "Close")]
    async fn m_close(&self, id: &str) -> Result<()> {
        self.lock().app(id)?;
        self.stop(id).await
    }
    #[zbus(name = "GoHome")]
    async fn m_go_home(&self) -> Result<()> { self.show_home().await.map_err(failed) }
    #[zbus(name = "Install")]
    async fn m_install(&self, id: &str) -> Result<()> { self.start_install(id) }
    #[zbus(name = "Uninstall")]
    async fn m_uninstall(&self, id: &str) -> Result<()> { self.start_uninstall(id) }
    #[zbus(name = "Update")]
    async fn m_update(&self, id: &str) -> Result<()> {
        if !id.is_empty() { return self.start_update(id); }
        let ids: Vec<String> = { let i = self.lock(); i.apps.values().filter(|m| matches!(m.kind, Kind::Flatpak | Kind::Runtime) && i.installed(m)).map(|m| m.id.clone()).collect() };
        for id in ids { let _ = self.start_update(&id); }
        Ok(())
    }
    #[zbus(name = "Search")]
    async fn m_search(&self, query: &str, limit: u32) -> Result<String> {
        let q = query.trim().to_lowercase();
        if q.is_empty() { return Ok("[]".into()); }
        let i = self.lock();
        let mut hits: Vec<(f64, Value)> = vec![];
        for m in i.apps.values().filter(|m| !m.hidden && m.kind != Kind::Runtime && i.permitted(m)) {
            let installed = i.installed(m);
            let item = |id: String, title: String, subtitle: &str, score: f64, options: Value| {
                let mut v = json!({"provider": "apps", "id": id, "title": title, "subtitle": subtitle, "score": score, "action": {"app": m.id, "options": options}});
                if let Some(p) = m.icon_path() { v["image"] = format!("file://{p}").into(); }
                (score, v)
            };
            if let Some(s) = score(m, &q) {
                hits.push(item(m.id.clone(), m.name.clone(), if installed { "App" } else { "Not installed" }, s, json!({})));
            } else if installed && !m.search_url.is_empty() {
                let url = m.search_url.replace("{query}", &percent_encode(query.trim()));
                hits.push(item(format!("{}:search", m.id), format!("Search {} for \u{201c}{}\u{201d}", m.name, query.trim()), "Opens the app", 0.2, json!({"url": url})));
            }
        }
        hits.sort_by(|a, b| b.0.total_cmp(&a.0));
        Ok(Value::Array(hits.into_iter().take(limit as usize).map(|h| h.1).collect()).to_string())
    }
    #[zbus(property, name = "Foreground")]
    async fn p_foreground(&self) -> String { self.lock().foreground.clone() }

    #[zbus(signal, name = "AppsChanged")]
    async fn s_apps_changed(e: &zbus::object_server::SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal, name = "StateChanged")]
    async fn s_state_changed(e: &zbus::object_server::SignalEmitter<'_>, id: &str, state: &str, detail: &str) -> zbus::Result<()>;
    #[zbus(signal, name = "ForegroundChanged")]
    async fn s_foreground_changed(e: &zbus::object_server::SignalEmitter<'_>, id: &str) -> zbus::Result<()>;
    #[zbus(signal, name = "InstallProgress")]
    async fn s_install_progress(e: &zbus::object_server::SignalEmitter<'_>, id: &str, percent: i32, message: &str) -> zbus::Result<()>;
    #[zbus(signal, name = "OptionsReceived")]
    async fn s_options_received(e: &zbus::object_server::SignalEmitter<'_>, id: &str, options: &str) -> zbus::Result<()>;
}

pub async fn serve() -> anyhow::Result<()> {
    let conn = Connection::session().await?;
    let apps = Apps::new(conn.clone()).await?;
    conn.object_server().at(PATH, apps.clone()).await?;
    conn.request_name(IFACE).await?;
    apps.spawn_tasks();
    std::future::pending().await
}
