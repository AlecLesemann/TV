//! tvos-mediad: the media library, sources and history. Interface: interfaces/dbus/org.tvos.Media1.xml.
mod caps;
mod db;
mod discover;
mod names;
mod remote;
mod scan;
mod usb;

use common::{failed, state_dir, Error, Result};
use db::{now, Db, Item, Page, Source};
use futures_util::StreamExt;
use remote::{text, Client, Playback, Remote};
use serde_json::{json, Value};
use std::{collections::{BTreeMap, HashMap, HashSet}, path::{Path, PathBuf}, sync::{atomic::{AtomicI64, AtomicU64, Ordering::Relaxed}, Arc, Mutex, OnceLock}, time::Duration};
use tokio::sync::{Notify, OnceCell, RwLock};
use zbus::{interface, zvariant::DynamicType, Connection};

const PATH: &str = "/org/tvos/Media1";
const IFACE: &str = "org.tvos.Media1";
/// What a saved copy of the settings is called on a USB drive.
const SETTINGS_FILE: &str = "SmartTV settings.json";
/// Videos shorter than this always start at the beginning.
const RESUME_MIN_DURATION: i64 = 3 * 60_000;
const RESUME_MIN_POSITION: i64 = 20_000;

#[derive(Clone, Default, Debug)]
struct Profile { id: String, kids: bool, max_age: Option<u32> }

impl Profile {
    /// Parental controls. Films and shows without a known rating are hidden from children; home videos are not.
    fn allows(&self, i: &Item) -> bool {
        let Some(max) = self.max_age else { return true };
        if self.kids && matches!(i.id.as_str(), "cat:movies" | "cat:shows") { return false; }
        match names::rating_age(&i.rating) { Some(a) => a <= max, None => !(self.kids && matches!(i.kind.as_str(), "movie" | "episode" | "show" | "season")) }
    }
}

pub struct Ctx {
    db: Mutex<Db>,
    client: Client,
    caps: OnceCell<caps::Caps>,
    bus: OnceLock<Connection>,
    profile: RwLock<Profile>,
    /// Where the files of connected local, USB and network sources are.
    mounts: RwLock<BTreeMap<String, PathBuf>>,
    remotes: RwLock<BTreeMap<String, remote::Shared>>,
    ejected: Mutex<HashSet<String>>,
    scanning: Mutex<HashSet<String>>,
    /// Resume lists of the media servers.
    resume: Mutex<HashMap<String, Vec<Item>>>,
    current: Mutex<Option<Item>>,
    bad_pictures: Mutex<HashSet<String>>,
    /// Background work waits until then, so that it never disturbs playback.
    playing_until: AtomicI64,
    links: AtomicU64,
    reconnect: Notify,
    thumbs: PathBuf,
}
type C = Arc<Ctx>;

fn split_remote(id: &str) -> Option<(&str, &str)> { id.strip_prefix("r:").and_then(|r| r.split_once(':')) }

impl Ctx {
    fn db(&self) -> std::sync::MutexGuard<'_, Db> { self.db.lock().unwrap() }
    async fn emit<B: serde::Serialize + DynamicType>(&self, signal: &str, body: &B) {
        if let Some(b) = self.bus.get() { if let Err(e) = b.emit_signal(None::<&str>, PATH, IFACE, signal, body).await { eprintln!("signal {signal}: {e}"); } }
    }
    async fn online(&self) -> Vec<String> { self.mounts.read().await.keys().cloned().chain(self.remotes.read().await.keys().cloned()).collect() }
    async fn caps(&self) -> &caps::Caps { self.caps.get_or_init(caps::Caps::detect).await }
    async fn remote(&self, source: &str) -> Result<remote::Shared> { self.remotes.read().await.get(source).cloned().ok_or_else(|| Error::Failed("The server is not connected.".into())) }

    // ---- sources ----

    async fn set_mount(&self, source: &str, path: Option<PathBuf>) {
        let mut m = self.mounts.write().await;
        let changed = match path { Some(p) => m.insert(source.into(), p.clone()).as_ref() != Some(&p), None => m.remove(source).is_some() };
        drop(m);
        if changed { self.emit("SourcesChanged", &()).await; self.emit("LibraryChanged", &(source,)).await; }
    }
    async fn usb_present(self: &Arc<Self>, source: &str, name: &str, path: PathBuf) {
        if self.mounts.read().await.get(source) == Some(&path) { return; }
        if let Err(e) = self.db().put_source(&Source { id: source.into(), kind: "usb".into(), name: name.into(), config: json!({}) }) { eprintln!("usb: {e}"); return; }
        self.set_mount(source, Some(path)).await;
        self.start_scan(source);
    }
    async fn usb_gone(&self, present: &[String]) {
        let gone: Vec<String> = self.mounts.read().await.keys().filter(|s| s.starts_with("usb-") && !present.contains(s)).cloned().collect();
        for s in gone { self.set_mount(&s, None).await; }
    }

