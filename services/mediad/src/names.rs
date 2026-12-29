//! What a file is, judged from its path. No I/O.
use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};

const VIDEO: &[&str] = &["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "mts", "mpg", "mpeg", "wmv", "flv", "vob", "ogv", "3gp", "divx", "asf"];
const AUDIO: &[&str] = &["mp3", "flac", "m4a", "aac", "ogg", "oga", "opus", "wav", "wma", "aiff", "aif", "ape", "wv", "alac", "mka"];
const PHOTO: &[&str] = &["jpg", "jpeg", "png", "webp", "gif", "bmp", "tif", "tiff", "heic", "heif", "avif"];
/// Artwork that belongs to other media and is not a photo.
const ART: &[&str] = &["poster", "folder", "cover", "fanart", "backdrop", "banner", "landscape", "logo", "thumb", "albumart", "front"];

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Class { Video, Audio, Photo }

pub fn split_ext(name: &str) -> (&str, String) {
    match name.rsplit_once('.') { Some((s, e)) if !s.is_empty() => (s, e.to_lowercase()), _ => (name, String::new()) }
}

pub fn classify(name: &str) -> Option<Class> {
    let (stem, ext) = split_ext(name);
    let e = ext.as_str();
    if VIDEO.contains(&e) { return Some(Class::Video); }
    if AUDIO.contains(&e) { return Some(Class::Audio); }
    if PHOTO.contains(&e) {
        let s = stem.to_lowercase();
        let art = ART.iter().any(|a| s == *a || s.ends_with(&format!("-{a}"))) || s.starts_with("albumart");
        return (!art).then_some(Class::Photo);
    }
    None
}

/// Folders that never hold the user's media.
pub fn skip_dir(name: &str) -> bool {
    name.starts_with('.') || name.starts_with('$') || matches!(name, "System Volume Information" | "lost+found" | "@eaDir" | "#recycle")
}

#[derive(Debug, Default, PartialEq, Clone)]
pub struct Parsed { pub kind: &'static str, pub title: String, pub year: Option<i64>, pub show: String, pub season: Option<i64>, pub episode: Option<i64> }

/// `rel` is the path inside the source, separated by '/'.
pub fn parse_video(rel: &str) -> Parsed {
    let mut parts: Vec<&str> = rel.split('/').collect();
    let stem = split_ext(parts.pop().unwrap_or("")).0;
    if let Some((at, end, season, episode)) = find_episode(stem) {
        let mut show = clean(&stem[..at]);
        // "Show/Season 1/S01E02 Title.mkv" carries the show name in the folder.
        if show.is_empty() { show = parts.iter().rev().find(|p| season_dir(p).is_none()).map(|p| clean(p)).unwrap_or_default(); }
        let (show_title, _) = split_year(&show);
        let rest = clean(cut_tags(&stem[end..]));
        let title = if rest.is_empty() { format!("Episode {episode}") } else { rest };
        if !show.is_empty() { return Parsed { kind: "episode", title, show: show_title, season: Some(season), episode: Some(episode), year: None }; }
    }
    // "Show/Season 1/02 - Title.mkv"
    if let Some(season) = parts.last().and_then(|p| season_dir(p)) {
        let digits: String = stem.chars().take_while(char::is_ascii_digit).collect();
        if let (Ok(ep), Some(show), 1..=3) = (digits.parse(), parts.iter().rev().nth(1), digits.len()) {
            let rest = clean(cut_tags(&stem[digits.len()..]));
            let title = if rest.is_empty() { format!("Episode {ep}") } else { rest };
            return Parsed { kind: "episode", title, show: split_year(&clean(show)).0, season: Some(season), episode: Some(ep), year: None };
        }
    }
    let (title, year) = split_year(&clean(stem));
    if year.is_some() { return Parsed { kind: "movie", title, year, ..Default::default() }; }
    // The folder often has the better name: "Film (2019)/film-1080p.mkv".
    if let Some((t, Some(y))) = parts.last().map(|p| split_year(&clean(p))) {
        return Parsed { kind: "movie", title: t, year: Some(y), ..Default::default() };
    }
    let in_movies = parts.iter().any(|p| matches!(p.to_lowercase().as_str(), "movies" | "films" | "movie" | "film"));
    Parsed { kind: if in_movies { "movie" } else { "video" }, title: clean(cut_tags(stem)), ..Default::default() }
}

fn season_dir(name: &str) -> Option<i64> {
    let l = name.to_lowercase();
    if l == "specials" { return Some(0); }
    let r = l.strip_prefix("season").or_else(|| l.strip_prefix("series")).or_else(|| l.strip_prefix('s'))?;
    r.trim_matches([' ', '_', '.', '-']).parse().ok()
}

/// Finds S01E02, s1.e2 or 1x02. Returns (start, end, season, episode) in bytes.
fn find_episode(s: &str) -> Option<(usize, usize, i64, i64)> {
    let b = s.as_bytes();
    let num = |mut i: usize, max: usize| { let a = i; while i < b.len() && i - a < max && b[i].is_ascii_digit() { i += 1; } (i > a).then(|| (s[a..i].parse::<i64>().unwrap(), i)) };
    for i in 0..b.len() {
        if i > 0 && b[i - 1].is_ascii_alphanumeric() { continue; }
        if b[i].eq_ignore_ascii_case(&b's') {
            if let Some((season, mut j)) = num(i + 1, 4) {
                while j < b.len() && matches!(b[j], b' ' | b'.' | b'_' | b'-') { j += 1; }
                if j < b.len() && b[j].eq_ignore_ascii_case(&b'e') {
                    if let Some((ep, mut end)) = num(j + 1, 4) {
                        // Double episodes: S01E01E02, S01E01-E02.
                        loop {
                            let mut k = end;
                            if k < b.len() && b[k] == b'-' { k += 1; }
                            if k < b.len() && b[k].eq_ignore_ascii_case(&b'e') { if let Some((_, e)) = num(k + 1, 4) { end = e; continue; } }
                            break;
                        }
                        return Some((i, end, season, ep));
                    }
                }
            }
        }
        if let Some((season, j)) = num(i, 2) {
            if j < b.len() && b[j].eq_ignore_ascii_case(&b'x') {
                if let Some((ep, end)) = num(j + 1, 3) {
                    if end - j > 2 && b.get(end).is_none_or(|c| !c.is_ascii_alphanumeric()) { return Some((i, end, season, ep)); }
                }
            }
        }
    }
    None
}

/// Everything from the first release tag on is noise.
fn cut_tags(s: &str) -> &str {
    const TAGS: &[&str] = &["2160p", "1080p", "1080i", "720p", "576p", "480p", "4k", "uhd", "bluray", "blu-ray", "bdrip", "brrip", "web-dl", "webdl", "webrip", "hdtv", "dvdrip", "x264", "x265", "h264", "h265", "hevc", "xvid", "remux", "hdr", "hdr10", "proper", "repack"];
    let l = s.to_ascii_lowercase();
    let b = l.as_bytes();
    let hit = TAGS.iter().filter_map(|t| l.match_indices(t).map(|(i, _)| i)
        .find(|&i| i > 0 && !b[i - 1].is_ascii_alphanumeric() && b.get(i + t.len()).is_none_or(|c| !c.is_ascii_alphanumeric()))).min();
    hit.map_or(s, |i| &s[..i])
}

/// "Film 2019 ..." or "Film (2019)": the title and the year. A leading year is part of the title.
fn split_year(s: &str) -> (String, Option<i64>) {
    let b = s.as_bytes();
    let mut found = None;
    for i in 1..b.len().saturating_sub(3) {
        if b[i..i + 4].iter().all(u8::is_ascii_digit) && !b[i - 1].is_ascii_alphanumeric() && b.get(i + 4).is_none_or(|c| !c.is_ascii_alphanumeric()) {
            let y: i64 = s[i..i + 4].parse().unwrap();
            let bracketed = b[i - 1] == b'(' || b[i - 1] == b'[';
            if (1900..=2099).contains(&y) { found = Some((i, y)); if bracketed { break; } }
        }
    }
    match found {
        Some((i, y)) => { let t = s[..i].trim_end_matches([' ', '(', '[', '-']).trim().to_string(); if t.is_empty() { (s.into(), None) } else { (t, Some(y)) } }
        None => (s.into(), None),
    }
}

/// Dots and underscores to spaces, no surrounding punctuation.
pub fn clean(s: &str) -> String {
    let spaced = if s.contains(' ') { s.replace('_', " ") } else { s.replace(['.', '_'], " ") };
    spaced.split_whitespace().collect::<Vec<_>>().join(" ").trim_matches([' ', '-', '.', '_']).to_string()
}

/// Lower case without accents, for matching.
pub fn fold(s: &str) -> String { s.nfd().filter(|c| !is_combining_mark(*c)).flat_map(char::to_lowercase).collect() }

/// Sort key: folded, without a leading article, numbers padded so that 2 sorts before 10.
pub fn sort_key(s: &str) -> String {
    let f = fold(s);
    let f = ["the ", "a ", "an "].iter().find_map(|a| f.strip_prefix(a)).unwrap_or(&f);
    let (mut out, mut digits) = (String::new(), String::new());
    for c in f.chars().chain(['\0']) {
        if c.is_ascii_digit() { digits.push(c); continue; }
        if !digits.is_empty() { out += &format!("{digits:0>8}"); digits.clear(); }
        if c != '\0' { out.push(c); }
    }
    out
}

/// Age for a content rating, None when it is unknown.
pub fn rating_age(r: &str) -> Option<u32> {
    let r = r.trim().to_uppercase();
    let r = r.rsplit('/').next().unwrap_or("").trim(); // "ca/14A" as Plex writes it
    Some(match r {
        "G" | "TV-Y" | "TV-G" | "C" | "U" | "E" | "ALL" => 0,
        "TV-Y7" | "TV-Y7-FV" | "C8" => 7,
        "PG" | "TV-PG" => 8,
        "12" | "12A" => 12,
        "PG-13" => 13,
        "14A" | "TV-14" | "14+" | "14" => 14,
        "15" => 15,
        "16" | "16+" => 16,
        "R" | "TV-MA" => 17,
        "18A" | "18+" | "18" | "NC-17" | "X" | "A" => 18,
        _ => return r.trim_end_matches('+').parse().ok().filter(|a| *a <= 21),
    })
}

/// Stable across runs and machines (FNV-1a).
pub fn hash(s: &str) -> String {
    format!("{:016x}", s.bytes().fold(0xcbf29ce484222325u64, |h, b| (h ^ b as u64).wrapping_mul(0x100000001b3)))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn ep(p: &str) -> (String, i64, i64, String) { let v = parse_video(p); assert_eq!(v.kind, "episode", "{p}: {v:?}"); (v.show, v.season.unwrap(), v.episode.unwrap(), v.title) }
    #[test]
    fn episodes() {
        let e = |a: &str, s, n, t: &str| (a.to_string(), s, n, t.to_string());
        assert_eq!(ep("Some.Show.S02E05.The.Title.1080p.WEB-DL.x264.mkv"), e("Some Show", 2, 5, "The Title"));
        assert_eq!(ep("Shows/My Show (2011)/Season 1/S01E02 - Pilot.mkv"), e("My Show", 1, 2, "Pilot"));
        assert_eq!(ep("My Show 3x07.avi"), e("My Show", 3, 7, "Episode 7"));
        assert_eq!(ep("Show/Season 02/03 - Third.mp4"), e("Show", 2, 3, "Third"));
        assert_eq!(ep("Show.S01E01-E02.Double.mkv"), e("Show", 1, 1, "Double"));
    }
    #[test]
    fn movies() {
        let m = |p: &str| { let v = parse_video(p); (v.kind, v.title, v.year) };
        assert_eq!(m("A.Film.2019.2160p.HEVC.mkv"), ("movie", "A Film".into(), Some(2019)));
        assert_eq!(m("Film: Part 2 (1999).mp4"), ("movie", "Film: Part 2".into(), Some(1999)));
        assert_eq!(m("2012 (2009).mkv"), ("movie", "2012".into(), Some(2009)));
        assert_eq!(m("Good Name (2001)/gn-1080p.mkv"), ("movie", "Good Name".into(), Some(2001)));
        assert_eq!(m("Movies/Untagged.mkv"), ("movie", "Untagged".into(), None));
        assert_eq!(m("birthday_party.mov"), ("video", "birthday party".into(), None));
        assert_eq!(m("clip 1920x1080.mp4").0, "video");
        assert_eq!(m("Été à Montréal.mp4"), ("video", "Été à Montréal".into(), None));
    }
    #[test]
    fn classes_and_keys() {
        assert_eq!(classify("a.MKV"), Some(Class::Video));
        assert_eq!(classify("poster.jpg"), None);
        assert_eq!(classify("Film-fanart.jpg"), None);
        assert_eq!(classify("IMG_1.HEIC"), Some(Class::Photo));
        assert_eq!(classify("notes.txt"), None);
        assert!(sort_key("Part 2") < sort_key("Part 10"));
        assert_eq!(sort_key("The Été"), "ete");
        assert_eq!(rating_age("ca/14A"), Some(14));
        assert_eq!(rating_age("NR"), None);
    }
}
