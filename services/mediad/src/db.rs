//! Library, sources and history in SQLite.
//!
//! Item ids: `f:<hash>` file, `d:<source>:<path>` folder, `src:<source>`, `cat:<name>`, `show:<name>`,
//! `season:<n>:<name>`, `album:<artist>\x1f<album>`, `r:<source>:<native>` item on a media server.
use crate::names::{fold, hash, sort_key};
use anyhow::Result;
use rusqlite::{params, params_from_iter, types::Value as V, Connection, OptionalExtension, Row};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeSet, path::Path};

/// schema/media-item.json plus extra fields used by the media apps.
#[derive(Serialize, Deserialize, Default, Clone, Debug)]
#[serde(default)]
pub struct Item {
    pub id: String,
    pub kind: String,
    pub title: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub subtitle: String,
    pub source: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub parent: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub poster: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub backdrop: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub overview: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub rating: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub show: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub artist: String,
    #[serde(skip_serializing_if = "String::is_empty")] pub album: String,
    #[serde(skip_serializing_if = "Option::is_none")] pub year: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")] pub season: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")] pub episode: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")] pub height: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")] pub children: Option<i64>,
    pub duration_ms: i64,
    pub position_ms: i64,
    pub last_played: i64,
    pub watched: bool,
    pub playable: bool,
}

#[derive(Serialize, Default)]
pub struct Page { pub total: usize, pub items: Vec<Item> }

#[derive(Clone, Debug)]
pub struct Source { pub id: String, pub kind: String, pub name: String, pub config: serde_json::Value }

/// A file found by the scanner.
#[derive(Default, Clone, Debug)]
pub struct File {
    pub path: String, pub dir: String, pub kind: String, pub title: String, pub show: String, pub season: Option<i64>, pub episode: Option<i64>,
    pub year: Option<i64>, pub size: i64, pub mtime: i64, pub poster: String, pub backdrop: String,
}

/// What probing a file adds.
#[derive(Default, Debug)]
pub struct Probe {
    pub duration_ms: i64, pub height: Option<i64>, pub title: String, pub artist: String, pub album: String, pub album_artist: String,
    pub track: Option<i64>, pub year: Option<i64>, pub taken: i64, pub poster: String,
    /// caps::Video as JSON.
    pub video: String,
}

pub struct Db { c: Connection }

