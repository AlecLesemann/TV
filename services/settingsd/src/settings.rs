use crate::ctx::Ctx;
use crate::profiles::Profiles;
use common::{Error, Result};
use serde_json::Value;
use zbus::{interface, object_server::SignalEmitter};

pub struct Settings {
    pub ctx: Ctx,
    pub profiles: Profiles,
}

impl Settings {
    fn guard(&self, key: &str) -> Result<()> {
        // A child must not be able to switch off the lock that keeps them out, or the limits set for them.
        if key.starts_with("parental.") || ["family.limits", "audio.max_volume"].contains(&key) { self.profiles.require_unlocked() } else { Ok(()) }
    }
}

#[interface(name = "org.tvos.Settings1")]
impl Settings {
    fn get(&self, key: &str) -> Result<String> {
        Ok(self.ctx.store.lock().unwrap().read(key)?.to_string())
    }

    fn get_all(&self, prefix: &str) -> Result<String> {
        Ok(Value::Object(self.ctx.store.lock().unwrap().read_all(prefix)).to_string())
    }

    async fn set(&self, key: &str, value: &str) -> Result<()> {
        self.guard(key)?;
        let v: Value = serde_json::from_str(value).map_err(|x| Error::InvalidArgument(x.to_string()))?;
        if key == "system.timezone" && !v.as_str().is_some_and(crate::system::valid_zone) {
            return Err(Error::InvalidArgument("unknown time zone".into()));
        }
        self.ctx.set(key, Some(v)).await
    }

    async fn reset(&self, key: &str) -> Result<()> {
        self.guard(key)?;
        self.ctx.set(key, None).await
    }

    #[zbus(signal)]
    async fn changed(e: &SignalEmitter<'_>, key: &str, value: &str) -> zbus::Result<()>;
}