    async fn connect(self: &Arc<Self>, s: &Source) -> Result<()> {
        if matches!(s.kind.as_str(), "smb" | "nfs") {
            let bus = Connection::system().await.map_err(failed)?;
            let c = |k: &str| text(&s.config, k);
            let r = bus.call_method(Some("org.tvos.Mount1"), "/org/tvos/Mount1", Some("org.tvos.Mount1"), "Mount", &(s.id.as_str(), s.kind.as_str(), c("address"), c("share"), c("user"), c("password"), c("domain"))).await;
            let path: String = match r {
                Ok(m) => m.body().deserialize().map_err(failed)?,
                Err(zbus::Error::MethodError(n, d, _)) => { let d = d.unwrap_or_default(); return Err(match n.as_str() { "org.tvos.Error.Denied" => Error::Denied(d), "org.tvos.Error.NotFound" => Error::NotFound(d), _ => Error::Failed(d) }); }
                Err(e) => return Err(failed(e)),
            };
            self.set_mount(&s.id, Some(path.into())).await;
            self.start_scan(&s.id);
        } else {
            let r = Remote::connect(&s.id, &s.kind, &s.config, &self.client).await.map_err(|e| {
                let denied = e.downcast_ref::<reqwest::Error>().and_then(|e| e.status()).is_some_and(|s| s.as_u16() == 401 || s.as_u16() == 403);
                if denied { Error::Denied("Sign in to the server again.".into()) } else { Error::Failed("The server could not be reached.".into()) }
            })?;
            self.remotes.write().await.insert(s.id.clone(), Arc::new(r));
            self.emit("SourcesChanged", &()).await;
            self.refresh_resume(&s.id).await;
            self.emit("LibraryChanged", &(s.id.as_str(),)).await;
        }
        Ok(())
    }
    /// Saves a source once it has been reached, and returns its id.
    async fn add(self: &Arc<Self>, kind: &str, key: &str, name: &str, mut config: Value) -> Result<String> {
        let id = format!("{kind}-{}", names::hash(key));
        config["profile"] = self.profile.read().await.id.clone().into();
        let s = Source { id: id.clone(), kind: kind.into(), name: if name.is_empty() { key.into() } else { name.into() }, config };
        self.connect(&s).await?;
        self.db().put_source(&s).map_err(failed)?;
        self.emit("SourcesChanged", &()).await;
        Ok(id)
    }
    async fn drop_source(&self, id: &str) {
        self.remotes.write().await.remove(id);
        self.resume.lock().unwrap().remove(id);
        self.set_mount(id, None).await;
        if id.starts_with("smb-") || id.starts_with("nfs-") {
            if let Ok(b) = Connection::system().await { let _ = b.call_method(Some("org.tvos.Mount1"), "/org/tvos/Mount1", Some("org.tvos.Mount1"), "Unmount", &(id,)).await; }
        }
    }
    /// Keeps servers and shares connected.
    async fn keep_connected(self: Arc<Self>) {
        let (mut failures, mut round) = (HashMap::<String, u32>::new(), 0u64);
        loop {
            let sources = self.db().sources().unwrap_or_default();
            for s in sources.iter().filter(|s| !matches!(s.kind.as_str(), "local" | "usb")) {
                let mount = self.mounts.read().await.get(&s.id).cloned();
                let remote = self.remotes.read().await.get(&s.id).cloned();
                let n = failures.entry(s.id.clone()).or_default();
                let ok = match (mount, remote) {
                    (Some(p), _) => share_answers(p).await,
                    (_, Some(r)) => { let a = r.alive().await; if a && round % 5 == 0 { self.refresh_resume(&s.id).await; } a }
                    _ => {
                        // Retry often at first (the network comes up after boot), then every few minutes.
                        if *n > 5 && !(round + 1).is_multiple_of(5) { continue; }
                        match self.connect(s).await { Ok(()) => { *n = 0; continue } Err(e) => { if *n == 0 { eprintln!("{}: {e}", s.name); } *n += 1; continue } }
                    }
                };
                if ok { *n = 0; continue; }
                *n += 1;
                if *n >= 2 { eprintln!("{}: connection lost", s.name); *n = 0; self.drop_source(&s.id).await; self.emit("SourcesChanged", &()).await; }
            }
            round += 1;
            if round.is_multiple_of(60) {
                self.bad_pictures.lock().unwrap().clear();
                for id in self.mounts.read().await.keys().filter(|i| !i.starts_with("usb-")) { self.start_scan(id); }
            }
            let wait = if failures.values().any(|n| (1..=5).contains(n)) { 10 } else { 60 };
            tokio::select! { _ = tokio::time::sleep(Duration::from_secs(wait)) => {} _ = self.reconnect.notified() => {} }
        }
    }

    // ---- scanning ----

    fn start_scan(self: &Arc<Self>, source: &str) {
        if !self.scanning.lock().unwrap().insert(source.into()) { return; }
        let (c, s) = (self.clone(), source.to_string());
        tokio::spawn(async move {
            if let Err(e) = c.scan(&s).await { eprintln!("scan {s}: {e}"); }
            c.scanning.lock().unwrap().remove(&s);
        });
    }
    async fn scan(self: &Arc<Self>, source: &str) -> anyhow::Result<()> {
        let Some(root) = self.mounts.read().await.get(source).cloned() else { return Ok(()) };
        let r = root.clone();
        let files = tokio::task::spawn_blocking(move || scan::walk(&r)).await??;
        // The drive may have been pulled out while it was being read.
        anyhow::ensure!(self.mounts.read().await.get(source) == Some(&root), "disconnected");
        let (changed, removed) = self.db().sync(source, &files)?;
        if changed + removed > 0 { self.emit("LibraryChanged", &(source,)).await; }
        let todo = self.db().unprobed(source)?;
        let total = todo.len() as u32;
        self.emit("ScanProgress", &(source, 0u32, total)).await;
        let mut jobs = futures_util::stream::iter(todo.into_iter().map(|(id, path, kind, poster)| {
            let (c, root, source) = (self.clone(), root.clone(), source.to_string());
            async move {
                while c.playing_until.load(Relaxed) > now() { tokio::time::sleep(Duration::from_secs(5)).await; }
                if c.mounts.read().await.get(&source) != Some(&root) { return false; }
                let full = root.join(&path);
                let p = scan::probe(&full, &kind, &c.thumbs.join(format!("{}.jpg", &id[2..])), !poster.is_empty()).await;
                // A file that failed because its drive disappeared must be tried again later.
                if !full.exists() { return false; }
                if let Err(e) = c.db().set_probe(&id, &p) { eprintln!("{path}: {e}"); }
                true
            }
        })).buffer_unordered(2);
        let (mut done, mut told) = (0u32, std::time::Instant::now());
        while let Some(ok) = jobs.next().await {
            if !ok { continue; }
            done += 1;
            if told.elapsed() > Duration::from_secs(5) { told = std::time::Instant::now(); self.emit("ScanProgress", &(source, done, total)).await; self.emit("LibraryChanged", &(source,)).await; }
        }
        if total > 0 { self.emit("ScanProgress", &(source, total, total)).await; self.emit("LibraryChanged", &(source,)).await; }
        Ok(())
    }

