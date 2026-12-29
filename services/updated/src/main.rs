//! tvos-updated: Update1 on top of systemd-sysupdate, which downloads, verifies and writes the inactive slot.
//! The new version starts at the next restart; if it fails to reach the interface, systemd-boot returns to the old one.
use common::{Error, Result};
use serde_json::{json, Value};
use std::{process::Stdio, sync::Arc, time::Duration};
use tokio::{io::{AsyncBufReadExt, BufReader}, process::Command, sync::Mutex};
use zbus::{interface, object_server::SignalEmitter, Connection};

const SYSUPDATE: &str = "/usr/lib/systemd/systemd-sysupdate";

#[derive(Clone)]
struct Status { current: String, available: String, state: &'static str, percent: i32, error: String }

impl Status {
    fn json(&self) -> String {
        json!({"current": self.current, "available": self.available, "state": self.state, "percent": self.percent, "error": self.error}).to_string()
    }
}

#[derive(Clone)]
struct Updater { status: Arc<Mutex<Status>>, busy: Arc<Mutex<()>>, bus: Option<Connection> }

fn image_version() -> String {
    std::fs::read_to_string("/usr/lib/os-release").unwrap_or_default().lines()
        .find_map(|l| l.strip_prefix("IMAGE_VERSION=")).unwrap_or("0").trim_matches('"').into()
}

/// Percentage in a progress line of the downloader, if it has one.
fn percent(line: &str) -> Option<i32> {
    let end = line.find('%')?;
    let digits: String = line[..end].chars().rev().take_while(|c| c.is_ascii_digit()).collect();
    digits.chars().rev().collect::<String>().parse().ok().filter(|p| (0..=100).contains(p))
}

const UNKNOWN: &str = "The update did not finish. Try again later.";

/// Say what went wrong in words the user can act on; the details go to the journal.
fn explain(log: &str) -> &'static str {
    let l = log.to_lowercase();
    if ["resolve", "connect", "timeout", "unreachable", "timed out", "certificate"].iter().any(|w| l.contains(w)) { "Could not reach the update server. Check the internet connection." }
    else if l.contains("404") || l.contains("no such file") { "No updates have been published yet." }
    else if l.contains("signature") || l.contains("verif") || l.contains("checksum") { "The update could not be verified, so it was not installed." }
    else if l.contains("no space") { "There is not enough space for the update." }
    else { UNKNOWN }
}

/// `check-new` prints only the version and exits with an error when there is none.
fn parse_new(stdout: &str) -> Option<String> {
    let v = serde_json::from_str::<Value>(stdout).ok().and_then(|j| j["available"].as_str().map(String::from));
    v.or_else(|| stdout.lines().last().map(str::trim).filter(|l| !l.is_empty() && !l.contains(' ') && !l.starts_with('{')).map(String::from))
}

impl Updater {
    async fn set(&self, f: impl FnOnce(&mut Status)) {
        let mut s = self.status.lock().await;
        f(&mut s);
        let json = s.json();
        drop(s);
        if let Some(bus) = &self.bus {
            if let Ok(e) = SignalEmitter::new(bus, "/org/tvos/Update1") { let _ = Updater::status_changed(&e, &json).await; }
        }
    }

    async fn do_check(&self) -> bool {
        self.set(|s| { s.state = "checking"; s.error.clear() }).await;
        let out = Command::new(SYSUPDATE).args(["check-new", "--no-pager"]).stdin(Stdio::null()).output().await;
        let (found, error) = match out {
            Ok(o) => {
                let err = String::from_utf8_lossy(&o.stderr);
                let found = o.status.success().then(|| parse_new(&String::from_utf8_lossy(&o.stdout))).flatten();
                // "No update" is also a failure exit, but without an error message.
                let failed = found.is_none() && ["failed", "error", "404"].iter().any(|w| err.to_lowercase().contains(w));
                if failed { eprintln!("check failed: {err}"); }
                (found, if !failed { "" } else { match explain(&err) { UNKNOWN => "Could not check for updates. Try again later.", e => e } })
            }
            Err(e) => { eprintln!("{SYSUPDATE}: {e}"); (None, "Updates are not available on this system.") }
        };
        let ok = found.is_some();
        self.set(|s| {
            s.available = found.unwrap_or_default();
            s.state = if error.is_empty() { "idle" } else { "failed" };
            s.error = error.into();
        }).await;
        ok
    }

