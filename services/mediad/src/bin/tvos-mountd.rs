//! Mounts network shares, which needs root. The media service, which parses untrusted files, runs without it.
//! Everything is mounted read-only under one directory, and every argument is checked here.
use common::{failed, Error, Result};
use std::{os::unix::fs::{DirBuilderExt, OpenOptionsExt}, io::Write, path::PathBuf, process::Stdio, time::Duration};
use tokio::process::Command;
use zbus::interface;

struct Mounts { root: PathBuf }

fn bad(m: &str) -> Error { Error::InvalidArgument(m.into()) }
fn check(kind: &str, host: &str, share: &str, texts: &[&str]) -> Result<()> {
    if !matches!(kind, "smb" | "nfs") { return Err(bad("kind")); }
    if host.is_empty() || host.len() > 253 || host.starts_with(['-', '.']) || !host.chars().all(|c| c.is_ascii_alphanumeric() || ".-:_".contains(c)) { return Err(bad("host")); }
    if share.trim_matches('/').is_empty() || share.len() > 1024 || share.split('/').any(|p| p == "..") || share.contains('\\') { return Err(bad("share")); }
    // A line break would start another option in the credentials file.
    if share.chars().chain(texts.iter().flat_map(|t| t.chars())).any(|c| c.is_control()) { return Err(bad("control character")); }
    Ok(())
}
fn id_ok(id: &str) -> Result<()> {
    if !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') { Ok(()) } else { Err(bad("id")) }
}
fn mounted(p: &std::path::Path) -> bool {
    std::fs::read_to_string("/proc/self/mounts").is_ok_and(|m| m.lines().any(|l| l.split(' ').nth(1) == p.to_str()))
}

impl Mounts {
    async fn umount(&self, id: &str) {
        let p = self.root.join(id);
        if mounted(&p) { let _ = Command::new("umount").arg("-l").arg(&p).status().await; }
        let _ = std::fs::remove_dir(&p);
    }
}

#[interface(name = "org.tvos.Mount1")]
impl Mounts {
    /// Returns the directory. `id` names the mount; mounting it again replaces it.
    #[allow(clippy::too_many_arguments)]
    async fn mount(&self, id: &str, kind: &str, host: &str, share: &str, user: &str, password: &str, domain: &str) -> Result<String> {
        id_ok(id)?;
        check(kind, host, share, &[user, password, domain])?;
        self.umount(id).await;
        let p = self.root.join(id);
        std::fs::DirBuilder::new().recursive(true).mode(0o755).create(&p).map_err(failed)?;
        let share = share.trim_matches('/');
        let mut c = Command::new("mount");
        let mut secret = None;
        let common = "ro,nosuid,nodev,noexec,soft";
        if kind == "smb" {
            let f = self.root.join(format!(".{id}.cred"));
            let _ = std::fs::remove_file(&f);
            let mut w = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&f).map_err(failed)?;
            write!(w, "username={user}\npassword={password}\n{}", if domain.is_empty() { String::new() } else { format!("domain={domain}\n") }).map_err(failed)?;
            let auth = if user.is_empty() { "guest".into() } else { format!("credentials={}", f.display()) };
            c.args(["-t", "cifs", "-o", &format!("{common},{auth},uid=1000,gid=1000,iocharset=utf8,echo_interval=15"), &format!("//{host}/{share}")]);
            secret = Some(f);
        } else {
            // Nothing is written, so file locks (and their daemon, for NFS 3 servers) are not needed.
            let h = if host.contains(':') { format!("[{host}]") } else { host.into() };
            c.args(["-t", "nfs", "-o", &format!("{common},nolock,timeo=100,retrans=2,retry=0"), &format!("{h}:/{share}")]);
        }
        c.arg(&p).stdin(Stdio::null()).kill_on_drop(true);
        let r = tokio::time::timeout(Duration::from_secs(20), c.output()).await;
        if let Some(f) = secret { let _ = std::fs::remove_file(f); }
        let err = match r {
            Ok(Ok(o)) if o.status.success() => return Ok(p.to_string_lossy().into_owned()),
            Ok(Ok(o)) => String::from_utf8_lossy(&o.stderr).into_owned(),
            Ok(Err(e)) => e.to_string(),
            Err(_) => "timed out".into(),
        };
        let _ = std::fs::remove_dir(&p);
        eprintln!("mount {kind} {host}: {}", err.trim());
        Err(if kind == "nfs" && err.contains("denied") { Error::Denied("The server does not share this folder with the TV.".into()) }
            else if err.contains("error(13)") || err.to_lowercase().contains("permission denied") { Error::Denied("The user name or password was not accepted.".into()) }
            else if err.contains("error(2)") || err.contains("No such file") { Error::NotFound("The shared folder does not exist.".into()) }
            else { Error::Failed("The server could not be reached.".into()) })
    }
    async fn unmount(&self, id: &str) -> Result<()> { id_ok(id)?; self.umount(id).await; Ok(()) }
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let root = std::env::var_os("TVOS_MOUNT_DIR").map_or_else(|| PathBuf::from("/run/tvos/net"), Into::into);
    std::fs::DirBuilder::new().recursive(true).mode(0o755).create(&root)?;
    let _bus = zbus::connection::Builder::system()?.serve_at("/org/tvos/Mount1", Mounts { root })?.name("org.tvos.Mount1")?.build().await?;
    std::future::pending::<()>().await;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn arguments_are_checked() {
        assert!(check("smb", "nas.local", "Media/Films", &["me", "p,w=1", ""]).is_ok());
        assert!(check("nfs", "fd00::1", "/export/x", &[]).is_ok());
        for (k, h, s, p) in [("ext4", "h", "s", ""), ("smb", "-o", "s", ""), ("smb", "h/x", "s", ""), ("smb", "h", "", ""), ("smb", "h", "a/../b", ""), ("smb", "h", "s", "x\nuid=0"), ("smb", "h,exec", "s", "")] {
            assert!(check(k, h, s, &[p]).is_err(), "{k} {h} {s}");
        }
        assert!(id_ok("smb-12").is_ok() && id_ok("../x").is_err() && id_ok("").is_err());
    }
}
