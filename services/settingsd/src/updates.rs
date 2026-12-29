//! Installs system updates by itself when `updates.automatic` is on. tvos-updated looks for them daily.
use crate::bus::signals;
use crate::ctx::Ctx;
use serde_json::Value;
use zbus::MatchRule;

const NAME: &str = "org.tvos.Update1";

/// Failed updates wait for the next check, which makes the state idle again.
fn wanted(status: &str) -> bool {
    let s: Value = serde_json::from_str(status).unwrap_or_default();
    s["state"] == "idle" && s["available"].as_str().is_some_and(|v| !v.is_empty())
}

pub fn start(ctx: Ctx) {
    let Some(sys) = ctx.system.clone() else { return };
    tokio::spawn(async move {
        let rule = MatchRule::builder().msg_type(zbus::message::Type::Signal).interface(NAME).unwrap().member("StatusChanged").unwrap().build();
        let Ok(mut found) = signals(&sys, rule).await else { return };
        let mut changes = ctx.changes.subscribe();
        let call = |method: &'static str| sys.call_method(Some(NAME), "/org/tvos/Update1", Some(NAME), method, &());
        // An update may have been found while this service was not running.
        let mut maybe = true;
        loop {
            if maybe && ctx.get_bool("updates.automatic") {
                // The signal comes just before the updater is free again, and also while it already installs.
                tokio::time::sleep(std::time::Duration::from_secs(2)).await;
                let status = call("Status").await.ok().and_then(|m| m.body().deserialize::<String>().ok()).unwrap_or_default();
                if wanted(&status) {
                    if let Err(e) = call("Apply").await { eprintln!("update: {e}"); }
                }
            }
            tokio::select! {
                Some(m) = found.recv() => maybe = m.body().deserialize::<String>().is_ok_and(|s| wanted(&s)),
                r = changes.recv() => match r {
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => return,
                    Ok(c) => maybe = c.0 == "updates.automatic",
                    Err(_) => maybe = true,
                },
                else => return,
            }
        }
    });
}

#[cfg(test)]
mod tests {
    #[test]
    fn installs_only_what_is_new_and_idle() {
        let s = |state, v| super::wanted(&format!(r#"{{"state":"{state}","available":"{v}"}}"#));
        assert!(s("idle", "0.2.0"));
        assert!(!s("idle", "") && !s("ready", "0.2.0") && !s("failed", "0.2.0") && !s("downloading", "0.2.0") && !super::wanted(""));
    }
}