    // ---- items ----

    /// Replaces picture paths on a server by local files. Pictures that take longer than a moment follow with LibraryChanged.
    async fn pictures(self: &Arc<Self>, r: &remote::Shared, items: &mut [Item], backdrops: bool) {
        let mut jobs = vec![];
        for i in items.iter_mut() {
            for (wide, slot) in [(false, &mut i.poster), (true, &mut i.backdrop)] {
                let path = std::mem::take(slot);
                if path.is_empty() || wide && !backdrops { continue; }
                let file = self.thumbs.join(format!("r-{}.jpg", names::hash(&format!("{}{wide}{path}", r.source))));
                if let Ok(m) = file.metadata() {
                    if m.modified().ok().and_then(|t| t.elapsed().ok()).is_some_and(|a| a > Duration::from_secs(7 * 86400)) { let _ = std::fs::File::open(&file).and_then(|f| f.set_modified(std::time::SystemTime::now())); }
                    *slot = db::file_url(file.to_string_lossy().into_owned());
                } else if !self.bad_pictures.lock().unwrap().contains(&path) { jobs.push((path, wide, file)); *slot = format!("pending:{}", jobs.len() - 1); }
            }
        }
        if jobs.is_empty() { return; }
        let files: Vec<PathBuf> = jobs.iter().map(|j| j.2.clone()).collect();
        let (c, r) = (self.clone(), r.clone());
        let mut all = tokio::spawn(async move {
            futures_util::stream::iter(jobs).for_each_concurrent(8, |(path, wide, file)| {
                let (c, r) = (&c, &r);
                async move {
                    let get = async { let b = r.picture(&path, wide).send().await?.error_for_status()?.bytes().await?; anyhow::ensure!(b.len() > 64 && b.len() < 16 << 20, "size"); let t = file.with_extension("part"); std::fs::write(&t, &b)?; std::fs::rename(t, &file)?; anyhow::Ok(()) };
                    if get.await.is_err() { c.bad_pictures.lock().unwrap().insert(path); }
                }
            }).await;
        });
        if tokio::time::timeout(Duration::from_millis(900), &mut all).await.is_err() {
            let (c, s) = (self.clone(), items.first().map(|i| i.source.clone()).unwrap_or_default());
            tokio::spawn(async move { let _ = all.await; c.emit("LibraryChanged", &(s,)).await; });
        }
        for i in items { for slot in [&mut i.poster, &mut i.backdrop] {
            if let Some(n) = slot.strip_prefix("pending:").and_then(|n| n.parse::<usize>().ok()) { *slot = if files[n].exists() { db::file_url(files[n].to_string_lossy().into_owned()) } else { String::new() }; }
        } }
    }
    /// The server account belongs to the profile that added it. Other profiles get their own positions.
    fn owns(&self, source: &str, profile: &str) -> bool {
        !source.starts_with("dlna-") && self.db().sources().is_ok_and(|s| s.iter().any(|s| s.id == source && text(&s.config, "profile") == profile))
    }
    fn personal(&self, items: &mut [Item], source: &str, profile: &str) {
        if self.owns(source, profile) { return; }
        let db = self.db();
        for i in items { (i.position_ms, i.last_played, i.watched) = db.position(profile, &i.id); }
    }
    async fn refresh_resume(&self, source: &str) {
        let Ok(r) = self.remote(source).await else { return };
        let Ok(v) = r.resume().await else { return };
        let old = self.resume.lock().unwrap().insert(source.into(), v.clone());
        if old.is_none_or(|o| o.iter().map(|i| (&i.id, i.position_ms)).ne(v.iter().map(|i| (&i.id, i.position_ms)))) { self.emit("HistoryChanged", &()).await; }
    }

    async fn item(self: &Arc<Self>, id: &str) -> Result<Item> {
        let p = self.profile.read().await.clone();
        let missing = || Error::NotFound(id.into());
        let i = if let Some((s, n)) = split_remote(id) {
            let r = self.remote(s).await?;
            let mut v = [r.get(n).await.map_err(failed)?];
            self.pictures(&r, &mut v, true).await;
            self.personal(&mut v, s, &p.id);
            v.into_iter().next().unwrap()
        } else if let Some(s) = id.strip_prefix("src:") {
            let s = self.db().sources().map_err(failed)?.into_iter().find(|x| x.id == s).ok_or_else(missing)?;
            Item { id: id.into(), kind: "folder".into(), title: s.name, source: s.id, ..Default::default() }
        } else {
            let on = self.online().await;
            let db = self.db();
            match if id.starts_with("f:") { db.get(&p.id, id) } else { db.container(&on, id) }.map_err(failed)? { Some(i) => i, None => return Err(missing()) }
        };
        if p.allows(&i) { Ok(i) } else { Err(Error::Denied("This title is not available in this profile.".into())) }
    }