    async fn do_apply(&self) {
        if !self.do_check().await { return; }
        self.set(|s| { s.state = "downloading"; s.percent = 0 }).await;
        let child = Command::new(SYSUPDATE).args(["update", "--no-pager"]).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped())
            .kill_on_drop(true).spawn();
        let mut log = String::new();
        let ok = match child {
            Ok(mut c) => {
                let mut lines = BufReader::new(c.stderr.take().unwrap()).lines();
                let mut last = -1;
                while let Ok(Some(l)) = lines.next_line().await {
                    if let Some(p) = percent(&l).filter(|p| *p != last) { last = p; self.set(|s| s.percent = p).await; }
                    log.push_str(&l); log.push('\n');
                }
                c.wait().await.is_ok_and(|s| s.success())
            }
            Err(e) => { log = e.to_string(); false }
        };
        if !ok { eprintln!("update failed:\n{log}"); }
        self.set(|s| {
            if ok { s.state = "ready"; s.percent = 100 } else { s.state = "failed"; s.percent = 0; s.error = explain(&log).into() }
        }).await;
    }

    fn begin(&self, apply: bool) -> Result<()> {
        let guard = self.busy.clone().try_lock_owned().map_err(|_| Error::Denied("an update is already running".into()))?;
        let me = self.clone();
        tokio::spawn(async move {
            let _guard = guard;
            // An update that is waiting for a restart stays that way.
            if me.status.lock().await.state == "ready" { return; }
            if apply { me.do_apply().await } else { me.do_check().await; }
        });
        Ok(())
    }
}

#[interface(name = "org.tvos.Update1")]
impl Updater {
    async fn status(&self) -> String { self.status.lock().await.json() }
    async fn check(&self) -> Result<()> { self.begin(false) }
    async fn apply(&self) -> Result<()> { self.begin(true) }
    #[zbus(signal)]
    async fn status_changed(e: &SignalEmitter<'_>, status: &str) -> zbus::Result<()>;
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let mut u = Updater {
        status: Arc::new(Mutex::new(Status { current: image_version(), available: String::new(), state: "idle", percent: 0, error: String::new() })),
        busy: Default::default(), bus: None,
    };
    let bus = Connection::system().await?;
    u.bus = Some(bus.clone());
    bus.object_server().at("/org/tvos/Update1", u.clone()).await?;
    bus.request_name("org.tvos.Update1").await?;
    // Look for updates soon after start and then daily. Installing is up to the settings app or updates.automatic.
    tokio::time::sleep(Duration::from_secs(300)).await;
    loop {
        let _ = u.begin(false);
        tokio::time::sleep(Duration::from_secs(24 * 3600)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads_versions() {
        assert_eq!(parse_new("0.2.0\n").as_deref(), Some("0.2.0"));
        assert_eq!(parse_new("{\"available\":\"0.3.0\"}").as_deref(), Some("0.3.0"));
        assert_eq!(parse_new("{\"available\":null}"), None);
        assert_eq!(parse_new(""), None);
    }
    #[test]
    fn reads_progress() {
        assert_eq!(percent("Got 42% of http://x/tvos_1.root.erofs."), Some(42));
        assert_eq!(percent("Downloading"), None);
    }
    #[test]
    fn explains_errors() {
        assert!(explain("Failed to resolve host").contains("internet"));
        assert!(explain("SHA256 checksum mismatch").contains("verified"));
    }
}
