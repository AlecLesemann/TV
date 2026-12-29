//! Jellyfin, through its public HTTP API (10.9 and later).
use super::{base, json, percent, text, Client, Playback, Subtitle, TICKS};
use crate::{caps::Caps, db::{Item, Page}};
use anyhow::{bail, Result};
use serde_json::{json, Value};
use std::sync::Mutex;

pub struct Jellyfin { c: Client, base: String, token: String, user: String, session: Mutex<Option<Session>> }
#[derive(Clone)]
struct Session { item: String, media: String, id: String, method: &'static str, started: bool }

fn auth(c: &Client, token: &str) -> String {
    let q = |s: &str| s.replace(['"', '\\', '\n', '\r'], "").chars().filter(char::is_ascii).collect::<String>();
    let t = if token.is_empty() { String::new() } else { format!(", Token=\"{}\"", q(token)) };
    format!("MediaBrowser Client=\"SmartTV OS\", Device=\"{}\", DeviceId=\"{}\", Version=\"{}\"{t}", q(&c.name), c.device, env!("CARGO_PKG_VERSION"))
}
const FIELDS: &str = "Overview,ChildCount,RecursiveItemCount";

/// Source configuration from a user name and password. The password is not kept.
pub async fn login(c: &Client, address: &str, user: &str, password: &str) -> Result<Value> {
    let b = base(address);
    let r = json(c.http.post(format!("{b}/Users/AuthenticateByName")).header("Authorization", auth(c, "")).json(&json!({"Username": user, "Pw": password}))).await?;
    signed_in(c, &b, &r).await
}
async fn signed_in(c: &Client, b: &str, r: &Value) -> Result<Value> {
    let (token, user) = (text(r, "AccessToken"), text(&r["User"], "Id"));
    if token.is_empty() || user.is_empty() { bail!("sign-in was not accepted"); }
    let info = json(c.http.get(format!("{b}/System/Info/Public"))).await?;
    Ok(json!({"address": b, "token": token, "user": user, "server": text(&info, "Id"), "name": text(&info, "ServerName")}))
}
/// Quick Connect: returns (code, secret). The viewer types the code into Jellyfin on a phone.
pub async fn quick_start(c: &Client, address: &str) -> Result<(String, String)> {
    let r = json(c.http.post(format!("{}/QuickConnect/Initiate", base(address))).header("Authorization", auth(c, ""))).await?;
    Ok((text(&r, "Code").into(), text(&r, "Secret").into()))
}
pub async fn quick_poll(c: &Client, address: &str, secret: &str) -> Result<Option<Value>> {
    let b = base(address);
    let r = json(c.http.get(format!("{b}/QuickConnect/Connect")).query(&[("secret", secret)]).header("Authorization", auth(c, ""))).await?;
    if r["Authenticated"] != true { return Ok(None); }
    let r = json(c.http.post(format!("{b}/Users/AuthenticateWithQuickConnect")).header("Authorization", auth(c, "")).json(&json!({"Secret": secret}))).await?;
    signed_in(c, &b, &r).await.map(Some)
}

fn convert(j: &Value) -> Item {
    let kind = match text(j, "Type") {
        "Movie" => "movie", "Series" => "show", "Season" => "season", "Episode" => "episode", "MusicAlbum" => "album", "Audio" => "track", "Photo" => "photo",
        "Video" | "MusicVideo" | "Trailer" => "video", _ => "folder",
    };
    let playable = matches!(kind, "movie" | "episode" | "track" | "photo" | "video");
    let id = text(j, "Id");
    let (season, episode) = (j["ParentIndexNumber"].as_i64(), j["IndexNumber"].as_i64());
    let year = j["ProductionYear"].as_i64();
    let artist = [text(j, "AlbumArtist"), j["Artists"][0].as_str().unwrap_or("")].into_iter().find(|s| !s.is_empty()).unwrap_or("");
    let subtitle = match kind {
        "episode" => format!("{} · S{} E{}", text(j, "SeriesName"), season.unwrap_or(0), episode.unwrap_or(0)),
        "season" => text(j, "SeriesName").into(),
        "track" => [artist, text(j, "Album")].iter().filter(|s| !s.is_empty()).copied().collect::<Vec<_>>().join(" · "),
        "album" => artist.into(),
        _ => year.map(|y| y.to_string()).unwrap_or_default(),
    };
    let poster = if j["ImageTags"]["Primary"].is_string() { format!("/Items/{id}/Images/Primary") }
        else if j["AlbumPrimaryImageTag"].is_string() { format!("/Items/{}/Images/Primary", text(j, "AlbumId")) }
        else if j["SeriesPrimaryImageTag"].is_string() { format!("/Items/{}/Images/Primary", text(j, "SeriesId")) } else { String::new() };
    let has = |k: &str| j[k].as_array().is_some_and(|a| !a.is_empty());
    let backdrop = if has("BackdropImageTags") { format!("/Items/{id}/Images/Backdrop/0") } else if has("ParentBackdropImageTags") { format!("/Items/{}/Images/Backdrop/0", text(j, "ParentBackdropItemId")) } else { String::new() };
    let u = &j["UserData"];
    // Views remember their type: it decides what is listed inside them.
    let native = if text(j, "Type") == "CollectionFolder" || text(j, "Type") == "UserView" { format!("v.{}.{id}", text(j, "CollectionType")) } else { id.into() };
    Item {
        id: native, kind: kind.into(), title: text(j, "Name").into(), subtitle, poster, backdrop, overview: text(j, "Overview").into(), rating: text(j, "OfficialRating").into(),
        parent: match kind { "episode" => text(j, "SeasonId"), "season" => text(j, "SeriesId"), "track" => text(j, "AlbumId"), _ => "" }.into(),
        show: text(j, "SeriesName").into(), artist: artist.into(), album: text(j, "Album").into(), year,
        season: if kind == "season" { episode } else if kind == "episode" { season } else { None }, episode: if kind == "episode" { episode } else { None },
        height: j["Height"].as_i64(), children: j["RecursiveItemCount"].as_i64().or(j["ChildCount"].as_i64()),
        duration_ms: j["RunTimeTicks"].as_i64().unwrap_or(0) / TICKS, position_ms: u["PlaybackPositionTicks"].as_i64().unwrap_or(0) / TICKS, last_played: crate::scan::unix(text(u, "LastPlayedDate")),
        watched: u["Played"] == true, playable, ..Default::default()
    }
}
fn list(j: &Value) -> Vec<Item> { j["Items"].as_array().map(|a| a.iter().map(convert).collect()).unwrap_or_default() }

pub fn device_profile(caps: &Caps) -> Value {
    let direct = caps.direct_codecs().join(",");
    let h = caps.max_height();
    // The first codec here is what the server converts to; the graphics chip decodes 8-bit H.264.
    let limit = |codec: &str, conds: Value| json!({"Type": "Video", "Codec": codec, "Conditions": conds});
    let size = json!([{"Condition": "LessThanEqual", "Property": "Height", "Value": h.to_string(), "IsRequired": false}]);
    let mut codecs: Vec<Value> = vec![limit("h264", json!([{"Condition": "LessThanEqual", "Property": "VideoBitDepth", "Value": "8", "IsRequired": false}]))];
    codecs.extend(["hevc", "vp9", "av1"].map(|c| limit(c, size.clone())));
    let subs: Vec<Value> = ["srt", "subrip", "ass", "ssa", "vtt", "webvtt"].map(|f| json!({"Format": f, "Method": "External"})).into_iter()
        .chain(["srt", "subrip", "ass", "ssa", "pgssub", "dvdsub", "dvbsub", "mov_text", "vtt"].map(|f| json!({"Format": f, "Method": "Embed"}))).collect();
    json!({
        "Name": "SmartTV OS", "MaxStreamingBitrate": 200_000_000, "MusicStreamingTranscodingBitrate": 320_000,
        "DirectPlayProfiles": [{"Type": "Video", "VideoCodec": direct}, {"Type": "Audio"}, {"Type": "Photo"}],
        "TranscodingProfiles": [{"Type": "Video", "Container": "ts", "Protocol": "hls", "VideoCodec": "h264", "AudioCodec": "aac,ac3,eac3,mp3", "Context": "Streaming", "MaxAudioChannels": "6", "MinSegments": 1, "BreakOnNonKeyFrames": true},
            {"Type": "Audio", "Container": "mp3", "Protocol": "http", "AudioCodec": "mp3", "Context": "Streaming"}],
        "CodecProfiles": codecs,
        "SubtitleProfiles": subs,
    })
}

impl Jellyfin {
    pub async fn connect(config: &Value, c: &Client) -> Result<Self> {
        let s = Self { c: c.clone(), base: base(text(config, "address")), token: text(config, "token").into(), user: text(config, "user").into(), session: Mutex::new(None) };
        s.json(s.get_req("/System/Info/Public")).await?;
        Ok(s)
    }
    fn get_req(&self, p: &str) -> reqwest::RequestBuilder { self.c.http.get(format!("{}{p}", self.base)).header("Authorization", auth(&self.c, &self.token)) }
    fn post(&self, p: &str) -> reqwest::RequestBuilder { self.c.http.post(format!("{}{p}", self.base)).header("Authorization", auth(&self.c, &self.token)) }
    async fn json(&self, r: reqwest::RequestBuilder) -> Result<Value> { json(r).await }