    async fn page(self: &Arc<Self>, parent: &str, offset: u32, limit: u32) -> Result<Page> {
        let (p, on, limit) = (self.profile.read().await.clone(), self.online().await, limit.min(5000));
        let source = parent.strip_prefix("src:").filter(|s| !self.mounts.try_read().is_ok_and(|m| m.contains_key(*s)));
        let mut page = if parent.is_empty() {
            let mut v = self.db().categories(&on).map_err(failed)?;
            for s in self.db().sources().map_err(failed)? {
                if !on.contains(&s.id) || s.kind == "local" { continue; }
                v.push(Item { id: format!("src:{}", s.id), kind: "folder".into(), title: s.name, subtitle: kind_name(&s.kind).into(), source: s.id, ..Default::default() });
            }
            Page { total: v.len(), items: v.into_iter().skip(offset as usize).take(limit as usize).collect() }
        } else if let Some((s, n)) = split_remote(parent).or(source.filter(|s| on.iter().any(|o| o == s)).map(|s| (s, ""))) {
            let r = self.remote(s).await?;
            let mut g = r.browse(n, offset, limit).await.map_err(failed)?;
            self.pictures(&r, &mut g.items, false).await;
            self.personal(&mut g.items, s, &p.id);
            g
        } else { self.db().browse(&p.id, &on, parent, offset, limit).map_err(failed)?.ok_or_else(|| Error::NotFound(parent.into()))? };
        let n = page.items.len();
        page.items.retain(|i| p.allows(i));
        page.total -= (n - page.items.len()).min(page.total);
        Ok(page)
    }

    async fn continue_watching(&self, limit: usize) -> Result<Vec<Item>> {
        let (p, on) = (self.profile.read().await.clone(), self.online().await);
        let mut v = self.db().continue_watching(&p.id, &on, 100).map_err(failed)?;
        let servers: Vec<String> = self.remotes.read().await.keys().cloned().collect();
        for s in servers.into_iter().filter(|s| self.owns(s, &p.id)) {
            // The server's list is complete and includes what was watched on other devices.
            let Some(list) = self.resume.lock().unwrap().get(&s).cloned() else { continue };
            let mine: HashMap<String, i64> = v.iter().filter(|i| i.source == s).map(|i| (i.id.clone(), i.last_played)).collect();
            v.retain(|i| i.source != s);
            v.extend(list.into_iter().map(|mut i| { i.last_played = i.last_played.max(mine.get(&i.id).copied().unwrap_or(0)); i }));
        }
        v.retain(|i| p.allows(i));
        v.sort_by_key(|i| -i.last_played);
        let mut seen = HashSet::new();
        v.retain(|i| seen.insert(i.id.clone()));
        v.truncate(limit);
        Ok(v)
    }
    /// Lists that come from the cache or from history still need their pictures.
    async fn with_pictures(self: &Arc<Self>, mut v: Vec<Item>) -> Vec<Item> {
        let remotes: Vec<_> = self.remotes.read().await.values().cloned().collect();
        for r in remotes {
            let at: Vec<usize> = (0..v.len()).filter(|n| v[*n].source == r.source && !v[*n].poster.starts_with("file:")).collect();
            if at.is_empty() { continue; }
            let mut part: Vec<Item> = at.iter().map(|n| v[*n].clone()).collect();
            self.pictures(&r, &mut part, true).await;
            for (n, i) in at.into_iter().zip(part) { v[n] = i; }
        }
        v
    }

    /// Pictures, positions and parental controls for rows. The pictures of all rows are asked for together.
    async fn finish_rows(self: &Arc<Self>, r: &remote::Shared, mut rows: Vec<remote::Row>) -> Vec<remote::Row> {
        let p = self.profile.read().await.clone();
        // What another profile is in the middle of is not this one's business.
        if !self.owns(&r.source, &p.id) { rows.retain(|r| !r.resumes() && !r.id.to_lowercase().contains("ondeck")); }
        let counts: Vec<usize> = rows.iter().map(|r| r.items.len()).collect();
        let mut all: Vec<Item> = rows.iter_mut().flat_map(|r| std::mem::take(&mut r.items)).collect();
        self.pictures(r, &mut all, false).await;
        self.personal(&mut all, &r.source, &p.id);
        let mut all = all.into_iter();
        for (row, n) in rows.iter_mut().zip(counts) { row.items = all.by_ref().take(n).filter(|i| p.allows(i)).collect(); }
        rows.retain(|r| !r.items.is_empty());
        rows
    }
    async fn details(self: &Arc<Self>, id: &str) -> Result<remote::Details> {
        let Some((s, n)) = split_remote(id) else { return Err(Error::InvalidArgument("id".into())) };
        let (r, p) = (self.remote(s).await?, self.profile.read().await.clone());
        let mut d = r.details(n).await.map_err(failed)?;
        if !p.allows(&d.item) { return Err(Error::Denied("This title is not available in this profile.".into())); }
        let mut main = vec![d.item];
        main.extend(d.next.take());
        let cast = d.cast.len();
        let (_, related, _) = tokio::join!(self.pictures(&r, &mut main, true), self.finish_rows(&r, std::mem::take(&mut d.related)), async { if cast > 0 { self.pictures(&r, &mut d.cast, false).await } });
        self.personal(&mut main, s, &p.id);
        let mut main = main.into_iter();
        d.item = main.next().unwrap();
        // The server's next episode follows its owner.
        d.next = main.next().filter(|i| self.owns(s, &p.id) && p.allows(i));
        d.related = related;
        Ok(d)
    }

