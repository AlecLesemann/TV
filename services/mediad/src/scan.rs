//! Finds files, then reads tags and makes thumbnails. The first step makes everything browsable within seconds.
use crate::{caps::Video, db::{File, Probe}, names::{self, Class}};
use serde_json::Value;
use std::{collections::HashSet, os::unix::fs::MetadataExt, path::{Path, PathBuf}, process::Stdio, time::Duration};
use tokio::process::Command;

const MAX_DEPTH: usize = 16;
const MAX_FILES: usize = 200_000;

/// Err means that the source could not be read completely, so nothing may be removed from the library.
pub fn walk(root: &Path) -> std::io::Result<Vec<File>> {
    let mut out = vec![];
    dir(root, root, 0, &mut out)?;
    Ok(out)
}

fn dir(root: &Path, at: &Path, depth: usize, out: &mut Vec<File>) -> std::io::Result<()> {
    let mut names_here: Vec<(String, std::fs::Metadata)> = vec![];
    let mut dirs = vec![];
    let entries = match std::fs::read_dir(at) {
        // One private folder must not hide the rest, but an unreadable root or a lost disk must be noticed.
        Err(e) if depth > 0 && e.kind() == std::io::ErrorKind::PermissionDenied => return Ok(()),
        r => r?,
    };
    for e in entries {
        let e = e?;
        let Ok(name) = e.file_name().into_string() else { continue };
        let t = e.file_type()?;
        if t.is_dir() { if !names::skip_dir(&name) && depth < MAX_DEPTH { dirs.push(e.path()); } }
        else if t.is_file() && !name.starts_with('.') { if let Ok(m) = e.metadata() { names_here.push((name, m)); } }
    }
    let rel = at.strip_prefix(root).unwrap_or(at).to_string_lossy().into_owned();
    let lower: std::collections::HashMap<String, &str> = names_here.iter().map(|(n, _)| (n.to_lowercase(), n.as_str())).collect();
    let art = |bases: &[String]| bases.iter().flat_map(|b| ["jpg", "jpeg", "png", "webp"].map(|e| format!("{b}.{e}"))).find_map(|n| lower.get(&n)).map(|n| at.join(n).to_string_lossy().into_owned()).unwrap_or_default();
    let video_stems: HashSet<String> = names_here.iter().filter(|(n, _)| names::classify(n) == Some(Class::Video)).map(|(n, _)| names::split_ext(n).0.to_lowercase()).collect();
    for (name, m) in &names_here {
        if out.len() >= MAX_FILES { return Ok(()); }
        let Some(class) = names::classify(name) else { continue };
        let stem = names::split_ext(name).0;
        let low = stem.to_lowercase();
        let path = if rel.is_empty() { name.clone() } else { format!("{rel}/{name}") };
        let mut f = File { path: path.clone(), dir: rel.clone(), size: m.size() as i64, mtime: m.mtime(), ..Default::default() };
        match class {
            Class::Video => {
                if m.size() < 300 << 20 && (low == "sample" || low.ends_with("-sample") || low.ends_with(".sample")) { continue; }
                let p = names::parse_video(&path);
                (f.kind, f.title, f.show, f.season, f.episode, f.year) = (p.kind.into(), p.title, p.show, p.season, p.episode, p.year);
                let mut b = vec![low.clone(), format!("{low}-poster"), format!("{low}-thumb")];
                // A folder's artwork describes the video only when it is that video's folder.
                if video_stems.len() == 1 || p.kind == "episode" { b.extend(["poster", "folder", "cover"].map(String::from)); }
                f.poster = art(&b);
                f.backdrop = art(&[format!("{low}-fanart"), "fanart".into(), "backdrop".into()]);
            }
            Class::Audio => { f.kind = "track".into(); f.title = names::clean(stem); f.poster = art(&["cover", "folder", "front", "albumart"].map(String::from)); }
            Class::Photo => { if video_stems.contains(&low) { continue; } f.kind = "photo".into(); f.title = stem.into(); f.backdrop = at.join(name).to_string_lossy().into_owned(); }
        }
        out.push(f);
    }
    dirs.sort();
    for d in dirs { dir(root, &d, depth + 1, out)?; }
    Ok(())
}

/// Media tools run at the lowest priority and may not hang: files can be damaged or on a slow disk.
async fn run(program: &str, args: &[&std::ffi::OsStr], secs: u64) -> Option<Vec<u8>> {
    let mut c = Command::new("nice");
    c.args(["-n", "19", program]).args(args).stdin(Stdio::null()).stderr(Stdio::null()).kill_on_drop(true);
    match tokio::time::timeout(Duration::from_secs(secs), c.output()).await { Ok(Ok(o)) if o.status.success() => Some(o.stdout), _ => None }
}

