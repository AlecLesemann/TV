//! Apps as transient units of the systemd user manager.
use anyhow::Result;
use futures_util::{Stream, StreamExt};
use std::collections::HashMap;
use zbus::{zvariant::{OwnedObjectPath, OwnedValue, Value}, Connection, MatchRule, MessageStream, Proxy};

const DEST: &str = "org.freedesktop.systemd1";
const PATH: &str = "/org/freedesktop/systemd1";
const MANAGER: &str = "org.freedesktop.systemd1.Manager";

pub fn unit(id: &str) -> String { format!("app-{id}.service") }
pub fn app_of_unit(unit: &str) -> Option<&str> { unit.strip_prefix("app-")?.strip_suffix(".service") }

pub enum Owner { App(String), Flatpak(String) }

/// Which app a process belongs to, from the text of /proc/PID/cgroup.
pub fn owner_of_cgroup(text: &str) -> Option<Owner> {
    for part in text.trim().rsplit('/') {
        // Flatpak moves its processes to app-flatpak-<app id>-<number>.scope.
        if let Some(rest) = part.strip_prefix("app-flatpak-").and_then(|r| r.strip_suffix(".scope")) {
            return rest.rsplit_once('-').map(|(id, _)| Owner::Flatpak(id.replace("\\x2d", "-")));
        }
        if let Some(id) = app_of_unit(part) { return Some(Owner::App(id.into())); }
    }
    None
}

pub fn owner(pid: u32) -> Option<Owner> { owner_of_cgroup(&std::fs::read_to_string(format!("/proc/{pid}/cgroup")).ok()?) }