    async fn playback(self: &Arc<Self>, id: &str, parent: &str) -> Result<Playback> {
        let item = self.item(id).await?;
        if !item.playable { return Err(Error::InvalidArgument("This item cannot be played.".into())); }
        let caps = self.caps().await;
        let mut p = if let Some((s, n)) = split_remote(id) {
            self.remote(s).await?.playback(n, caps).await.map_err(failed)?
        } else {
            let (source, path, video) = self.db().locate(id).map_err(failed)?.ok_or_else(|| Error::NotFound(id.into()))?;
            let root = self.mounts.read().await.get(&source).cloned().ok_or_else(|| Error::Failed("The drive or share with this file is not connected.".into()))?;
            let full = root.join(path);
            if !full.exists() { return Err(Error::NotFound("The file is no longer there.".into())); }
            let warning = serde_json::from_str(&video).map(|v| caps.warning(&v)).unwrap_or_default();
            Playback { url: full.to_string_lossy().into_owned(), warning, ..Default::default() }
        };
        p.item = item;
        p.queue = self.queue(&p.item, parent).await.unwrap_or_default();
        match p.queue.iter().position(|q| q == id) { Some(i) => p.index = i, None => { p.queue = vec![id.into()]; p.index = 0; } }
        *self.current.lock().unwrap() = Some(p.item.clone());
        Ok(p)
    }
    /// What to play around an item: the list it was opened from, or its show, album or folder.
    async fn queue(self: &Arc<Self>, i: &Item, parent: &str) -> Result<Vec<String>> {
        let same = |v: Vec<Item>| -> Vec<String> { v.into_iter().filter(|x| x.playable && (x.kind == i.kind || i.kind != "photo" && i.kind != "track" && !matches!(x.kind.as_str(), "photo" | "track"))).map(|x| x.id).collect() };
        if !parent.is_empty() && i.kind != "episode" { return Ok(same(self.page(parent, 0, 5000).await?.items)); }
        match i.kind.as_str() {
            "track" | "photo" => Ok(same(self.page(&i.parent, 0, 5000).await?.items)),
            "episode" => {
                let mut v = same(self.page(&i.parent, 0, 1000).await?.items);
                // Continue into the next season.
                if v.last() == Some(&i.id) {
                    let show = if i.id.starts_with("f:") { format!("show:{}", i.show) } else { self.item(&i.parent).await?.parent };
                    let seasons = self.page(&show, 0, 1000).await?.items;
                    if let Some(n) = seasons.iter().position(|s| s.id == i.parent).and_then(|n| seasons.get(n + 1)) { v.extend(same(self.page(&n.id, 0, 1000).await?.items)); }
                }
                Ok(v)
            }
            _ => Ok(vec![i.id.clone()]),
        }
    }

    async fn report(self: &Arc<Self>, id: &str, position: i64, duration: i64, state: &str) -> Result<()> {
        if !matches!(state, "playing" | "paused" | "stopped" | "finished") { return Err(Error::InvalidArgument("state".into())); }
        self.playing_until.store(if state == "playing" { now() + 25 } else { 0 }, Relaxed);
        let known = self.current.lock().unwrap().clone().filter(|i| i.id == id);
        let first = known.as_ref().is_some_and(|i| i.last_played >= 0);
        let item = match known { Some(i) => i, None => self.item(id).await? };
        if item.kind == "photo" { return Ok(()); }
        // From here on only changes of state are announced, not every step.
        if let Some(c) = self.current.lock().unwrap().as_mut().filter(|c| c.id == id) { c.last_played = -1; }
        let profile = self.profile.read().await.id.clone();
        let done = state == "finished" || state == "stopped" && duration > 0 && position as f64 > duration as f64 * 0.95;
        let kept = if item.kind == "track" || duration < RESUME_MIN_DURATION || position < RESUME_MIN_POSITION { 0 } else { position };
        self.db().report(&profile, &item, kept, duration, done).map_err(failed)?;
        if state != "playing" || first { self.emit("HistoryChanged", &()).await; }
        if let Some((s, n)) = split_remote(id) {
            if self.owns(s, &profile) {
                let (c, s, n, state) = (self.clone(), s.to_string(), n.to_string(), if done { "finished" } else { state }.to_string());
                tokio::spawn(async move {
                    let Ok(r) = c.remote(&s).await else { return };
                    if let Err(e) = r.report(&n, position, duration, &state).await { eprintln!("report: {e}"); }
                    if matches!(state.as_str(), "stopped" | "finished") { c.refresh_resume(&s).await; }
                });
            }
        }
        Ok(())
    }

    // ---- profiles ----