fn tag<'a>(j: &'a Value, names: &[&str]) -> &'a str {
    let sets = [&j["format"]["tags"], &j["streams"][0]["tags"]];
    sets.iter().filter_map(|t| t.as_object()).flat_map(|o| o.iter()).find(|(k, v)| names.iter().any(|n| k.eq_ignore_ascii_case(n)) && v.as_str().is_some_and(|s| !s.trim().is_empty()))
        .and_then(|(_, v)| v.as_str()).map(str::trim).unwrap_or("")
}

pub fn parse_probe(j: &Value) -> (Probe, bool) {
    let streams = j["streams"].as_array().cloned().unwrap_or_default();
    let is_art = |s: &Value| s["disposition"]["attached_pic"] == 1;
    let video = streams.iter().find(|s| s["codec_type"] == "video" && !is_art(s));
    let num = |s: &str| s.split('/').next().and_then(|n| n.trim().parse::<i64>().ok());
    let year = tag(j, &["date", "year", "originalyear"]).get(..4).and_then(|y| y.parse().ok()).filter(|y| (1000..3000).contains(y));
    let mut p = Probe {
        duration_ms: j["format"]["duration"].as_str().and_then(|d| d.parse::<f64>().ok()).map_or(0, |d| (d * 1000.0) as i64),
        title: tag(j, &["title"]).into(), artist: tag(j, &["artist"]).into(), album: tag(j, &["album"]).into(),
        album_artist: tag(j, &["album_artist", "albumartist"]).into(), track: num(tag(j, &["track"])), year, ..Default::default()
    };
    // Albums on several discs keep their order.
    if let (Some(t), Some(d)) = (p.track, num(tag(j, &["disc"]))) { p.track = Some(d * 1000 + t); }
    if let Some(v) = video {
        let rate = v["avg_frame_rate"].as_str().and_then(|r| r.split_once('/')).and_then(|(a, b)| Some(a.parse::<f64>().ok()? / b.parse::<f64>().ok()?)).filter(|f| f.is_finite()).unwrap_or(0.0);
        let fmt = v["pix_fmt"].as_str().unwrap_or("");
        let bits = if fmt.contains("p12") { 12 } else if fmt.contains("p10") { 10 } else { 8 };
        let i = Video { codec: v["codec_name"].as_str().unwrap_or("").into(), width: v["width"].as_i64().unwrap_or(0), height: v["height"].as_i64().unwrap_or(0), fps: rate, bits };
        p.height = Some(i.height);
        p.video = serde_json::to_string(&i).unwrap_or_default();
    }
    (p, streams.iter().any(is_art))
}

/// Reads one file. `thumb` is where its thumbnail goes; it is made unless `has_poster`.
pub async fn probe(path: &Path, kind: &str, thumb: &Path, has_poster: bool) -> Probe {
    let file = path.as_os_str();
    let mut p = Probe::default();
    let mut art = false;
    if kind == "photo" {
        let q = path.to_path_buf();
        p.taken = tokio::task::spawn_blocking(move || taken(&q)).await.unwrap_or(0);
    } else {
        let args: Vec<&std::ffi::OsStr> = ["-v", "error", "-print_format", "json", "-show_format", "-show_streams"].iter().map(|s| s.as_ref()).chain([file]).collect();
        if let Some(j) = run("ffprobe", &args, 30).await.and_then(|o| serde_json::from_slice::<Value>(&o).ok()) { (p, art) = parse_probe(&j); }
    }
    if has_poster || (kind == "track" && !art) || (p.duration_ms == 0 && kind != "photo" && !art) { return p; }
    let tmp = thumb.with_extension("tmp.jpg");
    let seek = format!("{:.1}", (p.duration_ms as f64 / 1000.0 * 0.2).min(600.0));
    let mut a: Vec<&std::ffi::OsStr> = ["-v", "error", "-y"].iter().map(|s| s.as_ref()).collect();
    // Embedded cover art is a video stream without a timeline.
    if !matches!(kind, "track" | "photo") && !art { a.extend(["-ss", &seek].map(std::ffi::OsStr::new)); }
    a.extend(["-i".as_ref(), file]);
    let map = if art { "0:v:disp:attached_pic" } else { "0:v:0" };
    a.extend(["-map", map, "-an", "-sn", "-frames:v", "1", "-vf", "scale='min(640,iw)':-2", "-q:v", "4"].map(std::ffi::OsStr::new));
    a.push(tmp.as_os_str());
    if run("ffmpeg", &a, 60).await.is_some() && tmp.metadata().is_ok_and(|m| m.len() > 0) && std::fs::rename(&tmp, thumb).is_ok() {
        p.poster = thumb.to_string_lossy().into_owned();
    }
    let _ = std::fs::remove_file(&tmp);
    p
}

