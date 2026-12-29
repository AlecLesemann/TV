//! TV profiles, PINs and parental lock.
use crate::ctx::Ctx;
use argon2::{password_hash::{rand_core::OsRng, SaltString}, Argon2, PasswordHash, PasswordHasher, PasswordVerifier};
use common::{failed, load_json, save_json, state_dir, Error, Result};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use zbus::{interface, object_server::SignalEmitter};

/// After an adult's PIN was entered, a kids profile may change protected things for this long.
const UNLOCK: Duration = Duration::from_secs(300);
const FREE_TRIES: u32 = 5;

#[derive(Serialize, Deserialize, Clone)]
struct Profile {
    id: String,
    #[serde(flatten)]
    fields: Map<String, Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pin_hash: Option<String>,
}

impl Profile {
    fn kids(&self) -> bool {
        self.fields.get("kids").and_then(Value::as_bool).unwrap_or(false)
    }
    fn public(&self) -> Value {
        let mut m = self.fields.clone();
        m.insert("id".into(), self.id.clone().into());
        m.insert("has_pin".into(), self.pin_hash.is_some().into());
        Value::Object(m)
    }
    fn matches(&self, pin: &str) -> bool {
        let Some(h) = &self.pin_hash else { return false };
        PasswordHash::new(h).is_ok_and(|h| Argon2::default().verify_password(pin.as_bytes(), &h).is_ok())
    }
}

#[derive(Serialize, Deserialize, Default)]
struct File {
    active: String,
    profiles: Vec<Profile>,
}

struct Inner {
    file: File,
    path: PathBuf,
    unlocked_until: Option<Instant>,
    wrong: u32,
    locked_until: Option<Instant>,
}

#[derive(Clone)]
pub struct Profiles {
    inner: Arc<Mutex<Inner>>,
}

fn checked(fields: Map<String, Value>) -> Result<Map<String, Value>> {
    let mut out = Map::new();
    for (k, v) in fields {
        let ok = match k.as_str() {
            "name" => v.as_str().is_some_and(|s| !s.trim().is_empty() && s.chars().count() <= 24),
            "avatar" | "color" | "max_rating" => v.as_str().is_some_and(|s| s.len() <= 200),
            "kids" => v.is_boolean(),
            "allowed_apps" => v.is_null() || v.as_array().is_some_and(|a| a.iter().all(Value::is_string)),
            // Unknown fields are ignored; id and has_pin are not for callers to set.
            _ => continue,
        };
        if !ok {
            return Err(Error::InvalidArgument(format!("bad value for {k}")));
        }
        out.insert(k, v);
    }
    Ok(out)
}

fn object(s: &str) -> Result<Map<String, Value>> {
    serde_json::from_str(s).map_err(|e| Error::InvalidArgument(e.to_string()))
}

impl Inner {
    fn find(&mut self, id: &str) -> Result<&mut Profile> {
        self.file.profiles.iter_mut().find(|p| p.id == id).ok_or_else(|| Error::NotFound(format!("no profile {id}")))
    }
    fn save(&self) -> Result<()> {
        save_json(&self.path, &self.file).map_err(failed)
    }
    fn unlocked(&self) -> bool {
        let kids = self.file.profiles.iter().any(|p| p.id == self.file.active && p.kids());
        let adult_pin = self.file.profiles.iter().any(|p| !p.kids() && p.pin_hash.is_some());
        !kids || !adult_pin || self.unlocked_until.is_some_and(|t| t > Instant::now())
    }
    /// An empty id accepts the PIN of any adult profile.
    fn check_pin(&mut self, id: &str, pin: &str) -> Result<bool> {
        if let Some(left) = self.locked_until.and_then(|t| t.checked_duration_since(Instant::now())) {
            return Err(Error::Denied(format!("Too many tries. Wait {} seconds.", left.as_secs() + 1)));
        }
        let ok = if id.is_empty() {
            self.file.profiles.iter().any(|p| !p.kids() && p.matches(pin))
        } else {
            self.find(id)?.matches(pin)
        };
        if ok {
            self.wrong = 0;
            if id.is_empty() || !self.find(id)?.kids() {
                self.unlocked_until = Some(Instant::now() + UNLOCK);
            }
        } else {
            self.wrong += 1;
            if self.wrong >= FREE_TRIES {
                let secs = 30u64 << (self.wrong - FREE_TRIES).min(5);
                self.locked_until = Some(Instant::now() + Duration::from_secs(secs));
            }
        }
        Ok(ok)
    }
}

