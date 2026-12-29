//! Shared by all services: paths, D-Bus errors, atomic JSON files.
use serde::{de::DeserializeOwned, Serialize};
use std::{fs, io::Write, path::{Path, PathBuf}};

/// Errors returned over D-Bus as `org.tvos.Error.*`.
#[derive(Debug, zbus::DBusError)]
#[zbus(prefix = "org.tvos.Error")]
pub enum Error {
    #[zbus(error)]
    ZBus(zbus::Error),
    NotFound(String),
    InvalidArgument(String),
    NotSupported(String),
    Denied(String),
    Failed(String),
}
pub type Result<T> = std::result::Result<T, Error>;

pub fn failed(e: impl std::fmt::Display) -> Error { Error::Failed(e.to_string()) }

/// Persistent state directory; `TVOS_STATE_DIR` overrides it in tests.
pub fn state_dir() -> PathBuf {
    std::env::var_os("TVOS_STATE_DIR").map(Into::into).unwrap_or_else(|| "/var/lib/tvos".into())
}

/// Read-only data shipped in the image; `TVOS_DATA_DIR` overrides it in tests.
pub fn data_dir() -> PathBuf {
    std::env::var_os("TVOS_DATA_DIR").map(Into::into).unwrap_or_else(|| "/usr/share/tvos".into())
}

/// Load a JSON file. A missing or damaged file yields the default, so a bad write never stops a service.
pub fn load_json<T: DeserializeOwned + Default>(path: &Path) -> T {
    match fs::read(path) {
        Ok(b) => serde_json::from_slice(&b).unwrap_or_else(|e| {
            eprintln!("{}: damaged, using defaults: {e}", path.display());
            let _ = fs::rename(path, path.with_extension("damaged"));
            T::default()
        }),
        Err(_) => T::default(),
    }
}

/// Write JSON so that a power cut leaves either the old or the new file.
pub fn save_json<T: Serialize>(path: &Path, value: &T) -> std::io::Result<()> {
    if let Some(d) = path.parent() { fs::create_dir_all(d)?; }
    let tmp = path.with_extension("tmp");
    let mut f = fs::File::create(&tmp)?;
    f.write_all(&serde_json::to_vec_pretty(value)?)?;
    f.sync_all()?;
    fs::rename(&tmp, path)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn json_round_trip_and_damage() {
        let p = std::env::temp_dir().join(format!("tvos-common-{}.json", std::process::id()));
        save_json(&p, &vec![1, 2]).unwrap();
        assert_eq!(load_json::<Vec<i32>>(&p), [1, 2]);
        fs::write(&p, "{nope").unwrap();
        assert!(load_json::<Vec<i32>>(&p).is_empty());
        let _ = fs::remove_file(p.with_extension("damaged"));
    }
}