/// Undo systemd's escaping of unit names in object paths.
fn unit_of_path(path: &str) -> Option<String> {
    let b = path.strip_prefix("/org/freedesktop/systemd1/unit/")?.as_bytes();
    let mut out = vec![];
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'_' && i + 2 < b.len() {
            out.push(u8::from_str_radix(std::str::from_utf8(&b[i + 1..i + 3]).ok()?, 16).ok()?);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

#[derive(Clone)]
pub struct Units { conn: Connection, manager: Proxy<'static> }

impl Units {
    pub async fn new(conn: &Connection) -> Result<Self> {
        let manager = Proxy::new(conn, DEST, PATH, MANAGER).await?;
        manager.call_method("Subscribe", &()).await?;
        Ok(Self { conn: conn.clone(), manager })
    }

    /// `stop` is a command that asks the app to quit; without one, systemd signals all its processes.
    pub async fn start(&self, id: &str, description: &str, argv: &[String], env: &[String], stop: &[String]) -> Result<()> {
        let exec = vec![(argv[0].clone(), argv.to_vec(), false)];
        let mut props: Vec<(&str, Value)> = vec![
            ("Description", description.into()),
            ("Type", "exec".into()),
            ("ExecStart", exec.into()),
            ("Environment", env.to_vec().into()),
            ("NoNewPrivileges", true.into()),
            ("Slice", "app.slice".into()),
            // An app that runs out of memory goes as a whole, and before the shell does.
            ("OOMPolicy", "kill".into()),
            ("OOMScoreAdjust", 300i32.into()),
            ("TimeoutStopUSec", 10_000_000u64.into()),
            ("CPUWeight", 80u64.into()),
        ];
        if let Some(program) = stop.first() { props.push(("ExecStop", vec![(program.clone(), stop.to_vec(), true)].into())); }
        let aux: Vec<(&str, Vec<(&str, Value)>)> = vec![];
        let args = (unit(id), "replace", props, aux);
        for _ in 0..40 {
            match self.manager.call_method("StartTransientUnit", &args).await {
                // systemd forgets a unit that just ended a moment later.
                Err(zbus::Error::MethodError(name, ..)) if name.as_str() == "org.freedesktop.systemd1.UnitExists" => tokio::time::sleep(std::time::Duration::from_millis(50)).await,
                Err(e) => return Err(e.into()),
                Ok(_) => return Ok(()),
            }
        }
        anyhow::bail!("{} is still there", unit(id))
    }

    pub async fn stop(&self, id: &str) -> Result<()> {
        let _ = self.thaw(id).await;
        let _: OwnedObjectPath = self.manager.call("StopUnit", &(unit(id), "replace")).await?;
        Ok(())
    }
    pub async fn freeze(&self, id: &str) -> Result<()> { Ok(self.manager.call("FreezeUnit", &(unit(id),)).await?) }
    pub async fn thaw(&self, id: &str) -> Result<()> { Ok(self.manager.call("ThawUnit", &(unit(id),)).await?) }

    /// Ids of apps whose unit is loaded and not finished.
    pub async fn running(&self) -> Result<Vec<String>> {
        type Row = (String, String, String, String, String, String, OwnedObjectPath, u32, String, OwnedObjectPath);
        let rows: Vec<Row> = self.manager.call("ListUnitsByPatterns", &(["activating", "active"].as_slice(), ["app-*.service"].as_slice())).await?;
        Ok(rows.iter().filter_map(|r| app_of_unit(&r.0)).map(Into::into).collect())
    }

    /// Why a failed unit failed; also clears the failure so that the name can be used again.
    pub async fn failure(&self, id: &str) -> String {
        let reason = async {
            let path: OwnedObjectPath = self.manager.call("GetUnit", &(unit(id),)).await?;
            let p = Proxy::new(&self.conn, DEST, path, "org.freedesktop.systemd1.Service").await?;
            let result: String = p.get_property("Result").await?;
            let status: i32 = p.get_property("ExecMainStatus").await?;
            anyhow::Ok(match result.as_str() {
                "exit-code" => format!("exit status {status}"),
                "signal" | "core-dump" => format!("killed by signal {status}"),
                "oom-kill" => "out of memory".into(),
                other => other.into(),
            })
        }.await.unwrap_or_else(|_| "unknown".into());
        let _ = self.manager.call_method("ResetFailedUnit", &(unit(id),)).await;
        reason
    }

    /// Yields (app id, ActiveState) whenever an app's unit changes state.
    pub async fn changes(&self) -> Result<impl Stream<Item = (String, String)>> {
        let rule = MatchRule::builder().msg_type(zbus::message::Type::Signal).sender(DEST)?
            .interface("org.freedesktop.DBus.Properties")?.member("PropertiesChanged")?
            .path_namespace("/org/freedesktop/systemd1/unit")?.build();
        let stream = MessageStream::for_match_rule(rule, &self.conn, Some(256)).await?;
        Ok(stream.filter_map(|m| async move {
            let m = m.ok()?;
            let unit = unit_of_path(m.header().path()?.as_str())?;
            let id = app_of_unit(&unit)?.to_owned();
            let body = m.body();
            let (_, changed, _): (String, HashMap<String, OwnedValue>, Vec<String>) = body.deserialize().ok()?;
            Some((id, String::try_from(changed.get("ActiveState")?.try_clone().ok()?).ok()?))
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cgroups() {
        let app = |t| match owner_of_cgroup(t) { Some(Owner::App(a)) => a, Some(Owner::Flatpak(f)) => format!("flatpak {f}"), None => "none".into() };
        assert_eq!(app("0::/user.slice/user@1000.service/app.slice/app-org.x-y.service\n"), "org.x-y");
        assert_eq!(app("0::/user.slice/user@1000.service/app.slice/app-flatpak-tv.plex.Plex\\x2dHTPC-4242.scope\n"), "flatpak tv.plex.Plex-HTPC");
        assert_eq!(app("0::/user.slice/user@1000.service/session.slice/tvos-shell.service\n"), "none");
    }
    #[test]
    fn paths() {
        assert_eq!(unit_of_path("/org/freedesktop/systemd1/unit/app_2dorg_2ex_2dy_2eservice").as_deref(), Some("app-org.x-y.service"));
    }
}
