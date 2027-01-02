//! Installing, updating and removing the browser and Flatpak apps.
use anyhow::{bail, Result};
use std::{path::{Path, PathBuf}, process::Stdio};
use tokio::{io::{AsyncBufReadExt, AsyncReadExt, BufReader}, process::Command};

pub fn runtimes() -> PathBuf { std::env::var_os("TVOS_RUNTIMES").map(Into::into).unwrap_or_else(|| common::state_dir().join("runtimes")) }
pub fn libexec() -> PathBuf { std::env::var_os("TVOS_LIBEXEC").map(Into::into).unwrap_or_else(|| "/usr/libexec/tvos".into()) }
pub fn flatpak_dir() -> PathBuf { common::state_dir().join("flatpak") }

pub fn chrome_version() -> Option<String> {
    let d = runtimes().join("chrome");
    d.join("chrome").exists().then(|| std::fs::read_link(d).ok())??.to_str()?.strip_prefix("chrome-").map(Into::into)
}

/// "NN message" from chrome-install, or flatpak's "Installing 7/8... 85%", where 7/8 counts the app's parts.
fn progress(line: &str) -> Option<(i32, String)> {
    if let Some((n, text)) = line.split_once(' ') {
        if let Ok(n) = n.parse() { return Some((n, text.into())); }
    }
    let end = line.rfind('%')?;
    let digits = line[..end].rsplit(|c: char| !c.is_ascii_digit()).next()?;
    let percent: i32 = digits.parse().ok()?;
    let part = line.split_whitespace().find_map(|w| {
        let (n, of) = w.trim_end_matches(|c: char| !c.is_ascii_digit()).split_once('/')?;
        Some((n.parse::<i32>().ok()?, of.parse::<i32>().ok()?))
    });
    let overall = match part { Some((n, of)) if n >= 1 && n <= of => ((n - 1) * 100 + percent) / of, _ => percent };
    Some((overall, "Downloading".into()))
}

/// Runs a command, reporting progress below 100; the error is its last line of stderr.
async fn run(mut cmd: Command, mut report: impl FnMut(i32, String)) -> Result<()> {
    let mut child = cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).kill_on_drop(true).spawn()?;
    let mut out = BufReader::new(child.stdout.take().unwrap());
    let mut err = BufReader::new(child.stderr.take().unwrap()).lines();
    let last = async {
        let mut last = String::new();
        while let Ok(Some(l)) = err.next_line().await {
            if !l.trim().is_empty() { last = l; }
        }
        last
    };
    let lines = async {
        // Progress bars redraw their line with a carriage return.
        let (mut shown, mut line, mut last) = (-1, vec![], String::new());
        while let Ok(b) = out.read_u8().await {
            if b != b'\r' && b != b'\n' { line.push(b); continue; }
            let l = String::from_utf8_lossy(&std::mem::take(&mut line)).trim().to_owned();
            if let Some((n, text)) = progress(&l) {
                if n < 100 && n > shown { shown = n; report(n, text); }
            } else if !l.is_empty() { last = l; }
        }
        last
    };
    let (error, printed) = tokio::join!(last, lines);
    let last = if error.is_empty() { printed } else { error };
    if !child.wait().await?.success() {
        let text = last.trim_start_matches("chrome-install: ").trim_start_matches("error: ");
        bail!("{}", if text.is_empty() { "it stopped unexpectedly" } else { text });
    }
    Ok(())
}

pub async fn chrome(report: impl FnMut(i32, String)) -> Result<()> { run(Command::new(libexec().join("chrome-install")), report).await }

pub async fn chrome_offered() -> Option<String> {
    let o = Command::new(libexec().join("chrome-install")).arg("--check").output().await.ok()?;
    o.status.success().then(|| String::from_utf8_lossy(&o.stdout).trim().into())
}

fn flatpak(args: &[&str]) -> Command {
    let mut c = Command::new("flatpak");
    c.args(args).env("FLATPAK_USER_DIR", flatpak_dir()).env("LC_ALL", "C.UTF-8");
    c
}

/// flatpak shows progress only on a terminal, so script(1) gives it one. `args` hold no shell characters: app ids are
/// checked when the manifest is read.
fn flatpak_with_progress(args: &[&str]) -> Command {
    let mut c = Command::new("script");
    c.arg("--quiet").arg("--return").arg("--flush").arg("--command").arg(format!("flatpak {}", args.join(" "))).arg("/dev/null");
    c.env("FLATPAK_USER_DIR", flatpak_dir()).env("LC_ALL", "C.UTF-8").env("TERM", "dumb").env("COLUMNS", "120");
    c
}