    pub async fn alive(&self) -> bool { self.get_req("/System/Info/Public").send().await.is_ok_and(|r| r.status().is_success()) }
    pub async fn browse(&self, id: &str, offset: u32, limit: u32) -> Result<Page> {
        let user = self.user.as_str();
        if id.is_empty() {
            let v = list(&self.json(self.get_req("/UserViews").query(&[("userId", user)])).await?);
            return Ok(Page { total: v.len(), items: v.into_iter().skip(offset as usize).take(limit as usize).collect() });
        }
        let mut q: Vec<(&str, String)> = vec![("userId", user.into()), ("startIndex", offset.to_string()), ("limit", limit.to_string()), ("fields", FIELDS.into())];
        let view = id.strip_prefix("v.").and_then(|v| v.split_once('.'));
        q.push(("parentId", view.map_or(id, |v| v.1).into()));
        let inside = match view.map(|v| v.0) { Some("movies") => "Movie", Some("tvshows") => "Series", Some("music") => "MusicAlbum", _ => "" };
        if inside.is_empty() { q.push(("sortBy", "ParentIndexNumber,IndexNumber,SortName".into())); }
        else { q.extend([("recursive", "true".into()), ("includeItemTypes", inside.into()), ("sortBy", "SortName".into())]); }
        let j = self.json(self.get_req("/Items").query(&q)).await?;
        Ok(Page { total: j["TotalRecordCount"].as_u64().unwrap_or(0) as usize, items: list(&j) })
    }
    pub async fn get(&self, id: &str) -> Result<Item> {
        let plain = id.strip_prefix("v.").and_then(|v| v.split_once('.')).map_or(id, |v| v.1);
        let mut i = convert(&self.json(self.get_req(&format!("/Items/{}", percent(plain))).query(&[("userId", &self.user)])).await?);
        i.id = id.into();
        Ok(i)
    }
    pub async fn search(&self, q: &str, limit: u32) -> Result<Vec<Item>> {
        Ok(list(&self.json(self.get_req("/Items").query(&[("userId", self.user.as_str()), ("searchTerm", q), ("recursive", "true"), ("limit", &limit.to_string()), ("includeItemTypes", "Movie,Series,Episode,Video,MusicAlbum,Audio")])).await?))
    }
    pub async fn resume(&self) -> Result<Vec<Item>> {
        let q = [("userId", self.user.as_str()), ("limit", "20"), ("fields", FIELDS)];
        let mut v = list(&self.json(self.get_req("/UserItems/Resume").query(&q).query(&[("mediaTypes", "Video")])).await?);
        v.extend(list(&self.json(self.get_req("/Shows/NextUp").query(&q)).await?));
        Ok(v)
    }
    pub async fn playback(&self, id: &str, caps: &Caps) -> Result<Playback> {
        let item = self.get(id).await?;
        let mut p = Playback { headers: [("Authorization".to_string(), auth(&self.c, &self.token))].into(), item, ..Default::default() };
        // Pictures need no sign-in on Jellyfin, and the server also converts formats such as HEIC.
        if p.item.kind == "photo" { p.url = format!("{}/Items/{}/Images/Primary?maxWidth=1920&maxHeight=1080&quality=92", self.base, percent(id)); p.headers.clear(); return Ok(p); }
        let body = json!({"UserId": self.user, "DeviceProfile": device_profile(caps), "MaxStreamingBitrate": 200_000_000, "AutoOpenLiveStream": true, "EnableDirectPlay": true, "EnableDirectStream": true, "EnableTranscoding": true});
        let r = self.json(self.post(&format!("/Items/{}/PlaybackInfo", percent(id))).query(&[("userId", &self.user)]).json(&body)).await?;
        let m = &r["MediaSources"][0];
        if m.is_null() { bail!("{}", match text(&r, "ErrorCode") { "NotAllowed" => "The server does not allow this account to play it.", _ => "The server cannot play this item." }); }
        let media = text(m, "Id");
        let direct = m["SupportsDirectPlay"] == true || m["SupportsDirectStream"] == true && text(m, "TranscodingUrl").is_empty();
        let path = if p.item.kind == "track" { "Audio" } else { "Videos" };
        if direct { p.url = format!("{}/{path}/{id}/stream?static=true&mediaSourceId={}", self.base, percent(media)); }
        else if let Some(u) = m["TranscodingUrl"].as_str() { p.url = format!("{}{u}", self.base); p.converting = true; }
        else { bail!("The server cannot convert this item for this TV."); }
        for s in m["MediaStreams"].as_array().into_iter().flatten().filter(|s| s["Type"] == "Subtitle" && s["DeliveryMethod"] == "External") {
            // When playing the original file, its embedded subtitles are already there.
            if direct && s["IsExternal"] != true { continue; }
            if let Some(u) = s["DeliveryUrl"].as_str() { p.subtitles.push(Subtitle { url: if u.starts_with('/') { format!("{}{u}", self.base) } else { u.into() }, title: text(s, "DisplayTitle").into(), language: text(s, "Language").into() }); }
        }
        *self.session.lock().unwrap() = Some(Session { item: id.into(), media: media.into(), id: text(&r, "PlaySessionId").into(), method: if direct { "DirectPlay" } else { "Transcode" }, started: false });
        Ok(p)
    }
    pub async fn report(&self, id: &str, position: i64, _duration: i64, state: &str) -> Result<()> {
        let s = self.session.lock().unwrap().clone().filter(|s| s.item == id).unwrap_or(Session { item: id.into(), media: id.into(), id: String::new(), method: "DirectPlay", started: true });
        let body = json!({"ItemId": id, "MediaSourceId": s.media, "PlaySessionId": s.id, "PositionTicks": position * TICKS, "IsPaused": state == "paused", "PlayMethod": s.method, "CanSeek": true});
        let end = matches!(state, "stopped" | "finished");
        let path = if end { "/Sessions/Playing/Stopped" } else if s.started { "/Sessions/Playing/Progress" } else { "/Sessions/Playing" };
        self.post(path).json(&body).send().await?.error_for_status()?;
        let mut g = self.session.lock().unwrap();
        if end { *g = None } else if let Some(x) = g.as_mut() { x.started = true }
        Ok(())
    }
    pub fn picture(&self, path: &str, wide: bool) -> reqwest::RequestBuilder { self.get_req(path).query(&[("maxWidth", if wide { "1920" } else { "480" }), ("quality", "85")]) }
}
