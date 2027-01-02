//! Plex Media Server, and signing in through plex.tv/link.
use super::{base, json, percent, text, Client, Details, Marker, Playback, Row, Subtitle};
use crate::{caps::{Caps, Video}, db::{Item, Page}};
use anyhow::{bail, Result};
use serde_json::{json, Value};

pub struct Plex { c: Client, base: String, token: String }

/// `TVOS_PLEX_TV` replaces plex.tv in tests.
fn cloud() -> String { std::env::var("TVOS_PLEX_TV").unwrap_or_else(|_| "https://plex.tv".into()) }
fn identity(c: &Client) -> Vec<(&'static str, String)> {
    vec![("X-Plex-Client-Identifier", c.device.clone()), ("X-Plex-Product", "SmartTV OS".into()), ("X-Plex-Version", env!("CARGO_PKG_VERSION").into()), ("X-Plex-Platform", "Linux".into()),
        ("X-Plex-Device", "TV".into()), ("X-Plex-Device-Name", c.name.chars().filter(|c| c.is_ascii() && !c.is_ascii_control()).collect())]
}
fn with(c: &Client, mut r: reqwest::RequestBuilder, token: &str) -> reqwest::RequestBuilder {
    for (k, v) in identity(c) { r = r.header(k, v); }
    if !token.is_empty() { r = r.header("X-Plex-Token", token); }
    r.header("Accept", "application/json")
}

/// Returns (code, pin id). The viewer types the code at plex.tv/link.
pub async fn pin_start(c: &Client) -> Result<(String, String)> {
    let r = json(with(c, c.http.post(format!("{}/api/v2/pins", cloud())), "")).await?;
    match (r["code"].as_str(), r["id"].as_i64()) { (Some(code), Some(id)) => Ok((code.into(), id.to_string())), _ => bail!("plex.tv sent something unexpected") }
}
/// One source configuration per server of the account.
pub async fn pin_poll(c: &Client, id: &str) -> Result<Option<Vec<Value>>> {
    let r = json(with(c, c.http.get(format!("{}/api/v2/pins/{id}", cloud())), "")).await?;
    let Some(token) = r["authToken"].as_str().filter(|t| !t.is_empty()) else { return Ok(None) };
    let r = json(with(c, c.http.get(format!("{}/api/v2/resources?includeHttps=1&includeRelay=1", cloud())), token)).await?;
    let servers = r.as_array().into_iter().flatten().filter(|d| text(d, "provides").split(',').any(|p| p == "server")).map(|d| {
        let mut conns: Vec<&Value> = d["connections"].as_array().into_iter().flatten().collect();
        conns.sort_by_key(|x| (x["relay"] == true, x["local"] != true));
        json!({"name": text(d, "name"), "server": text(d, "clientIdentifier"), "token": d["accessToken"].as_str().unwrap_or(token), "connections": conns.iter().filter_map(|x| x["uri"].as_str()).collect::<Vec<_>>()})
    }).collect();
    Ok(Some(servers))
}