/// When a photo was taken, 0 when it does not say.
fn taken(path: &Path) -> i64 {
    let read = || -> Option<i64> {
        let mut r = std::io::BufReader::new(std::fs::File::open(path).ok()?);
        let e = exif::Reader::new().read_from_container(&mut r).ok()?;
        let f = e.get_field(exif::Tag::DateTimeOriginal, exif::In::PRIMARY)?;
        let exif::Value::Ascii(v) = &f.value else { return None };
        Some(unix(std::str::from_utf8(v.first()?).ok()?))
    };
    read().unwrap_or(0)
}

/// Unix time of "2024-05-01T10:20:30..." or "2024:05:01 10:20:30", 0 when it is not a date. Used for ordering only.
pub fn unix(s: &str) -> i64 {
    let n: Vec<i64> = s.get(..19).unwrap_or("").split(|c: char| !c.is_ascii_digit()).filter_map(|p| p.parse().ok()).collect();
    let [y, m, d, h, min, sec] = n[..] else { return 0 };
    if y < 1900 || !(1..=12).contains(&m) || !(1..=31).contains(&d) { return 0; }
    // Days since 1970 (Howard Hinnant's algorithm).
    let (y, m) = if m <= 2 { (y - 1, m + 9) } else { (y, m - 3) };
    let (era, yoe) = (y / 400, y % 400);
    let days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + (153 * m + 2) / 5 + d - 1 - 719468;
    days * 86400 + h * 3600 + min * 60 + sec
}

/// Deletes thumbnails that nothing refers to, and downloaded posters that have not been used for 60 days.
pub fn prune(dir: &Path, used: &HashSet<String>) {
    let old = std::time::SystemTime::now() - Duration::from_secs(60 * 86400);
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let p: PathBuf = e.path();
        let stale = if e.file_name().to_string_lossy().starts_with("r-") { e.metadata().and_then(|m| m.modified()).is_ok_and(|m| m < old) } else { !used.contains(&*p.to_string_lossy()) };
        if stale { let _ = std::fs::remove_file(p); }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn walk_classifies_and_finds_artwork() {
        let r = std::env::temp_dir().join(format!("tvos-scan-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&r);
        for f in ["Film (2001)/film.mkv", "Film (2001)/poster.jpg", "Film (2001)/fanart.jpg", "Pics/a.jpg", "Pics/.hidden.jpg", ".trash/x.mkv", "Music/01 Song.mp3", "Music/Folder.JPG", "clip-sample.mkv", "readme.txt"] {
            let p = r.join(f); std::fs::create_dir_all(p.parent().unwrap()).unwrap(); std::fs::write(p, "x").unwrap();
        }
        std::os::unix::fs::symlink(&r, r.join("loop")).unwrap();
        let mut v = walk(&r).unwrap();
        v.sort_by(|a, b| a.path.cmp(&b.path));
        assert_eq!(v.iter().map(|f| f.path.as_str()).collect::<Vec<_>>(), ["Film (2001)/film.mkv", "Music/01 Song.mp3", "Pics/a.jpg"]);
        assert!(v[0].poster.ends_with("poster.jpg") && v[0].backdrop.ends_with("fanart.jpg") && v[1].poster.ends_with("Folder.JPG"));
        assert!(walk(&r.join("missing")).is_err());
        std::fs::remove_dir_all(r).unwrap();
    }
    #[test]
    fn dates() {
        assert_eq!(unix("2024-03-01T00:00:01.123Z"), 1709251201);
        assert_eq!(unix("1970:01:02 00:00:00"), 86400);
        assert_eq!((unix(""), unix("0000:00:00 00:00:00"), unix("été")), (0, 0, 0));
    }
    #[test]
    fn probe_output() {
        let j = serde_json::json!({"format":{"duration":"12.5","tags":{"TITLE":"T","ARTIST":"A","track":"3/10","disc":"2","date":"1999-01-01"}},
            "streams":[{"codec_type":"video","codec_name":"hevc","width":3840,"height":2160,"avg_frame_rate":"24000/1001","pix_fmt":"yuv420p10le"},{"codec_type":"video","disposition":{"attached_pic":1}}]});
        let (p, art) = parse_probe(&j);
        assert!(art);
        assert_eq!((p.duration_ms, p.title.as_str(), p.track, p.year), (12500, "T", Some(2003), Some(1999)));
        let v: Video = serde_json::from_str(&p.video).unwrap();
        assert_eq!((v.bits, v.fps.round() as i64), (10, 24));
    }
}