    async fn load_profile(&self) {
        let Some(bus) = self.bus.get() else { return };
        let load = async {
            let p = zbus::Proxy::new(bus, "org.tvos.Profiles1", "/org/tvos/Profiles1", "org.tvos.Profiles1").await?;
            // Asked for directly: a cached property would need its change signal.
            let props = zbus::fdo::PropertiesProxy::builder(bus).destination("org.tvos.Profiles1")?.path("/org/tvos/Profiles1")?.build().await?;
            let id: String = props.get("org.tvos.Profiles1".try_into()?, "Active").await?.try_into().map_err(zbus::Error::Variant)?;
            let list: Value = serde_json::from_str(&p.call::<_, _, String>("List", &()).await?).unwrap_or_default();
            let me = list.as_array().into_iter().flatten().find(|p| p["id"] == id.as_str()).cloned().unwrap_or_default();
            let ids: Vec<String> = list.as_array().into_iter().flatten().filter_map(|p| p["id"].as_str().map(String::from)).collect();
            if ids.contains(&id) { let _ = self.db().forget_profiles_except(&ids); }
            anyhow::Ok(Profile { id, kids: me["kids"] == true, max_age: names::rating_age(text(&me, "max_rating")) })
        };
        match load.await {
            Ok(p) => { *self.profile.write().await = p; self.emit("HistoryChanged", &()).await; self.emit("LibraryChanged", &("",)).await; }
            Err(e) => eprintln!("profiles: {e}"),
        }
    }
    async fn watch_profiles(self: Arc<Self>) {
        let Some(bus) = self.bus.get() else { return };
        let follow = async {
            let rule = zbus::MatchRule::builder().msg_type(zbus::message::Type::Signal).interface("org.tvos.Profiles1")?.path("/org/tvos/Profiles1")?.build();
            let s = zbus::MessageStream::for_match_rule(rule, bus, None).await?;
            let owner = zbus::fdo::DBusProxy::new(bus).await?.receive_name_owner_changed_with_args(&[(0, "org.tvos.Profiles1")]).await?;
            let started = owner.filter(|o| std::future::ready(o.args().is_ok_and(|a| a.new_owner().is_some())));
            let (tx, mut changed) = tokio::sync::mpsc::channel(1);
            nudge(s, tx.clone());
            nudge(started, tx);
            self.load_profile().await;
            while changed.recv().await.is_some() { self.load_profile().await; }
            zbus::Result::Ok(())
        };
        if let Err(e) = follow.await { eprintln!("profiles: {e}"); }
    }
}

/// Reads a stream of D-Bus signals in a task of its own, and leaves one note for any number of them. zbus stops reading a
/// whole connection while one of its streams is full, so code that waits for replies on it must not read signals itself.
fn nudge<T: Send + 'static>(stream: impl futures_util::Stream<Item = T> + Send + 'static, to: tokio::sync::mpsc::Sender<()>) {
    tokio::spawn(async move {
        let mut stream = std::pin::pin!(stream);
        loop {
            tokio::select! {
                m = stream.next() => if m.is_none() { return },
                _ = to.closed() => return,
            }
            let _ = to.try_send(()); // full: the note already there covers this one
        }
    });
}

/// Asks the file server itself: the kernel answers directory reads from its cache long after the server has gone.
async fn share_answers(dir: PathBuf) -> bool {
    let ask = tokio::task::spawn_blocking(move || {
        let Ok(p) = std::ffi::CString::new(dir.into_os_string().into_encoded_bytes()) else { return false };
        // SAFETY: the path is a C string and statvfs only writes to `s`.
        unsafe { let mut s = std::mem::zeroed::<libc::statvfs>(); libc::statvfs(p.as_ptr(), &mut s) == 0 }
    });
    matches!(tokio::time::timeout(Duration::from_secs(15), ask).await, Ok(Ok(true)))
}
fn kind_name(k: &str) -> &'static str { match k { "usb" => "USB drive", "smb" | "nfs" => "Network folder", "dlna" => "Media server", "plex" => "Plex", "jellyfin" => "Jellyfin", _ => "This TV" } }
fn out<T: serde::Serialize>(v: &T) -> Result<String> { serde_json::to_string(v).map_err(failed) }

struct Media(C);