/// Some servers send numbers as text.
fn number(j: &Value) -> Option<i64> { j.as_i64().or_else(|| j.as_str()?.parse().ok()) }
fn convert(j: &Value) -> Item {
    let kind = match text(j, "type") { "movie" => "movie", "show" => "show", "season" => "season", "episode" => "episode", "album" => "album", "track" => "track", "photo" => "photo", "clip" => "video", _ => "folder" };
    // Their contents are at other addresses than those of films and shows.
    let special = match text(j, "type") { "collection" => "k.", "playlist" => "p.", _ => "" };
    let playable = matches!(kind, "movie" | "episode" | "track" | "photo" | "video");
    let key = |k: &str| text(j, k).to_string();
    let first = |ks: &[&str]| ks.iter().map(|k| text(j, k)).find(|s| !s.is_empty()).unwrap_or("").to_string();
    let (index, parent) = (j["index"].as_i64(), j["parentIndex"].as_i64());
    let year = j["year"].as_i64();
    let (artist, album) = match kind { "track" => (key("grandparentTitle"), key("parentTitle")), "album" => (key("parentTitle"), String::new()), _ => Default::default() };
    let show = match kind { "episode" => key("grandparentTitle"), "season" => key("parentTitle"), _ => String::new() };
    let subtitle = match kind {
        "episode" => format!("{show} · S{} E{}", parent.unwrap_or(0), index.unwrap_or(0)),
        "season" => show.clone(), "album" => artist.clone(),
        "track" => [artist.as_str(), album.as_str()].iter().filter(|s| !s.is_empty()).copied().collect::<Vec<_>>().join(" · "),
        _ => year.map(|y| y.to_string()).unwrap_or_default(),
    };
    Item {
        id: if text(j, "ratingKey").is_empty() { String::new() } else { format!("{special}{}", text(j, "ratingKey")) }, kind: kind.into(), title: key("title"), subtitle, overview: key("summary"), rating: key("contentRating"),
        // Episode stills are wide; the show's poster fits lists that mix episodes and films.
        poster: if kind == "episode" { first(&["thumb", "grandparentThumb"]) } else { first(&["thumb", "parentThumb", "grandparentThumb", "composite"]) }, backdrop: first(&["art", "grandparentArt"]),
        parent: match kind { "episode" | "season" | "track" => key("parentRatingKey"), _ => String::new() },
        season: if kind == "season" { index } else if kind == "episode" { parent } else { None }, episode: if kind == "episode" { index } else { None }, show, artist, album, year,
        height: j["Media"][0]["height"].as_i64(), children: number(&j["leafCount"]).or(number(&j["childCount"])), duration_ms: j["duration"].as_i64().unwrap_or(0), position_ms: j["viewOffset"].as_i64().unwrap_or(0), last_played: j["lastViewedAt"].as_i64().unwrap_or(0),
        // A show counts every episode played, so it is watched only when none is left.
        watched: if matches!(kind, "show" | "season") { number(&j["leafCount"]).is_some_and(|n| n > 0 && number(&j["viewedLeafCount"]).unwrap_or(0) >= n) } else { j["viewCount"].as_i64().unwrap_or(0) > 0 && j["viewOffset"].is_null() }, playable, ..Default::default()
    }
}
fn list(j: &Value) -> Vec<Item> { j["MediaContainer"]["Metadata"].as_array().map(|a| a.iter().map(convert).filter(|i| !i.id.is_empty()).collect()).unwrap_or_default() }

/// Where the contents of an id are. Ids of our own, next to the server's rating keys:
/// `s.TYPE.SECTION[~SORT][~unwatched]` a library, `c.SECTION` its collections, `k.` a collection, `p.` a playlist,
/// `a.SECTION.PERSON` what an actor is in, `q.PATH` the rest of a row.
fn list_path(id: &str) -> Result<String> {
    let Some((kind, rest)) = id.split_once('.') else { return Ok(format!("/library/metadata/{}/children", percent(id))) };
    Ok(match kind {
        "s" => {
            let mut parts = rest.split('~');
            let (kind, k) = parts.next().and_then(|s| s.split_once('.')).unwrap_or_default();
            let options: Vec<&str> = parts.collect();
            let has = |o: &str| options.contains(&o);
            let sort = if has("added") { "addedAt:desc" } else if has("released") { "originallyAvailableAt:desc" } else if has("rated") { "audienceRating:desc" } else { "titleSort" };
            // Albums instead of artists, one step fewer with a remote.
            let albums = if kind == "artist" { "&type=9" } else { "" };
            format!("/library/sections/{}/all?sort={sort}{albums}{}", percent(k), match kind { _ if !has("unwatched") => "", "show" => "&unwatchedLeaves=1", _ => "&unwatched=1" })
        }
        "c" => format!("/library/sections/{}/collections?sort=titleSort", percent(rest)),
        "k" => format!("/library/collections/{}/items", percent(rest)),
        "p" => format!("/playlists/{}/items", percent(rest)),
        "a" => { let (s, a) = rest.split_once('.').unwrap_or_default(); format!("/library/sections/{}/all?actor={}", percent(s), percent(a)) }
        "q" if rest.starts_with('/') && !rest.starts_with("//") => rest.into(),
        _ => bail!("unknown id"),
    })
}
fn rows(j: &Value, with: impl Fn(&Value) -> bool) -> Vec<Row> {
    j["MediaContainer"]["Hub"].as_array().into_iter().flatten().filter(|h| with(h)).map(|h| {
        let (key, more) = (text(h, "key"), h["more"] == true || h["more"] == 1);
        Row {
            id: text(h, "hubIdentifier").into(), title: text(h, "title").into(), more: if more && key.starts_with('/') { format!("q.{key}") } else { String::new() },
            items: h["Metadata"].as_array().into_iter().flatten().map(convert).filter(|i| !i.id.is_empty()).collect(),
        }
    }).filter(|r| !r.items.is_empty()).collect()
}