pub async fn flatpak_install(id: &str, mut report: impl FnMut(i32, String)) -> Result<()> {
    let remote = std::env::var("TVOS_FLATPAK_REMOTE").unwrap_or_else(|_| "https://dl.flathub.org/repo/flathub.flatpakrepo".into());
    report(1, "Contacting the app store".into());
    std::fs::create_dir_all(flatpak_dir())?;
    run(flatpak(&["remote-add", "--user", "--if-not-exists", "tv-apps", &remote]), |_, _| {}).await?;
    report(3, "Downloading".into());
    run(flatpak_with_progress(&["install", "--user", "-y", "--or-update", "tv-apps", id]), |n, text| report(3 + n * 97 / 100, text)).await
}
pub async fn flatpak_update(id: &str, report: impl FnMut(i32, String)) -> Result<()> {
    run(flatpak_with_progress(&["update", "--user", "-y", id]), report).await
}
pub async fn flatpak_remove(id: &str) -> Result<()> {
    run(flatpak(&["uninstall", "--user", "--noninteractive", id]), |_, _| {}).await?;
    // Shared runtimes that nothing uses any more.
    let _ = run(flatpak(&["uninstall", "--user", "--noninteractive", "--unused"]), |_, _| {}).await;
    Ok(())
}
async fn names(args: &[&str]) -> Vec<String> {
    match flatpak(args).output().await {
        Ok(o) => String::from_utf8_lossy(&o.stdout).lines().map(|l| l.trim().to_owned()).filter(|l| !l.is_empty()).collect(),
        Err(_) => vec![],
    }
}
pub async fn flatpak_installed() -> Vec<String> {
    if !flatpak_dir().join("repo").exists() { return vec![]; }
    names(&["list", "--user", "--app", "--columns=application"]).await
}
pub async fn flatpak_updates() -> Vec<String> {
    if !flatpak_dir().join("repo").exists() { return vec![]; }
    names(&["remote-ls", "--user", "--updates", "--app", "--columns=application"]).await
}
pub async fn flatpak_kill(id: &str) { let _ = flatpak(&["kill", id]).output().await; }

/// Removes a directory tree that must lie inside the profiles directory.
pub fn remove_data(profiles: &Path, app: &str) -> std::io::Result<()> {
    for p in std::fs::read_dir(profiles).into_iter().flatten().flatten() {
        let d = p.path().join("apps").join(app);
        if d.is_dir() && !d.is_symlink() { std::fs::remove_dir_all(d)?; }
    }
    Ok(())
}

/// Gives the browser profiles of one app to another that has none yet, and leaves the first app's other files.
pub fn move_browser(profiles: &Path, from: &str, to: &str) {
    for p in std::fs::read_dir(profiles).into_iter().flatten().flatten() {
        let (old, new) = (p.path().join("apps").join(from).join("chrome"), p.path().join("apps").join(to));
        if !old.is_dir() || new.exists() { continue; }
        if let Err(e) = std::fs::create_dir_all(&new).and_then(|()| std::fs::rename(&old, new.join("chrome"))) { eprintln!("moving {}: {e}", old.display()); }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn browser_profiles_move_once() {
        let d = std::env::temp_dir().join(format!("tvos-move-{}", std::process::id()));
        let apps = d.join("default/apps");
        std::fs::create_dir_all(apps.join("a/chrome/Default")).unwrap();
        move_browser(&d, "a", "a-web");
        assert!(apps.join("a-web/chrome/Default").is_dir() && !apps.join("a/chrome").exists());
        std::fs::create_dir_all(apps.join("a/chrome/Other")).unwrap();
        move_browser(&d, "a", "a-web");
        assert!(!apps.join("a-web/chrome/Other").exists());
        std::fs::remove_dir_all(&d).unwrap();
    }
    #[test]
    fn progress_lines() {
        assert_eq!(progress("42 Downloading Google Chrome"), Some((42, "Downloading Google Chrome".into())));
        assert_eq!(progress("Installing 1/2… ███ 37%  1.2 MB/s").map(|p| p.0), Some(18));
        assert_eq!(progress("Installing 7/8… 85%").map(|p| p.0), Some(85 + 600).map(|n| n / 8));
        assert_eq!(progress("Looking for matches"), None);
    }
}
