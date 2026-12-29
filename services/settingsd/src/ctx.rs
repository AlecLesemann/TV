//! What all parts of settingsd share: the store, change notifications and the two buses.
use crate::store::Store;
use common::Result;
use serde_json::Value;
use std::sync::{Arc, Mutex};
use tokio::sync::broadcast;
use zbus::Connection;

#[derive(Clone)]
pub struct Ctx {
    pub store: Arc<Mutex<Store>>,
    pub changes: broadcast::Sender<(String, Value)>,
    pub session: Connection,
    /// Absent in tests and when the system bus is down; everything that needs it reports NotSupported.
    pub system: Option<Connection>,
}

impl Ctx {
    pub fn get(&self, key: &str) -> Value {
        self.store.lock().unwrap().read(key).unwrap_or(Value::Null)
    }
    pub fn get_bool(&self, key: &str) -> bool {
        self.get(key).as_bool().unwrap_or(false)
    }
    pub fn get_u32(&self, key: &str) -> u32 {
        self.get(key).as_u64().unwrap_or(0) as u32
    }
    pub fn get_str(&self, key: &str) -> String {
        self.get(key).as_str().unwrap_or("").to_string()
    }

    /// Writes a setting (None resets it), tells the other parts and emits Settings1.Changed.
    pub async fn set(&self, key: &str, value: Option<Value>) -> Result<()> {
        let changed = self.store.lock().unwrap().write(key, value)?;
        if let Some(v) = changed {
            self.announce(key, v).await;
        }
        Ok(())
    }

    pub async fn announce(&self, key: &str, v: Value) {
        self.emit("Settings1", "Changed", &(key, v.to_string())).await;
        let _ = self.changes.send((key.to_string(), v));
    }

    pub async fn emit<B: serde::Serialize + zbus::zvariant::DynamicType>(&self, name: &str, signal: &str, body: &B) {
        let r = self.session.emit_signal(None::<&str>, format!("/org/tvos/{name}"), format!("org.tvos.{name}"), signal, body).await;
        if let Err(e) = r {
            eprintln!("{name}.{signal}: {e}");
        }
    }

    pub fn system(&self) -> Result<&Connection> {
        self.system.as_ref().ok_or_else(|| common::Error::NotSupported("the system bus is not available".into()))
    }
}

/// Runs `f` whenever `rx` reports a change to a key with one of these prefixes.
pub fn on_change<F, Fut>(ctx: &Ctx, prefixes: &'static [&'static str], f: F)
where
    F: Fn(String, Value) -> Fut + 'static + Send,
    Fut: std::future::Future<Output = ()> + Send,
{
    let mut rx = ctx.changes.subscribe();
    tokio::spawn(async move {
        loop {
            match rx.recv().await {
                Ok((k, v)) if prefixes.iter().any(|p| k.starts_with(p)) => f(k, v).await,
                Err(broadcast::error::RecvError::Closed) => return,
                _ => {}
            }
        }
    });
}