impl Plex {
    /// Rows for the start of the server (empty id) or of one library, as the server composes them.
    pub async fn rows(&self, id: &str) -> Result<Vec<Row>> {
        let path = match id.strip_prefix("s.").and_then(|s| s.split('~').next()?.split_once('.')) { Some((_, k)) => format!("/hubs/sections/{}", percent(k)), None => "/hubs".into() };
        let mut v = rows(&json(self.req(&path).query(&[("count", "20")])).await?, |_| true);
        // "On deck" repeats what "Continue watching" has.
        if v.iter().any(Row::resumes) { v.retain(|r| !r.id.to_lowercase().contains("ondeck")); }
        Ok(v)
    }
    pub async fn details(&self, id: &str) -> Result<Details> {
        let related = async { json(self.req(&format!("/hubs/metadata/{}/related", percent(id))).query(&[("count", "20")])).await.map(|j| rows(&j, |_| true)).unwrap_or_default() };
        let (m, related) = tokio::join!(self.raw(id, "?includeOnDeck=1"), related);
        let m = m?;
        let tags = |k: &str| -> Vec<String> { m[k].as_array().into_iter().flatten().map(|t| text(t, "tag").to_string()).filter(|t| !t.is_empty()).collect() };
        let section = number(&m["librarySectionID"]);
        let item = convert(&m);
        let cast = m["Role"].as_array().into_iter().flatten().take(20).map(|r| Item {
            id: match (section, number(&r["id"])) { (Some(s), Some(a)) => format!("a.{s}.{a}"), _ => format!("x.{}", text(r, "tag")) },
            kind: "person".into(), title: text(r, "tag").into(), subtitle: text(r, "role").into(), poster: text(r, "thumb").into(), ..Default::default() }).collect();
        let next = Some(&m["OnDeck"]["Metadata"]).map(|n| if n.is_array() { &n[0] } else { n }).filter(|n| n.is_object()).map(convert);
        Ok(Details { item, tagline: text(&m, "tagline").into(), studio: text(&m, "studio").into(), genres: tags("Genre"), directors: tags("Director"), cast, next, related,
            critics: m["rating"].as_f64(), audience: m["audienceRating"].as_f64(), seasons: if text(&m, "type") == "show" { number(&m["childCount"]) } else { None } })
    }
    pub async fn set_watched(&self, id: &str, on: bool) -> Result<()> {
        self.req(if on { "/:/scrobble" } else { "/:/unscrobble" }).query(&[("identifier", "com.plexapp.plugins.library"), ("key", id)]).send().await?.error_for_status()?;
        Ok(())
    }
    pub async fn connect(config: &Value, c: &Client) -> Result<Self> {
        let token = text(config, "token").to_string();
        let mut urls: Vec<String> = config["connections"].as_array().into_iter().flatten().filter_map(|u| u.as_str()).map(base).collect();
        if let Some(a) = config["address"].as_str() { urls.insert(0, base(a)); }
        // In parallel, but an earlier (local) address wins over a later (relayed) one.
        let auth = &token;
        let tries = urls.iter().map(|u| async move { tokio::time::timeout(std::time::Duration::from_secs(4), json(with(c, c.http.get(format!("{u}/library/sections")), auth))).await.is_ok_and(|r| r.is_ok()) });
        let ok = futures_util::future::join_all(tries).await;
        match ok.iter().position(|o| *o) { Some(i) => Ok(Self { c: c.clone(), base: urls.swap_remove(i), token }), None => bail!("no address of the Plex server answers") }
    }
    fn req(&self, p: &str) -> reqwest::RequestBuilder { with(&self.c, self.c.http.get(format!("{}{p}", self.base)), &self.token) }
    pub async fn alive(&self) -> bool { self.req("/identity").send().await.is_ok_and(|r| r.status().is_success()) }
    pub async fn browse(&self, id: &str, offset: u32, limit: u32) -> Result<Page> {
        if id.is_empty() {
            let j = json(self.req("/library/sections")).await?;
            let v: Vec<Item> = j["MediaContainer"]["Directory"].as_array().into_iter().flatten().map(|d| Item {
                id: format!("s.{}.{}", text(d, "type"), text(d, "key")), kind: "folder".into(), title: text(d, "title").into(), poster: text(d, "composite").into(), backdrop: text(d, "art").into(), ..Default::default() }).collect();
            return Ok(Page { total: v.len(), items: v.into_iter().skip(offset as usize).take(limit as usize).collect() });
        }
        let path = list_path(id)?;
        let j = json(self.req(&path).query(&[("X-Plex-Container-Start", offset), ("X-Plex-Container-Size", limit)])).await?;
        let items = list(&j);
        let m = &j["MediaContainer"];
        Ok(Page { total: m["totalSize"].as_u64().or(m["size"].as_u64()).map_or(items.len(), |n| n as usize), items })
    }
    async fn raw(&self, id: &str, query: &str) -> Result<Value> {
        let j = json(self.req(&match id.strip_prefix("k.") { Some(k) => format!("/library/collections/{}", percent(k)), None => format!("/library/metadata/{}{query}", percent(id)) })).await?;
        let m = &j["MediaContainer"]["Metadata"][0];
        if m.is_null() { bail!("not found"); }
        Ok(m.clone())
    }
    pub async fn get(&self, id: &str) -> Result<Item> {
        if id.starts_with("s.") { return self.browse("", 0, 1000).await?.items.into_iter().find(|i| Some(i.id.as_str()) == id.split('~').next()).ok_or_else(|| anyhow::anyhow!("not found")); }
        Ok(convert(&self.raw(id, "").await?))
    }
    pub async fn search(&self, q: &str, limit: u32) -> Result<Vec<Item>> {
        let j = json(self.req("/hubs/search").query(&[("query", q), ("limit", &limit.to_string())])).await?;
        Ok(j["MediaContainer"]["Hub"].as_array().into_iter().flatten().filter(|h| matches!(text(h, "type"), "movie" | "show" | "episode" | "album" | "track"))
            .flat_map(|h| h["Metadata"].as_array().into_iter().flatten()).map(convert).filter(|i| !i.id.is_empty()).collect())
    }
    pub async fn resume(&self) -> Result<Vec<Item>> { Ok(list(&json(self.req("/library/onDeck?X-Plex-Container-Start=0&X-Plex-Container-Size=20")).await?)) }
    pub async fn playback(&self, id: &str, caps: &Caps) -> Result<Playback> {
        let m = self.raw(id, "?includeMarkers=1").await?;
        let item = convert(&m);
        let mut headers: std::collections::BTreeMap<String, String> = identity(&self.c).into_iter().map(|(k, v)| (k.to_string(), v)).collect();
        headers.insert("X-Plex-Token".into(), self.token.clone());
        let mut p = Playback { headers, ..Default::default() };
        p.markers = m["Marker"].as_array().into_iter().flatten().filter_map(|k| {
            let (start_ms, end_ms) = (number(&k["startTimeOffset"])?, number(&k["endTimeOffset"])?);
            (matches!(text(k, "type"), "intro" | "credits") && end_ms > start_ms).then(|| Marker { kind: text(k, "type").into(), start_ms, end_ms })
        }).collect();
        // Of several versions, the best that plays smoothly.
        let video = |v: &Value| {
            let s = v["Part"][0]["Stream"].as_array().into_iter().flatten().find(|s| s["streamType"] == 1).cloned().unwrap_or_default();
            let n = |k: &str| v[k].as_i64().or(v[k].as_str().and_then(|s| s.parse().ok())).unwrap_or(0);
            Video { codec: text(v, "videoCodec").into(), width: n("width"), height: n("height"), fps: s["frameRate"].as_f64().unwrap_or(0.0), bits: s["bitDepth"].as_i64().unwrap_or(8) }
        };
        let mut all: Vec<&Value> = m["Media"].as_array().into_iter().flatten().filter(|v| v["Part"][0]["key"].is_string()).collect();
        all.sort_by_key(|v| -v["height"].as_i64().unwrap_or(0));
        let Some(best) = all.iter().find(|v| caps.smooth(&video(v))).or(all.first()).copied() else { bail!("The server has no file for this item.") };
        let part = &best["Part"][0];
        if item.kind == "track" || item.kind == "photo" || caps.smooth(&video(best)) {
            p.url = format!("{}{}", self.base, text(part, "key"));
            // Pictures are loaded without headers.
            if item.kind == "photo" { p.url = format!("{}/photo/:/transcode?width=1920&height=1080&upscale=0&url={}&X-Plex-Token={}", self.base, percent(text(part, "key")), percent(&self.token)); }
            for s in part["Stream"].as_array().into_iter().flatten().filter(|s| s["streamType"] == 3) {
                if let Some(k) = s["key"].as_str() { p.subtitles.push(Subtitle { url: format!("{}{k}", self.base), title: text(s, "displayTitle").into(), language: text(s, "languageCode").into() }); }
            }
        } else {
            let session = crate::names::hash(&format!("{}{id}{}", self.c.device, crate::db::now()));
            let mut q: Vec<(&str, String)> = vec![("path", format!("/library/metadata/{id}")), ("protocol", "hls".into()), ("directPlay", "0".into()), ("directStream", "1".into()), ("fastSeek", "1".into()),
                ("mediaIndex", "0".into()), ("partIndex", "0".into()), ("videoResolution", "1920x1080".into()), ("maxVideoBitrate", "20000".into()), ("videoQuality", "100".into()), ("subtitles", "auto".into()), ("session", session.clone()),
                ("X-Plex-Session-Identifier", session), ("X-Plex-Token", self.token.clone()),
                ("X-Plex-Client-Profile-Extra", "add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=mpegts&videoCodec=h264&audioCodec=aac,ac3,eac3)".into())];
            q.extend(identity(&self.c));
            p.url = format!("{}/video/:/transcode/universal/start.m3u8?{}", self.base, q.iter().map(|(k, v)| format!("{k}={}", percent(v))).collect::<Vec<_>>().join("&"));
            p.converting = true;
        }
        p.item = item;
        Ok(p)
    }
    pub async fn report(&self, id: &str, position: i64, duration: i64, state: &str) -> Result<()> {
        let s = match state { "finished" => "stopped", s => s };
        self.req("/:/timeline").query(&[("ratingKey", id), ("key", &format!("/library/metadata/{id}")), ("state", s), ("time", &position.to_string()), ("duration", &duration.to_string())]).send().await?.error_for_status()?;
        if state == "finished" { self.req("/:/scrobble").query(&[("identifier", "com.plexapp.plugins.library"), ("key", id)]).send().await?.error_for_status()?; }
        Ok(())
    }
    pub fn picture(&self, path: &str, wide: bool) -> reqwest::RequestBuilder {
        let (w, h) = if wide { ("1920", "1080") } else { ("480", "720") };
        self.req("/photo/:/transcode").query(&[("url", path), ("width", w), ("height", h), ("minSize", "1"), ("upscale", "0")])
    }
}
