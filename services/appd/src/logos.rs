//! Service logos, downloaded once from each service's own site (manifest field "logo").
use crate::catalog::{https_host, LogoSource, Manifest};
use anyhow::{bail, Context, Result};
use std::{fs, hash::{DefaultHasher, Hash, Hasher}, path::{Path, PathBuf}};
use tokio::process::Command;

const TYPES: [&str; 4] = ["svg", "png", "jpg", "webp"];

fn dir() -> PathBuf { common::state_dir().join("logos") }

/// File name without extension. It depends on the address, so a changed address is fetched again.
fn stem(m: &Manifest) -> Option<String> {
    let mut h = DefaultHasher::new();
    m.logo.as_ref()?.sources.hash(&mut h);
    Some(format!("{}-{:08x}", m.id, h.finish() as u32))
}

pub fn path(m: &Manifest) -> Option<PathBuf> {
    let stem = stem(m)?;
    TYPES.iter().map(|t| dir().join(format!("{stem}.{t}"))).find(|p| p.exists())
}

fn kind(data: &[u8]) -> Option<&'static str> {
    if data.starts_with(b"\x89PNG\r\n\x1a\n") { return Some("png"); }
    if data.starts_with(&[0xff, 0xd8, 0xff]) { return Some("jpg"); }
    if data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WEBP") { return Some("webp"); }
    let head = String::from_utf8_lossy(&data[..data.len().min(1024)]).trim_start_matches('\u{feff}').trim_start().to_lowercase();
    ((head.starts_with("<svg") || head.starts_with("<?xml") || head.starts_with("<!--")) && head.contains("<svg")).then_some("svg")
}

/// Value of an attribute in one HTML tag.
fn attribute<'a>(tag: &'a str, name: &str) -> Option<&'a str> {
    let mut rest = tag;
    loop {
        let at = rest.find(name)?;
        let before = rest[..at].chars().last();
        rest = &rest[at + name.len()..];
        let Some(value) = rest.trim_start().strip_prefix('=').map(str::trim_start) else { continue };
        if !before.is_some_and(char::is_whitespace) { continue; }
        let quote = value.chars().next().filter(|c| *c == '"' || *c == '\'')?;
        return value[1..].split(quote).next();
    }
}

fn tags<'a>(html: &'a str, open: &'a str) -> impl Iterator<Item = (usize, &'a str)> {
    html.match_indices(open).filter_map(|(at, _)| Some((at, &html[at..at + html[at..].find('>')? + 1])))
}

/// Address of the page's largest apple-touch-icon.
fn touch_icon(html: &str, page: &str) -> Option<String> {
    let size = |t: &str| attribute(t, "sizes").and_then(|s| s.split('x').next()?.parse::<u32>().ok()).unwrap_or(180);
    let (_, tag) = tags(html, "<link").filter(|(_, t)| attribute(t, "rel").is_some_and(|r| r.starts_with("apple-touch-icon"))).max_by_key(|(_, t)| size(t))?;
    let href = attribute(tag, "href")?.replace("&amp;", "&");
    let (scheme, rest) = page.split_once("://")?;
    let host = rest.split('/').next()?;
    let url = if href.contains("://") { href } else if href.starts_with("//") { format!("{scheme}:{href}") } else if href.starts_with('/') { format!("{scheme}://{host}{href}") } else { return None };
    https_host(&url).map(|_| url)
}

fn inline_svg(html: &str, class: &str) -> Option<String> {
    let (at, tag) = tags(html, "<svg").find(|(_, t)| attribute(t, "class").is_some_and(|c| c.split_whitespace().any(|c| c == class)))?;
    let svg = &html[at..at + html[at..].find("</svg>")? + 6];
    Some(if tag.contains("xmlns=") { svg.into() } else { svg.replacen("<svg", "<svg xmlns=\"http://www.w3.org/2000/svg\"", 1) })
}

async fn download(url: &str, to: &Path) -> Result<Vec<u8>> {
    let proto = if url.starts_with("https:") { "=https" } else { "=http" };
    let status = Command::new("curl")
        .args(["--fail", "--silent", "--location", "--compressed", "--proto", proto, "--proto-redir", proto, "--max-time", "60", "--max-filesize", "8000000", "--output"])
        .arg(to).arg("--").arg(url).status().await?;
    if !status.success() { bail!("download failed"); }
    Ok(fs::read(to)?)
}

async fn get(source: &LogoSource, tmp: &Path) -> Result<Vec<u8>> {
    let data = download(&source.url, tmp).await?;
    if source.find.is_empty() { return Ok(data); }
    let html = String::from_utf8_lossy(&data);
    if let Some(class) = source.find.strip_prefix("svg.") { return Ok(inline_svg(&html, class).context("no such SVG in the page")?.into()); }
    let url = touch_icon(&html, &source.url).context("no icon link in the page")?;
    download(&url, tmp).await
}

pub async fn fetch(m: &Manifest) -> Result<()> {
    let (logo, stem) = (m.logo.as_ref().context("no logo")?, stem(m).context("no logo")?);
    fs::create_dir_all(dir())?;
    let tmp = dir().join(format!(".{}.tmp", m.id));
    let mut result = Err(anyhow::anyhow!("no sources"));
    for source in &logo.sources {
        result = get(source, &tmp).await.and_then(|data| {
            let kind = kind(&data).context("not an image")?;
            fs::write(&tmp, &data)?;
            remove_old(&dir(), &m.id);
            Ok(fs::rename(&tmp, dir().join(format!("{stem}.{kind}")))?)
        });
        if result.is_ok() { break; }
    }
    let _ = fs::remove_file(&tmp);
    result
}

fn remove_old(dir: &Path, id: &str) {
    for e in fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        // "<id>-<8 hex digits>.<type>"
        if name.strip_prefix(id).and_then(|r| r.strip_prefix('-')).and_then(|r| r.split_once('.')).is_some_and(|(h, _)| h.len() == 8 && h.bytes().all(|b| b.is_ascii_hexdigit())) {
            let _ = fs::remove_file(e.path());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{inline_svg, kind, touch_icon};
    #[test]
    fn pages() {
        let html = r#"<head><link rel="icon" href="/f.ico"><link data-x rel="apple-touch-icon" sizes="120x120" href="/a.png"><link rel='apple-touch-icon' sizes='180x180' href='//cdn.example.com/b.png?x=1&amp;y=2'></head>
            <svg class="other"></svg><svg viewBox="0 0 1 1" class="big n-logo"><path d="M0 0"/></svg>"#;
        assert_eq!(touch_icon(html, "https://example.com/en").as_deref(), Some("https://cdn.example.com/b.png?x=1&y=2"));
        assert_eq!(touch_icon(r#"<link rel="apple-touch-icon" href="/a.png">"#, "https://example.com/en").as_deref(), Some("https://example.com/a.png"));
        assert_eq!(inline_svg(html, "n-logo").as_deref(), Some(r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1" class="big n-logo"><path d="M0 0"/></svg>"#));
        assert_eq!(inline_svg(html, "none"), None);
    }
    #[test]
    fn image_types() {
        assert_eq!(kind(b"\x89PNG\r\n\x1a\n..."), Some("png"));
        assert_eq!(kind(b"<?xml version='1.0'?>\n<svg xmlns='x'/>"), Some("svg"));
        assert_eq!(kind(b"<!doctype html><svg/>"), None);
        assert_eq!(kind(b""), None);
    }
}