impl Profiles {
    pub fn open(path: PathBuf) -> Self {
        let mut file: File = load_json(&path);
        if file.profiles.is_empty() {
            let fields = object(r##"{"name":"Me","avatar":"1","color":"#4f8cff","kids":false}"##).unwrap();
            file.profiles.push(Profile { id: "default".into(), fields, pin_hash: None });
        }
        if !file.profiles.iter().any(|p| p.id == file.active) {
            file.active = file.profiles[0].id.clone();
        }
        Profiles { inner: Arc::new(Mutex::new(Inner { file, path, unlocked_until: None, wrong: 0, locked_until: None })) }
    }

    pub fn active(&self) -> String {
        self.inner.lock().unwrap().file.active.clone()
    }

    pub fn require_unlocked(&self) -> Result<()> {
        if self.inner.lock().unwrap().unlocked() { Ok(()) } else { Err(Error::Denied("Ask a grown-up to enter their PIN.".into())) }
    }
}

pub struct ProfilesBus {
    pub ctx: Ctx,
    pub profiles: Profiles,
}

impl ProfilesBus {
    async fn switch(&self, id: &str) {
        let changed = self.ctx.store.lock().unwrap().switch_profile(id);
        for (k, v) in changed {
            self.ctx.announce(&k, v).await;
        }
    }
}

#[interface(name = "org.tvos.Profiles1")]
impl ProfilesBus {
    fn list(&self) -> String {
        let i = self.profiles.inner.lock().unwrap();
        Value::from(i.file.profiles.iter().map(Profile::public).collect::<Vec<_>>()).to_string()
    }

