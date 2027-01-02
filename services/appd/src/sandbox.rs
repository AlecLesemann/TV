//! Command lines for each kind of app.
//!
//! Web apps run in bubblewrap: a read-only system, their own data directory and nothing else of the TV's state. They
//! get the network, display, sound and GPU, but no D-Bus, so a compromised site cannot reach TV services or the data of
//! another app. The browser's own renderer sandbox works inside it.
use std::path::Path;

pub struct WebApp<'a> {
    pub id: &'a str,
    pub url: &'a str,
    pub user_agent: &'a str,
    pub data: &'a Path,
    pub runtimes: &'a Path,
    pub runtime_dir: &'a Path,
    pub wayland: &'a Path,
    pub libexec: &'a Path,
    pub lang: &'a str,
}

/// The TV's time zone by name, or nothing. /etc/localtime leads to the TV's own state, which an app cannot see: without
/// this, browsers believe that they are in UTC and show wrong times, and YouTube is reported to cut videos short for them.
fn time_zone(link: &Path) -> Option<String> {
    Some(std::fs::canonicalize(link).ok()?.strip_prefix("/usr/share/zoneinfo").ok()?.to_string_lossy().into_owned())
}

pub fn web(a: &WebApp) -> Vec<String> {
    let mut v: Vec<String> = vec![];
    let mut add = |args: &[&str]| v.extend(args.iter().map(|s| s.to_string()));
    let p = |p: &Path| p.to_string_lossy().into_owned();
    let (data, runtimes, run) = (p(a.data), p(a.runtimes), p(a.runtime_dir));

    // On the TV this is a copy of bwrap with an AppArmor profile that allows the browser's nested sandbox
    // (image/overlay/etc/apparmor.d/tvos-web-sandbox).
    let own = a.libexec.join("web-sandbox");
    add(&[&if own.exists() { p(&own) } else { "/usr/bin/bwrap".into() }, "--die-with-parent", "--new-session", "--unshare-pid", "--unshare-ipc", "--unshare-uts", "--hostname", "tv", "--cap-drop", "ALL"]);
    add(&["--ro-bind", "/usr", "/usr", "--ro-bind", "/etc", "/etc"]);
    for (link, target) in [("/bin", "usr/bin"), ("/sbin", "usr/sbin"), ("/lib", "usr/lib"), ("/lib64", "usr/lib64")] { add(&["--symlink", target, link]); }
    add(&["--proc", "/proc", "--dev", "/dev", "--dev-bind-try", "/dev/dri", "/dev/dri", "--tmpfs", "/dev/shm"]);
    add(&["--ro-bind-try", "/sys/dev/char", "/sys/dev/char", "--ro-bind-try", "/sys/devices", "/sys/devices", "--ro-bind-try", "/sys/class/drm", "/sys/class/drm"]);
    // DNS configuration that /etc/resolv.conf links to.
    for d in ["/run/systemd/resolve", "/run/NetworkManager/resolv.conf"] { add(&["--ro-bind-try", d, d]); }
    add(&["--tmpfs", "/tmp", "--perms", "0700", "--dir", &run]);
    add(&["--bind", &p(a.wayland), &format!("{run}/wayland-0")]);
    for s in ["pipewire-0", "pulse/native"] { add(&["--bind-try", &format!("{run}/{s}"), &format!("{run}/{s}")]); }
    add(&["--ro-bind", &runtimes, &runtimes, "--bind", &data, &data, "--chdir", &data]);
    if !a.libexec.starts_with("/usr") { add(&["--ro-bind", &p(a.libexec), &p(a.libexec)]); }
    add(&["--clearenv"]);
    for (k, val) in [("PATH", "/usr/bin"), ("HOME", &data), ("LANG", a.lang), ("XDG_RUNTIME_DIR", &run), ("WAYLAND_DISPLAY", "wayland-0"), ("XDG_SESSION_TYPE", "wayland"), ("LIBVA_DRIVERS_PATH", "/usr/lib/tvos/dri:/usr/lib/x86_64-linux-gnu/dri"), ("TVOS_RUNTIMES", &runtimes)] {
        add(&["--setenv", k, val]);
    }
    if let Some(zone) = time_zone(Path::new("/etc/localtime")) { add(&["--setenv", "TZ", &zone]); }
    if let Ok(flags) = std::env::var("TVOS_BROWSER_FLAGS") { add(&["--setenv", "TVOS_BROWSER_FLAGS", &flags]); }
    add(&["--", &p(&a.libexec.join("runtime-web")), "--app-id", a.id, "--url", a.url, "--data-dir", &data]);
    if !a.user_agent.is_empty() { add(&["--user-agent", a.user_agent]); }
    v
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn time_zone_through_two_links() {
        let dir = std::env::temp_dir().join(format!("appd-zone-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (state, etc) = (dir.join("state"), dir.join("etc"));
        std::os::unix::fs::symlink("/usr/share/zoneinfo/America/Vancouver", &state).unwrap();
        std::os::unix::fs::symlink(&state, &etc).unwrap();
        let (found, none) = (time_zone(&etc), time_zone(&dir.join("nothing")));
        std::fs::remove_dir_all(&dir).unwrap();
        assert_eq!(found.as_deref(), Some("America/Vancouver"));
        assert_eq!(none, None);
    }
}