#[interface(name = "org.tvos.Media1")]
impl Media {
    async fn sources(&self) -> Result<String> {
        let on = self.0.online().await;
        let v: Vec<Value> = self.0.db().sources().map_err(failed)?.into_iter().filter(|s| s.kind != "usb" || on.contains(&s.id))
            .map(|s| json!({"id": s.id, "kind": s.kind, "name": s.name, "available": on.contains(&s.id), "scanning": self.0.scanning.lock().unwrap().contains(&s.id)})).collect();
        out(&v)
    }
    async fn add_source(&self, source: &str) -> Result<String> {
        let j: Value = serde_json::from_str(source).map_err(|e| Error::InvalidArgument(e.to_string()))?;
        let g = |k: &str| text(&j, k).trim();
        let (kind, address) = (g("kind"), g("address"));
        if address.is_empty() { return Err(Error::InvalidArgument("address".into())); }
        match kind {
            "smb" | "nfs" => {
                let (host, share) = (address.trim_start_matches("smb://").trim_start_matches('\\').trim_end_matches('/'), g("share").trim_matches('/'));
                let name = if g("name").is_empty() { format!("{} on {host}", share.rsplit('/').next().unwrap_or(share)) } else { g("name").into() };
                self.0.add(kind, &format!("{host}/{share}"), &name, json!({"address": host, "share": share, "user": g("user"), "password": text(&j, "password"), "domain": g("domain")})).await
            }
            "dlna" => self.0.add(kind, address, g("name"), json!({"address": address})).await,
            "jellyfin" => {
                let c = remote::jellyfin::login(&self.0.client, address, g("user"), text(&j, "password")).await.map_err(|e| {
                    if e.downcast_ref::<reqwest::Error>().is_some_and(|e| e.status().is_some_and(|s| s.is_client_error())) { Error::Denied("The user name or password was not accepted.".into()) } else { Error::Failed("The server could not be reached.".into()) }
                })?;
                let (server, name) = (text(&c, "server").to_string(), text(&c, "name").to_string());
                self.0.add(kind, &server, &name, c).await
            }
            "plex" => self.0.add(kind, address, if g("name").is_empty() { "Plex" } else { g("name") }, json!({"address": address, "token": g("token")})).await,
            _ => Err(Error::InvalidArgument("kind".into())),
        }
    }
    async fn remove_source(&self, id: &str) -> Result<()> {
        if id == "local" { return Err(Error::Denied("The TV's own storage cannot be removed.".into())); }
        if !self.0.db().remove_source(id).map_err(failed)? { return Err(Error::NotFound(id.into())); }
        self.0.db().forget_source(id).map_err(failed)?;
        self.0.drop_source(id).await;
        self.0.emit("SourcesChanged", &()).await;
        self.0.emit("HistoryChanged", &()).await;
        Ok(())
    }
    async fn discover(&self, kind: &str) -> Result<String> { out(&discover::discover(kind, &self.0.client.http).await) }
    async fn shares(&self, host: &str, user: &str, password: &str) -> Result<String> { out(&discover::shares(host, user, password).await?) }
    async fn begin_link(&self, kind: &str, address: &str) -> Result<String> {
        let c = self.0.clone();
        let (code, secret, url) = match kind {
            "plex" => { let (a, b) = remote::plex::pin_start(&c.client).await.map_err(|_| Error::Failed("plex.tv could not be reached.".into()))?; (a, b, "https://plex.tv/link".to_string()) }
            "jellyfin" => { let (a, b) = remote::jellyfin::quick_start(&c.client, address).await.map_err(|_| Error::Failed("Quick Connect is not available on this server.".into()))?; (a, b, format!("{}/web/#/quickconnect", remote::base(address))) }
            _ => return Err(Error::InvalidArgument("kind".into())),
        };
        let link = c.links.fetch_add(1, Relaxed).to_string();
        let answer = json!({"link": link, "code": code, "url": url});
        let (kind, address) = (kind.to_string(), address.to_string());
        tokio::spawn(async move {
            let done = |state: &'static str, detail: String| { let (c, l) = (c.clone(), link.clone()); async move { c.emit("LinkChanged", &(l, state, detail)).await } };
            for _ in 0..300 {
                tokio::time::sleep(Duration::from_secs(2)).await;
                let found = match kind.as_str() { "plex" => remote::plex::pin_poll(&c.client, &secret).await, _ => remote::jellyfin::quick_poll(&c.client, &address, &secret).await.map(|v| v.map(|v| vec![v])) };
                // One lost request is not the end; an expired code runs out of attempts.
                let Ok(Some(servers)) = found else { continue };
                let (mut ids, mut err) = (vec![], "This account has no media server.".to_string());
                for s in servers { match c.add(&kind, text(&s, "server"), text(&s, "name"), s.clone()).await { Ok(i) => ids.push(i), Err(e) => err = match e { Error::Failed(m) | Error::Denied(m) => m, e => e.to_string() } } }
                return if ids.is_empty() { done("failed", err).await } else { done("done", ids.join(",")).await };
            }
            done("expired", String::new()).await
        });
        out(&answer)
    }
    async fn eject(&self, id: &str) -> Result<()> { usb::eject(&self.0, id).await.map_err(failed) }
    async fn save_settings(&self, id: &str, text: &str) -> Result<()> {
        if text.len() > 1 << 20 { return Err(Error::InvalidArgument("too long".into())); }
        usb::save(&self.0, id, SETTINGS_FILE, text).await.map_err(failed)
    }
    async fn load_settings(&self, id: &str) -> Result<String> {
        let dir = self.0.mounts.read().await.get(id).cloned().ok_or_else(|| Error::NotFound("The drive is not connected.".into()))?;
        let missing = || Error::NotFound("There are no saved settings on this drive.".into());
        let file = dir.join(SETTINGS_FILE);
        if std::fs::symlink_metadata(&file).ok().filter(|m| m.is_file() && m.len() <= 1 << 20).is_none() { return Err(missing()); }
        std::fs::read_to_string(file).map_err(|_| missing())
    }
    async fn scan(&self, source: &str) -> Result<()> {
        let ids: Vec<String> = self.0.mounts.read().await.keys().filter(|s| source.is_empty() || *s == source).cloned().collect();
        for s in ids { self.0.start_scan(&s); }
        self.0.reconnect.notify_one();
        Ok(())
    }
    async fn browse(&self, parent: &str, offset: u32, limit: u32) -> Result<String> { out(&self.0.page(parent, offset, limit).await?) }
    async fn get(&self, id: &str) -> Result<String> { out(&self.0.item(id).await?) }
    async fn playback(&self, id: &str, parent: &str) -> Result<String> { out(&self.0.playback(id, parent).await?) }
    async fn continue_watching(&self, limit: u32) -> Result<String> { out(&self.0.with_pictures(self.0.continue_watching(limit.min(100) as usize).await?).await) }
    async fn recent(&self, limit: u32) -> Result<String> {
        let (p, on) = (self.0.profile.read().await.clone(), self.0.online().await);
        let mut v = self.0.db().history(&p.id, &on, 500).map_err(failed)?;
        v.retain(|i| p.allows(i));
        v.truncate(limit.min(500) as usize);
        out(&self.0.with_pictures(v).await)
    }
    async fn forget(&self, id: &str) -> Result<()> {
        let p = self.0.profile.read().await.id.clone();
        self.0.db().forget(&p, id).map_err(failed)?;
        self.0.emit("HistoryChanged", &()).await;
        Ok(())
    }
    async fn rows(&self, id: &str) -> Result<String> {
        let (s, n) = split_remote(id).or(id.strip_prefix("src:").map(|s| (s, ""))).ok_or_else(|| Error::InvalidArgument("id".into()))?;
        let r = self.0.remote(s).await?;
        let v = r.rows(n).await.map_err(failed)?;
        out(&self.0.finish_rows(&r, v).await)
    }
    async fn details(&self, id: &str) -> Result<String> { out(&self.0.details(id).await?) }
    async fn set_watched(&self, id: &str, watched: bool) -> Result<()> {
        let c = &self.0;
        let profile = c.profile.read().await.id.clone();
        match split_remote(id).filter(|(s, _)| c.owns(s, &profile)) {
            Some((s, n)) => { c.remote(s).await?.set_watched(n, watched).await.map_err(failed)?; c.refresh_resume(s).await; }
            None if watched => { let i = c.item(id).await?; c.db().report(&profile, &i, 0, i.duration_ms, true).map_err(failed)?; }
            None => c.db().forget(&profile, id).map_err(failed)?,
        }
        c.emit("HistoryChanged", &()).await;
        Ok(())
    }
    async fn search_source(&self, source: &str, query: &str, limit: u32) -> Result<String> {
        let c = &self.0;
        let (r, p) = (c.remote(source).await?, c.profile.read().await.clone());
        let mut v = r.search(query.trim(), limit.min(100)).await.map_err(failed)?;
        v.retain(|i| p.allows(i));
        c.pictures(&r, &mut v, false).await;
        c.personal(&mut v, source, &p.id);
        out(&v)
    }
    async fn report_progress(&self, id: &str, position_ms: i64, duration_ms: i64, state: &str) -> Result<()> { self.0.report(id, position_ms.max(0), duration_ms.max(0), state).await }
    async fn search(&self, query: &str, limit: u32) -> Result<String> {
        let c = &self.0;
        let (p, on, limit) = (c.profile.read().await.clone(), c.online().await, limit.min(200) as usize);
        let mut v = c.db().search(&p.id, &on, query, limit).map_err(failed)?;
        if query.trim().chars().count() >= 2 {
            let remotes: Vec<_> = c.remotes.read().await.values().cloned().collect();
            // The viewer is typing: a slow server must not hold up the rest.
            let asks = remotes.iter().map(|r| async move { let mut v = tokio::time::timeout(Duration::from_millis(1500), r.search(query, limit as u32)).await.ok()?.ok()?; c.pictures(r, &mut v, false).await; Some(v) });
            let q = names::fold(query.trim());
            for i in futures_util::future::join_all(asks).await.into_iter().flatten().flatten() { v.push((db::score(&i.title, &q), i)); }
        }
        v.retain(|(_, i)| p.allows(i));
        v.sort_by(|a, b| b.0.total_cmp(&a.0));
        v.truncate(limit);
        out(&v.into_iter().map(|(score, i)| {
            let action = if i.playable { json!({"app": "player", "options": {"media": i.id}}) } else { json!({"app": if i.source.starts_with("plex-") { "plex" } else { "media" }, "options": {"media": i.id}}) };
            let mut r = json!({"provider": "media", "id": i.id, "title": i.title, "subtitle": if i.subtitle.is_empty() { label(&i.kind).to_string() } else { i.subtitle }, "score": score, "action": action});
            if !i.poster.is_empty() { r["image"] = i.poster.into(); }
            r
        }).collect::<Vec<_>>())
    }
}
fn label(k: &str) -> &'static str { match k { "movie" => "Movie", "show" => "Show", "season" => "Season", "episode" => "Episode", "album" => "Album", "track" => "Song", "photo" => "Photo", "video" => "Video", _ => "Folder" } }