    async fn create(&self, profile: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<String> {
        self.profiles.require_unlocked()?;
        let fields = checked(object(profile)?)?;
        if !fields.contains_key("name") {
            return Err(Error::InvalidArgument("a name is needed".into()));
        }
        let id = {
            let mut i = self.profiles.inner.lock().unwrap();
            if i.file.profiles.len() >= 8 {
                return Err(Error::Denied("There can be at most 8 profiles.".into()));
            }
            // Never reuse an id: app data directories are named after it.
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_err(failed)?.as_millis();
            let id = format!("p{now:x}");
            i.file.profiles.push(Profile { id: id.clone(), fields, pin_hash: None });
            i.save()?;
            id
        };
        Self::profiles_changed(&e).await?;
        Ok(id)
    }

    async fn update(&self, id: &str, changes: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        self.profiles.require_unlocked()?;
        let changes = checked(object(changes)?)?;
        {
            let mut i = self.profiles.inner.lock().unwrap();
            i.find(id)?.fields.extend(changes);
            i.save()?;
        }
        Ok(Self::profiles_changed(&e).await?)
    }

    async fn delete(&self, id: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        self.profiles.require_unlocked()?;
        let new_active = {
            let mut i = self.profiles.inner.lock().unwrap();
            i.find(id)?;
            if i.file.profiles.iter().filter(|p| p.id != id && !p.kids()).count() == 0 {
                return Err(Error::Denied("One profile that is not for kids must remain.".into()));
            }
            i.file.profiles.retain(|p| p.id != id);
            let new = (i.file.active == id).then(|| i.file.profiles.iter().find(|p| !p.kids()).unwrap().id.clone());
            if let Some(n) = &new {
                i.file.active = n.clone();
            }
            i.save()?;
            new
        };
        if let Some(n) = new_active {
            self.switch(&n).await;
            self.active_changed(&e).await?;
            Self::active_changed_signal(&e, &n).await?;
        }
        self.ctx.store.lock().unwrap().forget_profile(id);
        let dir = state_dir().join("profiles").join(id);
        tokio::task::spawn_blocking(move || std::fs::remove_dir_all(dir));
        Ok(Self::profiles_changed(&e).await?)
    }

    async fn activate(&self, id: &str, pin: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        {
            let mut i = self.profiles.inner.lock().unwrap();
            if i.file.active == id {
                return Ok(());
            }
            if i.find(id)?.pin_hash.is_some() && !i.check_pin(id, pin)? {
                return Err(Error::Denied("Wrong PIN".into()));
            }
            i.file.active = id.into();
            i.unlocked_until = None;
            i.save()?;
        }
        self.switch(id).await;
        self.active_changed(&e).await?;
        Ok(Self::active_changed_signal(&e, id).await?)
    }

    fn check_pin(&self, id: &str, pin: &str) -> Result<bool> {
        self.profiles.inner.lock().unwrap().check_pin(id, pin)
    }

    async fn set_pin(&self, id: &str, old_pin: &str, new_pin: &str, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        if !new_pin.is_empty() && !(new_pin.len() == 4 && new_pin.bytes().all(|b| b.is_ascii_digit())) {
            return Err(Error::InvalidArgument("A PIN is 4 digits.".into()));
        }
        {
            let mut i = self.profiles.inner.lock().unwrap();
            if i.find(id)?.pin_hash.is_some() {
                if !i.check_pin(id, old_pin)? {
                    return Err(Error::Denied("Wrong PIN".into()));
                }
            } else if !i.unlocked() {
                return Err(Error::Denied("Ask a grown-up to enter their PIN.".into()));
            }
            let hash = if new_pin.is_empty() {
                None
            } else {
                let salt = SaltString::generate(&mut OsRng);
                Some(Argon2::default().hash_password(new_pin.as_bytes(), &salt).map_err(failed)?.to_string())
            };
            i.find(id)?.pin_hash = hash;
            i.save()?;
        }
        Ok(Self::profiles_changed(&e).await?)
    }

    #[zbus(signal)]
    async fn profiles_changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal, name = "ActiveChanged")]
    async fn active_changed_signal(e: &SignalEmitter<'_>, id: &str) -> zbus::Result<()>;

    #[zbus(property)]
    fn active(&self) -> String {
        self.profiles.active()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn temp(n: &str) -> Profiles {
        let p = std::env::temp_dir().join(format!("tvos-profiles-{}-{n}.json", std::process::id()));
        let _ = std::fs::remove_file(&p);
        Profiles::open(p)
    }
    fn hash(pin: &str) -> Option<String> {
        Some(Argon2::default().hash_password(pin.as_bytes(), &SaltString::generate(&mut OsRng)).unwrap().to_string())
    }

    #[test]
    fn first_start_has_one_profile_without_pin() {
        let p = temp("first");
        assert_eq!(p.active(), "default");
        let v = p.inner.lock().unwrap().file.profiles[0].public();
        assert_eq!(v["has_pin"], json!(false));
        assert!(v.get("pin_hash").is_none());
    }

    #[test]
    fn wrong_pins_lock_out() {
        let p = temp("lock");
        let mut i = p.inner.lock().unwrap();
        i.file.profiles[0].pin_hash = hash("1234");
        assert!(i.check_pin("default", "1234").unwrap());
        for _ in 0..5 {
            assert!(!i.check_pin("default", "0000").unwrap());
        }
        assert!(matches!(i.check_pin("default", "1234"), Err(Error::Denied(_))));
    }

    #[test]
    fn kids_profile_is_locked_until_an_adult_pin() {
        let p = temp("kids");
        {
            let mut i = p.inner.lock().unwrap();
            let fields = checked(object(r#"{"name":"Kid","kids":true,"id":"evil"}"#).unwrap()).unwrap();
            assert!(!fields.contains_key("id"));
            i.file.profiles.push(Profile { id: "kid".into(), fields, pin_hash: None });
            i.file.active = "kid".into();
        }
        assert!(p.require_unlocked().is_ok(), "no adult PIN is set, so nothing can be locked");
        p.inner.lock().unwrap().file.profiles[0].pin_hash = hash("1234");
        assert!(p.require_unlocked().is_err());
        assert!(p.inner.lock().unwrap().check_pin("", "1234").unwrap());
        assert!(p.require_unlocked().is_ok());
    }
}
