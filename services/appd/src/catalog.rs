//! App manifests (interfaces/schema/app-manifest.json).
use anyhow::{bail, ensure, Context, Result};
use serde::Deserialize;
use serde_json::{Map, Value};
use std::{collections::BTreeMap, fs, path::{Path, PathBuf}};

#[derive(Clone, Copy, Debug, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Kind { Native, Web, Flatpak, Runtime }

/// A logo we may not redistribute, so the TV gets it from the service itself. Sources are tried in order.
#[derive(Clone, Debug, Deserialize)]
pub struct Logo {
    pub sources: Vec<LogoSource>,
    /// Background that suits the logo; replaces the manifest's color.
    #[serde(default)] pub color: String,
    /// The image has a background of its own, so it covers the tile like a banner.
    #[serde(default)] pub fill: bool,
}

#[derive(Clone, Debug, Deserialize, Hash)]
pub struct LogoSource {
    pub url: String,
    /// Empty when the address is the image. Otherwise it is a page: "apple-touch-icon" follows that link in it, and
    /// "svg.NAME" takes the inline SVG with that class.
    #[serde(default)] pub find: String,
}

fn yes() -> bool { true }

#[derive(Clone, Debug, Deserialize)]
pub struct Manifest {
    pub id: String,
    pub name: String,
    pub kind: Kind,
    pub category: String,
    #[serde(default)] pub description: String,
    #[serde(default)] pub exec: Vec<String>,
    #[serde(default)] pub url: String,
    #[serde(default)] pub user_agent: String,
    #[serde(default, rename = "ref")] pub flatpak_ref: String,
    #[serde(default)] pub icon: String,
    #[serde(default)] pub banner: String,
    #[serde(default)] pub keymap: String,
    #[serde(default)] pub preinstalled: bool,
    #[serde(default = "yes")] pub removable: bool,
    #[serde(default)] pub hidden: bool,
    /// The hidden web app that a native app plays its titles in.
    #[serde(default)] pub companion: String,
    #[serde(default)] pub search_url: String,
    #[serde(default)] pub logo: Option<Logo>,
    /// The manifest as written, passed through to clients.
    #[serde(skip)] pub raw: Map<String, Value>,
    #[serde(skip)] pub dir: PathBuf,
}

pub fn valid_id(id: &str) -> bool {
    id.starts_with(|c: char| c.is_ascii_lowercase() || c.is_ascii_digit())
        && id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '.' || c == '-')
}

/// Host of an https URL, or None. (http is accepted for loopback, which tests use.)
pub fn https_host(url: &str) -> Option<String> {
    let (rest, secure) = match url.strip_prefix("https://") {
        Some(r) => (r, true),
        None => (url.strip_prefix("http://")?, false),
    };
    let authority = rest.split(['/', '?', '#', '\\']).next()?;
    if authority.contains('@') || url.chars().any(|c| c.is_control() || c.is_whitespace()) { return None; }
    let host = authority.split(':').next()?.to_ascii_lowercase();
    (!host.is_empty() && (secure || host == "127.0.0.1" || host == "localhost" || host.ends_with(".localhost"))).then_some(host)
}

