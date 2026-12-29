//! Settings values: validation, defaults, profile scope and delayed atomic saves.
use common::{load_json, save_json, Error, Result};
use serde::Deserialize;
use serde_json::{Map, Value};
use std::{collections::BTreeMap, path::PathBuf};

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

pub struct Store {
    registry: BTreeMap<String, Key>,
    values: Map<String, Value>,
    profile: String,
    path: PathBuf,
    dirty: bool,
}

impl Store {
    pub fn open(path: PathBuf) -> Self {
        Self { registry: serde_json::from_str(REGISTRY).expect("settings-keys.json"), values: load_json(&path), profile: "default".into(), path, dirty: false }
    }

    fn key(&self, name: &str) -> Result<&Key> {
        self.registry.get(name).ok_or_else(|| Error::NotFound(format!("unknown setting {name}")))
    }

    fn slot(&self, name: &str) -> Result<String> {
        Ok(if self.key(name)?.scope == "profile" { format!("{}/{name}", self.profile) } else { name.into() })
    }

    pub fn read(&self, name: &str) -> Result<Value> {
        let k = self.key(name)?;
        Ok(self.values.get(&self.slot(name)?).filter(|v| check(k, v).is_ok()).unwrap_or(&k.default).clone())
    }

    pub fn read_all(&self, prefix: &str) -> Map<String, Value> {
        self.registry.keys().filter(|k| k.starts_with(prefix)).map(|k| (k.clone(), self.read(k).unwrap())).collect()
    }

    /// Changes a value, or resets it with None. Returns the new value if it is different.
    pub fn write(&mut self, name: &str, value: Option<Value>) -> Result<Option<Value>> {
        if let Some(v) = &value {
            check(self.key(name)?, v).map_err(Error::InvalidArgument)?;
        }
        let before = self.read(name)?;
        let slot = self.slot(name)?;
        self.dirty |= match value {
            Some(v) => self.values.insert(slot, v.clone()) != Some(v),
            None => self.values.remove(&slot).is_some(),
        };
        let after = self.read(name)?;
        Ok((after != before).then_some(after))
    }

    /// Returns the profile-scoped settings that now have another value.
    pub fn switch_profile(&mut self, id: &str) -> Vec<(String, Value)> {
        let before = self.read_all("");
        self.profile = id.into();
        self.read_all("").into_iter().filter(|(k, v)| before[k] != *v).collect()
    }

    pub fn forget_profile(&mut self, id: &str) {
        let prefix = format!("{id}/");
        let n = self.values.len();
        self.values.retain(|k, _| !k.starts_with(&prefix));
        self.dirty |= self.values.len() != n;
    }

    pub fn is_dirty(&self) -> bool {
        self.dirty
    }

    pub fn flush(&mut self) {
        if self.dirty {
            match save_json(&self.path, &self.values) {
                Ok(()) => self.dirty = false,
                Err(e) => eprintln!("{}: {e}", self.path.display()),
            }
        }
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
    if !ok {
        return Err(format!("expected {}", k.kind));
    }
    if let Some(n) = v.as_f64() {
        if k.min.is_some_and(|m| n < m) || k.max.is_some_and(|m| n > m) {
            return Err("out of range".into());
        }
    }
    if k.allowed.as_ref().is_some_and(|a| !a.contains(v)) {
        return Err("not an allowed value".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(n: &str) -> Store {
        let p = std::env::temp_dir().join(format!("tvos-settings-{}-{n}.json", std::process::id()));
        let _ = std::fs::remove_file(&p);
        Store::open(p)
    }

    #[test]
    fn every_default_is_valid() {
        let s = temp("defaults");
        for (n, k) in &s.registry {
            check(k, &k.default).unwrap_or_else(|e| panic!("{n}: {e}"));
        }
    }

    #[test]
    fn set_validate_reset_and_persist() {
        let mut s = temp("set");
        assert_eq!(s.write("audio.volume", Some(70.into())).unwrap(), Some(70.into()));
        assert_eq!(s.write("audio.volume", Some(70.into())).unwrap(), None);
        assert!(s.write("audio.volume", Some(101.into())).is_err());
        assert!(s.write("audio.volume", Some("x".into())).is_err());
        assert!(s.write("no.such.key", Some(1.into())).is_err());
        s.flush();
        assert_eq!(Store::open(s.path.clone()).read("audio.volume").unwrap(), 70);
        assert_eq!(s.write("audio.volume", None).unwrap(), Some(50.into()));
    }

    #[test]
    fn profiles_have_their_own_values() {
        let mut s = temp("profile");
        s.write("accessibility.high_contrast", Some(true.into())).unwrap();
        s.write("audio.volume", Some(20.into())).unwrap();
        assert_eq!(s.switch_profile("other"), [("accessibility.high_contrast".to_string(), false.into())]);
        assert_eq!(s.read("audio.volume").unwrap(), 20);
        s.forget_profile("default");
        assert!(s.switch_profile("default").is_empty());
    }
}