const SCHEMA: &str = "
PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE IF NOT EXISTS sources(id TEXT PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL, config TEXT NOT NULL, added INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS items(
  id TEXT PRIMARY KEY, source TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE, path TEXT NOT NULL, dir TEXT NOT NULL,
  kind TEXT NOT NULL, title TEXT NOT NULL, sort TEXT NOT NULL, search TEXT NOT NULL,
  show TEXT NOT NULL DEFAULT '', season INTEGER, episode INTEGER, artist TEXT NOT NULL DEFAULT '', album TEXT NOT NULL DEFAULT '',
  album_artist TEXT NOT NULL DEFAULT '', track INTEGER, year INTEGER, duration INTEGER NOT NULL DEFAULT 0, height INTEGER,
  size INTEGER NOT NULL, mtime INTEGER NOT NULL, taken INTEGER NOT NULL DEFAULT 0, added INTEGER NOT NULL,
  poster TEXT NOT NULL DEFAULT '', backdrop TEXT NOT NULL DEFAULT '', probed INTEGER NOT NULL DEFAULT 0, video TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS items_kind ON items(kind, sort);
CREATE INDEX IF NOT EXISTS items_dir ON items(source, dir);
CREATE INDEX IF NOT EXISTS items_show ON items(show, season, episode) WHERE show<>'';
CREATE INDEX IF NOT EXISTS items_album ON items(album) WHERE album<>'';
CREATE TABLE IF NOT EXISTS history(
  profile TEXT NOT NULL, item TEXT NOT NULL, position INTEGER NOT NULL, duration INTEGER NOT NULL, finished INTEGER NOT NULL,
  last_played INTEGER NOT NULL /* milliseconds, to keep the order of quick changes */, snapshot TEXT NOT NULL, PRIMARY KEY(profile, item)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS history_time ON history(profile, last_played DESC);
PRAGMA user_version=1;
";

// Items joined with the history of profile ?1.
const SELECT: &str = "SELECT i.id,i.kind,i.title,i.source,i.dir,i.show,i.season,i.episode,i.artist,i.album,i.album_artist,i.year,i.duration,i.height,
  i.poster,i.backdrop,h.position,h.last_played/1000,h.finished,i.taken FROM items i LEFT JOIN history h ON h.item=i.id AND h.profile=?1 ";

fn item(r: &Row) -> rusqlite::Result<Item> {
    let kind: String = r.get(1)?;
    let (show, season, episode): (String, Option<i64>, Option<i64>) = (r.get(5)?, r.get(6)?, r.get(7)?);
    let (artist, album, year): (String, String, Option<i64>) = (r.get(8)?, r.get(9)?, r.get(11)?);
    let source: String = r.get(3)?;
    let dir: String = r.get(4)?;
    let subtitle = match kind.as_str() {
        "episode" => format!("{show} · S{} E{}", season.unwrap_or(0), episode.unwrap_or(0)),
        "track" => [artist.as_str(), album.as_str()].iter().filter(|s| !s.is_empty()).copied().collect::<Vec<_>>().join(" · "),
        "movie" => year.map(|y| y.to_string()).unwrap_or_default(),
        _ => String::new(),
    };
    let parent = match kind.as_str() {
        "episode" => format!("season:{}:{show}", season.unwrap_or(0)),
        "track" if !album.is_empty() => { let aa: String = r.get(10)?; album_id(&aa, &album) }
        _ => dir_id(&source, &dir),
    };
    Ok(Item {
        id: r.get(0)?, title: r.get(2)?, subtitle, parent, source, show, season, episode, artist, album, year, playable: true,
        duration_ms: r.get(12)?, height: r.get(13)?, poster: file_url(r.get::<_, String>(14)?), backdrop: file_url(r.get::<_, String>(15)?),
        position_ms: r.get::<_, Option<i64>>(16)?.unwrap_or(0), last_played: r.get::<_, Option<i64>>(17)?.unwrap_or(0),
        watched: r.get::<_, Option<bool>>(18)?.unwrap_or(false), kind, ..Default::default()
    })
}

pub fn file_url(p: String) -> String {
    if p.is_empty() || p.contains("://") { return p; }
    let mut o = String::from("file://");
    for b in p.bytes() { if b.is_ascii_alphanumeric() || b"/-_.~".contains(&b) { o.push(b as char) } else { o += &format!("%{b:02X}") } }
    o
}
pub fn dir_id(source: &str, dir: &str) -> String { if dir.is_empty() { format!("src:{source}") } else { format!("d:{source}:{dir}") } }
fn album_id(artist: &str, album: &str) -> String { format!("album:{artist}\u{1f}{album}") }
pub fn file_id(source: &str, path: &str) -> String { format!("f:{}", hash(&format!("{source}\0{path}"))) }
pub fn now() -> i64 { std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64) }
fn now_ms() -> i64 { std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis() as i64) }
fn marks(n: usize) -> String { vec!["?"; n].join(",") }

impl Db {
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(d) = path.parent() { std::fs::create_dir_all(d)?; }
        let open = || -> Result<Connection> {
            let c = Connection::open(path)?;
            // The file holds media server tokens.
            use std::os::unix::fs::PermissionsExt;
            if path.exists() { std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?; }
            c.execute_batch(SCHEMA)?;
            let ok: String = c.query_row("PRAGMA quick_check(1)", [], |r| r.get(0))?;
            anyhow::ensure!(ok == "ok", "{ok}");
            Ok(c)
        };
        let c = match open() {
            Ok(c) => c,
            Err(e) if path.exists() => {
                eprintln!("media.db is damaged, starting a new one: {e}");
                std::fs::rename(path, path.with_extension("damaged"))?;
                for x in ["db-wal", "db-shm"] { let _ = std::fs::remove_file(path.with_extension(x)); }
                open()?
            }
            Err(e) => return Err(e),
        };
        Ok(Self { c })
    }

    pub fn meta(&self, key: &str) -> Option<String> { self.c.query_row("SELECT value FROM meta WHERE key=?", [key], |r| r.get(0)).ok() }
    pub fn set_meta(&self, key: &str, v: &str) -> Result<()> { self.c.execute("INSERT OR REPLACE INTO meta VALUES(?,?)", [key, v])?; Ok(()) }

    pub fn sources(&self) -> Result<Vec<Source>> {
        let mut s = self.c.prepare("SELECT id,kind,name,config FROM sources ORDER BY added,id")?;
        let v = s.query_map([], |r| Ok(Source { id: r.get(0)?, kind: r.get(1)?, name: r.get(2)?, config: serde_json::from_str(&r.get::<_, String>(3)?).unwrap_or_default() }))?;
        Ok(v.collect::<Result<_, _>>()?)
    }
    pub fn put_source(&self, s: &Source) -> Result<()> {
        self.c.execute("INSERT INTO sources VALUES(?1,?2,?3,?4,?5) ON CONFLICT(id) DO UPDATE SET name=?3,config=?4", params![s.id, s.kind, s.name, s.config.to_string(), now()])?;
        Ok(())
    }
    pub fn remove_source(&self, id: &str) -> Result<bool> { Ok(self.c.execute("DELETE FROM sources WHERE id=?", [id])? > 0) }

    // ---- scanning ----

    /// Adds new and changed files and removes vanished ones. Returns (added or changed, removed).
    pub fn sync(&mut self, source: &str, files: &[File]) -> Result<(usize, usize)> {
        let t = self.c.transaction()?;
        let mut known: std::collections::HashMap<String, (i64, i64)> = t.prepare("SELECT path,size,mtime FROM items WHERE source=?")?
            .query_map([source], |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?))))?.collect::<Result<_, _>>()?;
        let mut changed = 0;
        {
            let mut ins = t.prepare("INSERT INTO items(id,source,path,dir,kind,title,sort,search,show,season,episode,year,size,mtime,added,poster,backdrop)
                VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17)
                ON CONFLICT(id) DO UPDATE SET kind=?5,title=?6,sort=?7,search=?8,show=?9,season=?10,episode=?11,year=?12,size=?13,mtime=?14,poster=?16,backdrop=?17,probed=0")?;
            let mut art = t.prepare("UPDATE items SET poster=CASE WHEN ?2<>'' THEN ?2 ELSE poster END, backdrop=?3 WHERE id=?1")?;
            for f in files {
                let id = file_id(source, &f.path);
                if known.remove(&f.path) == Some((f.size, f.mtime)) { art.execute(params![id, f.poster, f.backdrop])?; continue; }
                changed += 1;
                ins.execute(params![id, source, f.path, f.dir, f.kind, f.title, sort_key(&f.title), fold(&format!("{} {}", f.title, f.show)), f.show,
                    f.season, f.episode, f.year, f.size, f.mtime, now(), f.poster, f.backdrop])?;
            }
            let mut del = t.prepare("DELETE FROM items WHERE source=? AND path=?")?;
            for p in known.keys() { del.execute([source, p])?; }
        }
        t.commit()?;
        Ok((changed, known.len()))
    }
    /// (id, path, kind, poster) of files that have not been probed.
    pub fn unprobed(&self, source: &str) -> Result<Vec<(String, String, String, String)>> {
        let mut s = self.c.prepare("SELECT id,path,kind,poster FROM items WHERE source=? AND probed=0 ORDER BY kind='photo', sort")?;
        let v = s.query_map([source], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?;
        Ok(v.collect::<Result<_, _>>()?)
    }
    pub fn set_probe(&self, id: &str, p: &Probe) -> Result<()> {
        let Some((title, kind, show)) = self.c.query_row("SELECT title,kind,show FROM items WHERE id=?", [id], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?))).optional()? else { return Ok(()) };
        // Tags are reliable for music; for video, file names are better than embedded titles.
        let title = if kind == "track" && !p.title.is_empty() { p.title.clone() } else { title };
        let kind = if kind == "video" && p.duration_ms >= 70 * 60_000 { "movie" } else { &kind };
        let aa = if p.album_artist.is_empty() { &p.artist } else { &p.album_artist };
        self.c.execute("UPDATE items SET probed=1,title=?2,sort=?3,search=?4,kind=?5,duration=?6,height=?7,artist=?8,album=?9,album_artist=?10,track=?11,
            year=COALESCE(year,?12),taken=?13,poster=CASE WHEN ?14<>'' THEN ?14 ELSE poster END,video=?15 WHERE id=?1",
            params![id, title, sort_key(&title), fold(&format!("{title} {show} {} {}", p.artist, p.album)), kind, p.duration_ms, p.height, p.artist, p.album, aa, p.track, p.year, p.taken, p.poster, p.video])?;
        Ok(())
    }
    pub fn posters(&self) -> Result<std::collections::HashSet<String>> {
        Ok(self.c.prepare("SELECT poster FROM items WHERE poster<>''")?.query_map([], |r| r.get(0))?.collect::<Result<_, _>>()?)
    }

    // ---- browsing; `on` is the list of connected sources ----

    fn list(&self, profile: &str, on: &[String], cond: &str, args: Vec<V>, tail: &str) -> Result<Vec<Item>> {
        let sql = format!("{SELECT} WHERE i.source IN ({}) AND {cond} {tail}", marks(on.len()));
        let a = std::iter::once(V::from(profile.to_string())).chain(on.iter().cloned().map(V::from)).chain(args);
        let mut s = self.c.prepare_cached(&sql)?;
        let v = s.query_map(params_from_iter(a), item)?.collect::<Result<_, _>>()?;
        Ok(v)
    }
    fn page(&self, profile: &str, on: &[String], cond: &str, args: Vec<V>, order: &str, offset: u32, limit: u32) -> Result<Page> {
        let a = on.iter().cloned().map(V::from).chain(args.clone());
        let total: i64 = self.c.query_row(&format!("SELECT count(*) FROM items i WHERE i.source IN ({}) AND {cond}", marks(on.len())), params_from_iter(a), |r| r.get(0))?;
        Ok(Page { total: total as usize, items: self.list(profile, on, cond, args, &format!("ORDER BY {order} LIMIT {limit} OFFSET {offset}"))? })
    }

    pub fn get(&self, profile: &str, id: &str) -> Result<Option<Item>> {
        Ok(self.c.query_row(&format!("{SELECT} WHERE i.id=?2"), [profile, id], item).optional()?)
    }
    /// (source, path, caps::Video) of a file.
    pub fn locate(&self, id: &str) -> Result<Option<(String, String, String)>> {
        Ok(self.c.query_row("SELECT source,path,video FROM items WHERE id=?", [id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).optional()?)
    }

    /// Non-empty categories.
    pub fn categories(&self, on: &[String]) -> Result<Vec<Item>> {
        let mut out = vec![];
        for (cat, title, cond) in [("movies", "Movies", "i.kind='movie'"), ("shows", "Shows", "i.kind='episode'"), ("videos", "Videos", "i.kind='video'"), ("music", "Music", "i.kind='track'"), ("photos", "Photos", "i.kind='photo'")] {
            let n = match cat {
                "shows" => self.shows(on)?.len(),
                "music" => self.music("", on)?.len(),
                _ => self.page("", on, cond, vec![], "i.id", 0, 0)?.total,
            };
            if n == 0 { continue; }
            let poster = self.list("", on, &format!("{cond} AND i.poster<>''"), vec![], "ORDER BY i.added DESC,i.sort LIMIT 1")?.pop().map(|i| i.poster).unwrap_or_default();
            out.push(Item { id: format!("cat:{cat}"), kind: "folder".into(), title: title.into(), poster, children: Some(n as i64), ..Default::default() });
        }
        Ok(out)
    }
    fn shows(&self, on: &[String]) -> Result<Vec<Item>> {
        let sql = format!("SELECT show, count(*), max(poster), max(backdrop), count(DISTINCT season), min(source) FROM items i WHERE i.source IN ({}) AND kind='episode' GROUP BY show", marks(on.len()));
        let mut v: Vec<Item> = self.c.prepare_cached(&sql)?.query_map(params_from_iter(on), |r| {
            let (show, seasons): (String, i64) = (r.get(0)?, r.get(4)?);
            Ok(Item { id: format!("show:{show}"), kind: "show".into(), title: show, subtitle: if seasons == 1 { "1 season".into() } else { format!("{seasons} seasons") },
                children: r.get(1)?, poster: file_url(r.get(2)?), backdrop: file_url(r.get(3)?), source: r.get(5)?, ..Default::default() })
        })?.collect::<Result<_, _>>()?;
        v.sort_by_cached_key(|i| sort_key(&i.title));
        Ok(v)
    }
    fn albums(&self, on: &[String]) -> Result<Vec<Item>> {
        let sql = format!("SELECT album_artist, album, count(*), max(poster), max(year), min(source), sum(duration) FROM items i WHERE i.source IN ({}) AND kind='track' AND album<>'' GROUP BY album_artist, album", marks(on.len()));
        let mut v: Vec<Item> = self.c.prepare_cached(&sql)?.query_map(params_from_iter(on), |r| {
            let (artist, album): (String, String) = (r.get(0)?, r.get(1)?);
            Ok(Item { id: album_id(&artist, &album), kind: "album".into(), title: album, subtitle: artist.clone(), artist, children: r.get(2)?, poster: file_url(r.get(3)?), year: r.get(4)?, source: r.get(5)?, duration_ms: r.get(6)?, ..Default::default() })
        })?.collect::<Result<_, _>>()?;
        v.sort_by_cached_key(|i| (sort_key(&i.artist), i.year, sort_key(&i.title)));
        Ok(v)
    }
    /// Albums, then tracks without an album.
    fn music(&self, profile: &str, on: &[String]) -> Result<Vec<Item>> {
        let mut v = self.albums(on)?;
        v.extend(self.list(profile, on, "i.kind='track' AND i.album=''", vec![], "ORDER BY i.sort")?);
        Ok(v)
    }

    pub fn browse(&self, profile: &str, on: &[String], parent: &str, offset: u32, limit: u32) -> Result<Option<Page>> {
        let cut = |v: Vec<Item>| Page { total: v.len(), items: v.into_iter().skip(offset as usize).take(limit as usize).collect() };
        let (scheme, rest) = parent.split_once(':').unwrap_or((parent, ""));
        Ok(Some(match (scheme, rest) {
            ("cat", "movies") => self.page(profile, on, "i.kind='movie'", vec![], "i.sort,i.id", offset, limit)?,
            ("cat", "videos") => self.page(profile, on, "i.kind='video'", vec![], "i.sort,i.id", offset, limit)?,
            ("cat", "photos") => self.page(profile, on, "i.kind='photo'", vec![], "max(i.taken,i.mtime*(i.taken=0)) DESC,i.sort,i.id", offset, limit)?,
            ("cat", "shows") => cut(self.shows(on)?),
            ("cat", "music") => cut(self.music(profile, on)?),
            ("show", show) => {
                let mut seasons: Vec<Item> = vec![];
                for e in self.list(profile, on, "i.kind='episode' AND i.show=?", vec![show.to_string().into()], "ORDER BY i.season,i.episode")? {
                    match seasons.last_mut() {
                        Some(s) if s.season == e.season => { s.children = s.children.map(|n| n + 1); s.watched &= e.watched; }
                        _ => seasons.push(Item { id: e.parent.clone(), kind: "season".into(), title: match e.season { Some(0) => "Specials".into(), n => format!("Season {}", n.unwrap_or(0)) }, subtitle: show.into(),
                            show: show.into(), season: e.season, children: Some(1), watched: e.watched, poster: e.poster, backdrop: e.backdrop, source: e.source, parent: parent.into(), ..Default::default() }),
                    }
                }
                cut(seasons)
            }
            ("season", r) => {
                let Some((n, show)) = r.split_once(':') else { return Ok(None) };
                self.page(profile, on, "i.kind='episode' AND i.show=? AND i.season=?", vec![show.to_string().into(), n.parse::<i64>().unwrap_or(0).into()], "i.episode,i.sort,i.id", offset, limit)?
            }
            ("album", r) => {
                let Some((artist, album)) = r.split_once('\u{1f}') else { return Ok(None) };
                self.page(profile, on, "i.kind='track' AND i.album_artist=? AND i.album=?", vec![artist.to_string().into(), album.to_string().into()], "i.track IS NULL,i.track,i.sort,i.id", offset, limit)?
            }
            ("src", s) => cut(self.dir(profile, on, s, "")?),
            ("d", r) => match r.split_once(':') { Some((s, d)) => cut(self.dir(profile, on, s, d)?), None => return Ok(None) },
            _ => return Ok(None),
        }))
    }
    fn dir(&self, profile: &str, on: &[String], source: &str, dir: &str) -> Result<Vec<Item>> {
        if !on.iter().any(|s| s == source) { return Ok(vec![]); }
        let prefix = if dir.is_empty() { String::new() } else { format!("{dir}/") };
        let mut names = BTreeSet::new();
        let mut q = self.c.prepare_cached("SELECT DISTINCT dir FROM items WHERE source=?1 AND dir<>'' AND substr(dir,1,length(?2))=?2")?;
        for d in q.query_map([source, &prefix], |r| r.get::<_, String>(0))? {
            let d = d?;
            if let Some(n) = d[prefix.len()..].split('/').next() { names.insert((sort_key(n), n.to_string())); }
        }
        let mut v: Vec<Item> = names.into_iter().map(|(_, n)| Item { id: dir_id(source, &format!("{prefix}{n}")), kind: "folder".into(), title: n, source: source.into(), parent: dir_id(source, dir), ..Default::default() }).collect();
        v.extend(self.list(profile, &[source.to_string()], "i.dir=?", vec![dir.to_string().into()], "ORDER BY i.season,i.episode,i.track,i.sort,i.id")?);
        Ok(v)
    }

    /// One container item by id, for Get.
    pub fn container(&self, on: &[String], id: &str) -> Result<Option<Item>> {
        let (scheme, rest) = id.split_once(':').unwrap_or((id, ""));
        Ok(match scheme {
            "cat" => self.categories(on)?.into_iter().find(|i| i.id == id),
            "show" => self.shows(on)?.into_iter().find(|i| i.id == id),
            "album" => self.albums(on)?.into_iter().find(|i| i.id == id),
            "season" => match rest.split_once(':') { Some((_, show)) => self.browse("", on, &format!("show:{show}"), 0, 1000)?.and_then(|p| p.items.into_iter().find(|i| i.id == id)), None => None },
            "d" => rest.split_once(':').map(|(s, d)| Item { id: id.into(), kind: "folder".into(), title: d.rsplit('/').next().unwrap_or(d).into(), source: s.into(), ..Default::default() }),
            _ => None,
        })
    }

    /// Best matches first, with a score.
    pub fn search(&self, profile: &str, on: &[String], query: &str, limit: usize) -> Result<Vec<(f64, Item)>> {
        let q = fold(query.trim());
        let words: Vec<&str> = q.split_whitespace().collect();
        if words.is_empty() { return Ok(vec![]); }
        let mut out: Vec<(f64, Item)> = vec![];
        for g in self.shows(on)?.into_iter().chain(self.albums(on)?) {
            let hay = fold(&format!("{} {}", g.title, g.artist));
            if words.iter().all(|w| hay.contains(w)) { out.push((score(&g.title, &q) + 0.05, g)); }
        }
        let cond = vec!["instr(i.search,?)>0"; words.len()].join(" AND ");
        for i in self.list(profile, on, &cond, words.iter().map(|w| w.to_string().into()).collect(), "ORDER BY i.kind='photo',length(i.sort) LIMIT 300")? {
            // The show or album stands for its parts unless a part's own title matches.
            let group = match i.kind.as_str() { "episode" => i.show.as_str(), "track" => i.album.as_str(), _ => "" };
            if !group.is_empty() && !words.iter().any(|w| fold(&i.title).contains(w)) && words.iter().all(|w| fold(group).contains(w)) { continue; }
            out.push((score(&i.title, &q) - if i.kind == "photo" { 0.2 } else { 0.0 }, i));
        }
        for o in &mut out { o.0 = o.0.clamp(0.0, 1.0); }
        out.sort_by(|a, b| b.0.total_cmp(&a.0));
        out.truncate(limit);
        Ok(out)
    }

    // ---- history ----

    pub fn report(&self, profile: &str, it: &Item, position: i64, duration: i64, finished: bool) -> Result<()> {
        let mut snap = it.clone();
        (snap.position_ms, snap.last_played, snap.watched) = (0, 0, false);
        self.c.execute("INSERT OR REPLACE INTO history VALUES(?,?,?,?,?,?,?)", params![profile, it.id, if finished { 0 } else { position }, duration, finished, now_ms(), serde_json::to_string(&snap)?])?;
        // Keeps the table small without losing anything a viewer would notice.
        self.c.execute("DELETE FROM history WHERE profile=?1 AND item IN (SELECT item FROM history WHERE profile=?1 ORDER BY last_played DESC LIMIT -1 OFFSET 5000)", [profile])?;
        Ok(())
    }
    pub fn position(&self, profile: &str, id: &str) -> (i64, i64, bool) {
        self.c.query_row("SELECT position,last_played/1000,finished FROM history WHERE profile=? AND item=?", [profile, id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).unwrap_or_default()
    }
    pub fn forget(&self, profile: &str, id: &str) -> Result<()> { self.c.execute("DELETE FROM history WHERE profile=? AND item=?", [profile, id])?; Ok(()) }
    pub fn forget_source(&self, source: &str) -> Result<()> { self.c.execute("DELETE FROM history WHERE json_extract(snapshot,'$.source')=?", [source])?; Ok(()) }
    pub fn forget_profiles_except(&self, keep: &[String]) -> Result<()> { self.c.execute(&format!("DELETE FROM history WHERE profile NOT IN ({})", marks(keep.len())), params_from_iter(keep))?; Ok(()) }

    /// Newest first: items of connected sources that still exist, with live metadata where there is any.
    pub fn history(&self, profile: &str, on: &[String], limit: usize) -> Result<Vec<Item>> {
        let mut s = self.c.prepare_cached("SELECT h.item,h.position,h.duration,h.finished,h.last_played/1000,h.snapshot FROM history h WHERE h.profile=? ORDER BY h.last_played DESC LIMIT 500")?;
        let mut rows = s.query([profile])?;
        let mut out = vec![];
        while let Some(r) = rows.next()? {
            if out.len() >= limit { break; }
            let id: String = r.get(0)?;
            let mut i = if id.starts_with("f:") {
                match self.get(profile, &id)? { Some(i) => i, None => continue }
            } else { match serde_json::from_str::<Item>(&r.get::<_, String>(5)?) { Ok(i) => i, Err(_) => continue } };
            if !on.contains(&i.source) { continue; }
            (i.position_ms, i.watched, i.last_played) = (r.get(1)?, r.get(3)?, r.get(4)?);
            if i.duration_ms == 0 { i.duration_ms = r.get(2)?; }
            out.push(i);
        }
        Ok(out)
    }
    /// Half-watched videos, and the next episode of shows whose latest watched episode is finished.
    pub fn continue_watching(&self, profile: &str, on: &[String], limit: usize) -> Result<Vec<Item>> {
        let mut out: Vec<Item> = vec![];
        let mut shows = BTreeSet::new();
        for i in self.history(profile, on, 500)? {
            if out.len() >= limit { break; }
            if !matches!(i.kind.as_str(), "movie" | "episode" | "video") { continue; }
            // One entry per show.
            if i.kind == "episode" && !shows.insert(format!("{}\0{}", if i.id.starts_with("f:") { "" } else { &i.source }, i.show)) { continue; }
            if !i.watched { if i.position_ms > 0 { out.push(i); } continue; }
            if i.id.starts_with("f:") && i.kind == "episode" {
                if let Some(mut n) = self.next_episode(profile, on, &i)? { if !n.watched { n.last_played = i.last_played; out.push(n); } }
            }
        }
        Ok(out)
    }
    pub fn next_episode(&self, profile: &str, on: &[String], e: &Item) -> Result<Option<Item>> {
        let (s, n) = (e.season.unwrap_or(0), e.episode.unwrap_or(0));
        Ok(self.list(profile, on, "i.kind='episode' AND i.show=? AND (i.season>? OR (i.season=? AND i.episode>?))", vec![e.show.clone().into(), s.into(), s.into(), n.into()], "ORDER BY i.season,i.episode LIMIT 1")?.pop())
    }
}

/// 1 for the exact title, less for a prefix, a word start, or anywhere.
pub fn score(title: &str, q: &str) -> f64 {
    let t = fold(title);
    if t == q { 1.0 } else if t.starts_with(q) { 0.85 } else if t.contains(&format!(" {q}")) { 0.7 } else if t.contains(q) { 0.55 } else { 0.4 }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::names::parse_video;
    fn db(n: &str) -> Db {
        let p = std::env::temp_dir().join(format!("tvos-media-{}-{n}.db", std::process::id()));
        let _ = std::fs::remove_file(&p);
        let d = Db::open(&p).unwrap();
        for s in ["a", "b"] { d.put_source(&Source { id: s.into(), kind: "local".into(), name: s.into(), config: serde_json::json!({}) }).unwrap(); }
        d
    }
    fn f(path: &str) -> File {
        let p = parse_video(path);
        let dir = path.rsplit_once('/').map_or("", |x| x.0).to_string();
        File { path: path.into(), dir, kind: p.kind.into(), title: p.title, show: p.show, season: p.season, episode: p.episode, year: p.year, size: 1, mtime: 1, ..Default::default() }
    }
    fn ids(p: &[Item]) -> Vec<&str> { p.iter().map(|i| i.title.as_str()).collect() }
    #[test]
    fn sync_browse_search_and_history() {
        let mut d = db("main");
        let on = vec!["a".to_string()];
        let files = [f("Movies/Zed (2001).mkv"), f("Movies/The Été (2002).mkv"), f("TV/Show/S01E01.One.mkv"), f("TV/Show/S01E02.Two.mkv"), f("TV/Show/S02E01.Three.mkv")];
        assert_eq!(d.sync("a", &files).unwrap(), (5, 0));
        assert_eq!(d.sync("a", &files).unwrap(), (0, 0));
        assert_eq!(ids(&d.categories(&on).unwrap()), ["Movies", "Shows"]);
        assert_eq!(ids(&d.browse("p", &on, "cat:movies", 0, 10).unwrap().unwrap().items), ["The Été", "Zed"]);
        assert_eq!(ids(&d.browse("p", &on, "show:Show", 0, 10).unwrap().unwrap().items), ["Season 1", "Season 2"]);
        assert_eq!(ids(&d.browse("p", &on, "src:a", 0, 10).unwrap().unwrap().items), ["Movies", "TV"]);
        assert_eq!(ids(&d.browse("p", &on, "d:a:TV", 0, 10).unwrap().unwrap().items), ["Show"]);
        let pg = d.browse("p", &on, "cat:movies", 1, 1).unwrap().unwrap();
        assert_eq!((pg.total, ids(&pg.items)), (2, vec!["Zed"]));
        assert_eq!(d.search("p", &on, "ete", 5).unwrap()[0].1.title, "The Été");
        let s = d.search("p", &on, "show", 5).unwrap();
        assert_eq!((s.len(), s[0].1.kind.as_str()), (1, "show"));

        let eps = d.browse("p", &on, "season:1:Show", 0, 10).unwrap().unwrap().items;
        d.report("p", &eps[1], 60_000, 100_000, false).unwrap();
        let c = d.continue_watching("p", &on, 10).unwrap();
        assert_eq!((ids(&c), c[0].position_ms), (vec!["Two"], 60_000));
        assert!(d.continue_watching("other", &on, 10).unwrap().is_empty());
        d.report("p", &eps[1], 100_000, 100_000, true).unwrap();
        assert_eq!(ids(&d.continue_watching("p", &on, 10).unwrap()), ["Three"]);
        assert!(d.continue_watching("p", &["b".into()], 10).unwrap().is_empty());
        // The position survives a rescan, and a vanished file leaves every list.
        assert_eq!(d.sync("a", &files[..4]).unwrap(), (0, 1));
        assert!(d.continue_watching("p", &on, 10).unwrap().is_empty());
        assert_eq!(ids(&d.history("p", &on, 10).unwrap()), ["Two"]);
        d.remove_source("a").unwrap();
        assert!(d.history("p", &on, 10).unwrap().is_empty());
    }
    #[test]
    fn damaged_file_is_replaced() {
        let p = std::env::temp_dir().join(format!("tvos-media-{}-bad.db", std::process::id()));
        std::fs::write(&p, vec![7u8; 9000]).unwrap();
        assert!(Db::open(&p).unwrap().sources().unwrap().is_empty());
    }
}
