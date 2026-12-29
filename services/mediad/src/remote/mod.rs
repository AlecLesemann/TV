//! Media servers. They are browsed live: the server keeps the library, this service only remembers what was played.
pub mod dlna;
pub mod jellyfin;
pub mod plex;
use crate::{caps::Caps, db::{Item, Page}};
use anyhow::{bail, Context, Result};
use serde::Serialize;
use serde_json::Value;
use std::{collections::BTreeMap, sync::Arc, time::Duration};

pub const TICKS: i64 = 10_000; // per millisecond

#[derive(Serialize, Default, Clone, Debug)]
pub struct Subtitle { pub url: String, pub title: String, pub language: String }

/// What the player needs to play one item.
#[derive(Serialize, Default, Clone, Debug)]
pub struct Playback {
    pub item: Item,
    pub url: String,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")] pub headers: BTreeMap<String, String>,
    pub subtitles: Vec<Subtitle>,
    /// Ids of the episodes, tracks or photos around this one, and its place among them.
    pub queue: Vec<String>,
    pub index: usize,
    /// Shown to the viewer when not empty.
    pub warning: String,
    pub converting: bool,
}

/// Who we are to a server.
#[derive(Clone)]
pub struct Client { pub http: reqwest::Client, pub device: String, pub name: String }

pub enum Api { Jellyfin(jellyfin::Jellyfin), Plex(plex::Plex), Dlna(dlna::Dlna) }
pub struct Remote { pub source: String, pub api: Api }

macro_rules! each { ($s:expr, $x:ident => $e:expr) => { match &$s.api { Api::Jellyfin($x) => $e, Api::Plex($x) => $e, Api::Dlna($x) => $e } } }

impl Remote {
    pub async fn connect(source: &str, kind: &str, config: &Value, client: &Client) -> Result<Self> {
        let api = match kind {
            "jellyfin" => Api::Jellyfin(jellyfin::Jellyfin::connect(config, client).await?),
            "plex" => Api::Plex(plex::Plex::connect(config, client).await?),
            "dlna" => Api::Dlna(dlna::Dlna::connect(config, client).await?),
            k => bail!("unknown kind {k}"),
        };
        Ok(Self { source: source.into(), api })
    }
    /// Ids become global ones here and nowhere else.
    fn global(&self, mut i: Item) -> Item {
        let g = |n: &str| if n.is_empty() { format!("src:{}", self.source) } else { format!("r:{}:{n}", self.source) };
        i.id = g(&i.id); i.parent = g(&i.parent); i.source = self.source.clone();
        i
    }
    fn all(&self, v: Vec<Item>) -> Vec<Item> { v.into_iter().map(|i| self.global(i)).collect() }

    pub async fn alive(&self) -> bool { each!(self, x => x.alive().await) }
    pub async fn browse(&self, id: &str, offset: u32, limit: u32) -> Result<Page> { let p = each!(self, x => x.browse(id, offset, limit).await)?; Ok(Page { total: p.total, items: self.all(p.items) }) }
    pub async fn get(&self, id: &str) -> Result<Item> { Ok(self.global(each!(self, x => x.get(id).await)?)) }
    pub async fn search(&self, q: &str, limit: u32) -> Result<Vec<Item>> { Ok(self.all(each!(self, x => x.search(q, limit).await)?)) }
    /// The server's own "continue watching" list, including next episodes.
    pub async fn resume(&self) -> Result<Vec<Item>> { Ok(self.all(each!(self, x => x.resume().await)?)) }
    pub async fn playback(&self, id: &str, caps: &Caps) -> Result<Playback> { let mut p = each!(self, x => x.playback(id, caps).await)?; p.item = self.global(p.item); Ok(p) }
    pub async fn report(&self, id: &str, position: i64, duration: i64, state: &str) -> Result<()> { each!(self, x => x.report(id, position, duration, state).await) }
    /// Request for a picture named in `poster` or `backdrop`, which are paths on the server here.
    pub fn picture(&self, path: &str, wide: bool) -> reqwest::RequestBuilder { each!(self, x => x.picture(path, wide)) }
}

pub fn http() -> reqwest::Client {
    reqwest::Client::builder().connect_timeout(Duration::from_secs(4)).timeout(Duration::from_secs(15)).pool_idle_timeout(Duration::from_secs(60)).build().expect("http client")
}
/// JSON body, or an error that says what failed. Large answers are refused.
pub async fn json(r: reqwest::RequestBuilder) -> Result<Value> {
    // Never shows the address: it can hold a token, and this text may end up on the TV.
    let r = r.send().await.and_then(|r| r.error_for_status()).map_err(|e| {
        let why = match e.status().map(|s| s.as_u16()) {
            Some(401 | 403) => "The server refused the sign-in. Remove it in Places and connect it again.".into(),
            Some(404) => "The server no longer has this.".into(),
            Some(n) => format!("The server answered with an error ({n})."),
            None if e.is_timeout() => "The server took too long to answer.".into(),
            None => "The server can't be reached.".into(),
        };
        anyhow::Error::new(e.without_url()).context(why)
    })?;
    if r.content_length().is_some_and(|l| l > 64 << 20) { bail!("answer too large"); }
    r.json().await.context("the server sent something unexpected")
}
pub fn text<'a>(j: &'a Value, k: &str) -> &'a str { j[k].as_str().unwrap_or("") }
/// Removes a trailing slash and adds a scheme.
pub fn base(address: &str) -> String {
    let a = address.trim().trim_end_matches('/');
    if a.contains("://") { a.into() } else { format!("http://{a}") }
}
pub fn percent(s: &str) -> String { s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect() }
pub type Shared = Arc<Remote>;