impl Manifest {
    pub fn parse(text: &str, dir: &Path) -> Result<Self> {
        let raw: Map<String, Value> = serde_json::from_str(text)?;
        let mut m: Manifest = serde_json::from_value(Value::Object(raw.clone()))?;
        ensure!(valid_id(&m.id), "invalid id {:?}", m.id);
        ensure!(dir.file_name().is_some_and(|d| d == m.id.as_str()), "folder name differs from id {:?}", m.id);
        match m.kind {
            Kind::Native => ensure!(m.exec.first().is_some_and(|e| e.starts_with('/')), "exec must start with an absolute path"),
            Kind::Web => ensure!(https_host(&m.url).is_some(), "url must be https"),
            Kind::Flatpak => ensure!(m.flatpak_ref.starts_with(|c: char| c.is_ascii_alphabetic()) && m.flatpak_ref.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c)), "ref is missing or malformed"),
            Kind::Runtime => {}
        }
        if let Some(l) = &m.logo { ensure!(!l.sources.is_empty() && l.sources.iter().all(|s| https_host(&s.url).is_some()), "logo url must be https"); }
        if m.keymap.is_empty() { m.keymap = "native".into(); }
        if !["native", "web"].contains(&m.keymap.as_str()) { bail!("unknown keymap {:?}", m.keymap); }
        m.raw = raw;
        m.dir = dir.to_owned();
        Ok(m)
    }

    fn file(&self, name: &str) -> Option<String> {
        (!name.is_empty() && !name.contains('/')).then(|| self.dir.join(name)).filter(|p| p.exists()).map(|p| p.to_string_lossy().into())
    }
    pub fn icon_path(&self) -> Option<String> { self.file(&self.icon) }
    pub fn banner_path(&self) -> Option<String> { self.file(&self.banner) }

    /// Whether a deep link belongs to this web app's own site.
    pub fn owns_url(&self, url: &str) -> bool {
        let (Some(own), Some(host)) = (https_host(&self.url), https_host(url)) else { return false };
        let own = own.strip_prefix("www.").unwrap_or(&own);
        host == own || host.ends_with(&format!(".{own}"))
    }
}

/// Reads every `<dir>/<id>/manifest.json`. A broken manifest is reported and skipped.
pub fn load(dir: &Path) -> BTreeMap<String, Manifest> {
    let mut apps = BTreeMap::new();
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = entry.path().join("manifest.json");
        if !path.exists() { continue; }
        match fs::read_to_string(&path).map_err(Into::into).and_then(|t| Manifest::parse(&t, &entry.path())).with_context(|| path.display().to_string()) {
            Ok(m) => { apps.insert(m.id.clone(), m); }
            Err(e) => eprintln!("skipping manifest: {e:#}"),
        }
    }
    apps
}

#[cfg(test)]
mod tests {
    use super::*;
    fn web(url: &str) -> Result<Manifest> {
        Manifest::parse(&format!(r#"{{"id":"x","name":"X","kind":"web","category":"video","url":"{url}","later":1}}"#), Path::new("/a/x"))
    }
    #[test]
    fn urls() {
        assert!(web("http://example.com").is_err());
        assert!(web("file:///etc/passwd").is_err());
        let m = web("https://www.example.com/tv").unwrap();
        assert!(m.owns_url("https://www.example.com/watch?v=1"));
        assert!(m.owns_url("https://m.example.com"));
        for bad in ["https://example.com.evil.net", "https://evil.net/example.com", "http://example.com", "https://example.com@evil.net", "https://evil.net\\\\.example.com", "javascript:1", "--flag"] {
            assert!(!m.owns_url(bad), "{bad}");
        }
        assert_eq!(m.raw["later"], 1);
    }
    #[test]
    fn ids() {
        assert!(valid_id("org.example.app-1"));
        for bad in ["", "../x", "A", "-x", "a/b", "a b"] { assert!(!valid_id(bad)); }
    }
    #[test]
    fn shipped_catalogue_is_valid() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../apps/catalog");
        let count = fs::read_dir(&dir).unwrap().flatten().filter(|e| e.path().is_dir()).count();
        let apps = load(&dir);
        assert_eq!(apps.len(), count);
        for m in apps.values() {
            assert!(m.icon_path().is_some() && m.banner_path().is_some(), "{} needs an icon and a banner", m.id);
            assert!(!m.description.is_empty());
            let site = apps.get(&m.companion).unwrap_or(m);
            assert!(m.companion.is_empty() || (site.id == m.companion && site.hidden && site.kind == Kind::Web), "{}", m.id);
            assert!(m.search_url.is_empty() || (m.search_url.contains("{query}") && site.owns_url(&m.search_url)), "{}", m.id);
        }
    }
}
