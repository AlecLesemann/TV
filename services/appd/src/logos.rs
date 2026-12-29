//! Service logos, downloaded once from each service's own site (manifest field "logo").
use crate::catalog::Manifest;
use anyhow::{bail, Context, Result};
use std::{fs, hash::{DefaultHasher, Hash, Hasher}, path::{Path, PathBuf}};
use tokio::process::Command;

const TYPES: [&str; 4] = ["svg", "png", "jpg", "webp"];

fn dir() -> PathBuf { common::state_dir().join("logos") }

/// File name without extension. It depends on the address, so a changed address is fetched again.
fn stem(m: &Manifest) -> Option<String> {
    let mut h = DefaultHasher::new();
    m.logo.as_ref()?.url.hash(&mut h);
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

pub async fn fetch(m: &Manifest) -> Result<()> {
    let (logo, stem) = (m.logo.as_ref().context("no logo")?, stem(m).context("no logo")?);
    let proto = if logo.url.starts_with("https:") { "=https" } else { "=http" };
    fs::create_dir_all(dir())?;
    let tmp = dir().join(format!(".{}.tmp", m.id));
    let done = Command::new("curl")
        .args(["--fail", "--silent", "--location", "--proto", proto, "--proto-redir", proto, "--max-time", "60", "--max-filesize", "4000000", "--output"])
        .arg(&tmp).arg("--").arg(&logo.url).status().await?;
    let result = (|| {
        if !done.success() { bail!("download failed"); }
        let kind = kind(&fs::read(&tmp)?).context("not an image")?;
        remove_old(&dir(), &m.id);
        Ok(fs::rename(&tmp, dir().join(format!("{stem}.{kind}")))?)
    })();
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
    use super::kind;
    #[test]
    fn image_types() {
        assert_eq!(kind(b"\x89PNG\r\n\x1a\n..."), Some("png"));
        assert_eq!(kind(b"<?xml version='1.0'?>\n<svg xmlns='x'/>"), Some("svg"));
        assert_eq!(kind(b"<!doctype html><svg/>"), None);
        assert_eq!(kind(b""), None);
    }
}