fn random_id() -> String {
    let mut b = [0u8; 16];
    let _ = std::fs::File::open("/dev/urandom").and_then(|mut f| std::io::Read::read_exact(&mut f, &mut b));
    b.iter().map(|b| format!("{b:02x}")).collect()
}
fn prepare(state: &Path) -> anyhow::Result<(Db, PathBuf, PathBuf, String)> {
    let db = Db::open(&state.join("media.db"))?;
    let device = match db.meta("device") { Some(d) => d, None => { let d = random_id(); db.set_meta("device", &d)?; d } };
    let (thumbs, media) = (state.join("thumbs"), std::env::var_os("TVOS_MEDIA_DIR").map_or_else(|| state.join("media"), PathBuf::from));
    std::fs::create_dir_all(&thumbs)?;
    for d in ["Videos", "Music", "Photos"] { let _ = std::fs::create_dir_all(media.join(d)); }
    db.put_source(&Source { id: "local".into(), kind: "local".into(), name: "This TV".into(), config: json!({}) })?;
    Ok((db, thumbs, media, device))
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let (db, thumbs, media, device) = prepare(&state_dir())?;
    let ctx = Arc::new(Ctx {
        db: Mutex::new(db), client: Client { http: remote::http(), device, name: "SmartTV".into() }, caps: OnceCell::new(), bus: OnceLock::new(), profile: RwLock::new(Profile { id: "default".into(), ..Default::default() }),
        mounts: RwLock::new([("local".to_string(), media)].into()), remotes: Default::default(), ejected: Default::default(), scanning: Default::default(), resume: Default::default(), current: Default::default(),
        bad_pictures: Default::default(), playing_until: AtomicI64::new(0), links: AtomicU64::new(1), reconnect: Notify::new(), thumbs,
    });
    let bus = zbus::connection::Builder::session()?.serve_at(PATH, Media(ctx.clone()))?.name(IFACE)?.build().await?;
    let _ = ctx.bus.set(bus);
    tokio::spawn(ctx.clone().watch_profiles());
    tokio::spawn(ctx.clone().keep_connected());
    if std::env::var_os("TVOS_NO_USB").is_none() { tokio::spawn(usb::watch(ctx.clone())); }
    let c = ctx.clone();
    tokio::spawn(async move {
        // The home screen comes first.
        tokio::time::sleep(Duration::from_secs(5)).await;
        c.caps().await;
        c.start_scan("local");
        let used = c.db().posters().unwrap_or_default();
        let dir = c.thumbs.clone();
        let _ = tokio::task::spawn_blocking(move || scan::prune(&dir, &used)).await;
    });
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    term.recv().await;
    Ok(())
}
