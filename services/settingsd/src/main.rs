//! tvos-settingsd. So far: Settings1. See interfaces/dbus for the other names it will own.
use common::{load_json, save_json, state_dir, Error, Result};
use serde::Deserialize;
use serde_json::{Map, Value};
use std::{collections::BTreeMap, path::PathBuf};
use zbus::{interface, object_server::SignalEmitter};

const REGISTRY: &str = include_str!("../../../interfaces/settings-keys.json");

#[derive(Deserialize)]
struct Key {
    #[serde(rename = "type")]
    kind: String,
    default: Value,
    scope: String,
    min: Option<f64>,
    max: Option<f64>,
    #[serde(rename = "enum")]
    allowed: Option<Vec<Value>>,
}

struct Settings {
    registry: BTreeMap<String, Key>,
    values: Map<String, Value>,
    profile: String,
    path: PathBuf,
}

impl Settings {
    fn open(path: PathBuf) -> Self {
        Self { registry: serde_json::from_str(REGISTRY).expect("settings-keys.json"), values: load_json(&path), profile: "default".into(), path }
    }
    fn key(&self, name: &str) -> Result<&Key> {
        self.registry.get(name).ok_or_else(|| Error::NotFound(format!("unknown setting {name}")))
    }
    fn slot(&self, name: &str) -> Result<String> {
        Ok(if self.key(name)?.scope == "profile" { format!("{}/{name}", self.profile) } else { name.into() })
    }
    fn read(&self, name: &str) -> Result<Value> {
        let k = self.key(name)?;
        Ok(self.values.get(&self.slot(name)?).filter(|v| check(k, v).is_ok()).unwrap_or(&k.default).clone())
    }
    /// Returns whether the value changed.
    fn write(&mut self, name: &str, value: Option<Value>) -> Result<bool> {
        if let Some(v) = &value { check(self.key(name)?, v).map_err(Error::InvalidArgument)?; }
        let before = self.read(name)?;
        let slot = self.slot(name)?;
        match value { Some(v) => self.values.insert(slot, v), None => self.values.remove(&slot) };
        save_json(&self.path, &self.values).map_err(common::failed)?;
        Ok(self.read(name)? != before)
    }
}

fn check(k: &Key, v: &Value) -> std::result::Result<(), String> {
    let ok = match k.kind.as_str() {
        "boolean" => v.is_boolean(),
        "string" => v.is_string(),
        "integer" => v.is_i64(),
        "number" => v.is_number(),
        "array" => v.is_array(),
        _ => false,
    };
    if !ok { return Err(format!("expected {}", k.kind)); }
    if let Some(n) = v.as_f64() {
        if k.min.is_some_and(|m| n < m) || k.max.is_some_and(|m| n > m) { return Err("out of range".into()); }
    }
    if k.allowed.as_ref().is_some_and(|a| !a.contains(v)) { return Err("not an allowed value".into()); }
    Ok(())
}

#[interface(name = "org.tvos.Settings1")]
impl Settings {
    fn get(&self, key: &str) -> Result<String> { Ok(self.read(key)?.to_string()) }

    fn get_all(&self, prefix: &str) -> Result<String> {
        let m: Map<String, Value> = self.registry.keys().filter(|k| k.starts_with(prefix)).map(|k| (k.clone(), self.read(k).unwrap())).collect();
        Ok(Value::Object(m).to_string())
    }

    async fn set(&mut self, key: &str, value: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        let v = serde_json::from_str(value).map_err(|x| Error::InvalidArgument(x.to_string()))?;
        if self.write(key, Some(v))? { Self::changed(&e, key, &self.read(key)?.to_string()).await?; }
        Ok(())
    }

    async fn reset(&mut self, key: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        if self.write(key, None)? { Self::changed(&e, key, &self.read(key)?.to_string()).await?; }
        Ok(())
    }

    #[zbus(signal)]
    async fn changed(e: &SignalEmitter<'_>, key: &str, value: &str) -> zbus::Result<()>;
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let s = Settings::open(state_dir().join("settings.json"));
    let _bus = zbus::connection::Builder::session()?.serve_at("/org/tvos/Settings1", s)?.name("org.tvos.Settings1")?.build().await?;
    std::future::pending::<()>().await;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn temp(n: &str) -> Settings {
        let p = std::env::temp_dir().join(format!("tvos-settings-{}-{n}.json", std::process::id()));
        let _ = std::fs::remove_file(&p);
        Settings::open(p)
    }
    #[test]
    fn every_default_is_valid() {
        let s = temp("defaults");
        for (n, k) in &s.registry { check(k, &k.default).unwrap_or_else(|e| panic!("{n}: {e}")); }
    }
    #[test]
    fn set_validate_reset_and_persist() {
        let mut s = temp("set");
        assert!(s.write("audio.volume", Some(70.into())).unwrap());
        assert!(!s.write("audio.volume", Some(70.into())).unwrap());
        assert!(s.write("audio.volume", Some(101.into())).is_err());
        assert!(s.write("audio.volume", Some("x".into())).is_err());
        assert!(s.write("no.such.key", Some(1.into())).is_err());
        assert_eq!(Settings::open(s.path.clone()).read("audio.volume").unwrap(), 70);
        assert!(s.write("audio.volume", None).unwrap());
        assert_eq!(s.read("audio.volume").unwrap(), 50);
    }
    #[test]
    fn profile_settings_are_separate() {
        let mut s = temp("profile");
        s.write("accessibility.high_contrast", Some(true.into())).unwrap();
        s.profile = "other".into();
        assert_eq!(s.read("accessibility.high_contrast").unwrap(), false);
    }
}
