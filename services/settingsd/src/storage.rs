//! Space on the TV and removable drives.
use crate::bus::{call, objects, prop, watch, Objects, Props};
use crate::ctx::Ctx;
use common::{failed, state_dir, Error, Result};
use serde_json::{json, Value};
use std::ffi::CString;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value as V};
use zbus::{interface, object_server::SignalEmitter};

const UDISKS: &str = "org.freedesktop.UDisks2";
const DRIVE: &str = "org.freedesktop.UDisks2.Drive";
const BLOCK: &str = "org.freedesktop.UDisks2.Block";
const FS: &str = "org.freedesktop.UDisks2.Filesystem";
/// Directories that Chromium-based browsers and Firefox rebuild by themselves.
const CACHES: &[&str] = &["Cache", "Code Cache", "GPUCache", "GrShaderCache", "ShaderCache", "DawnGraphiteCache", "DawnWebGPUCache", "cache2", "startupCache", ".cache", "thumbnails", "artwork-cache"];

/// (total, free) bytes of the filesystem holding a path.
fn space(p: &Path) -> Option<(u64, u64)> {
    let c = CString::new(p.as_os_str().as_encoded_bytes()).ok()?;
    let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
    // SAFETY: the path is NUL-terminated and `s` is a valid statvfs to fill in.
    if unsafe { libc::statvfs(c.as_ptr(), &mut s) } != 0 {
        return None;
    }
    Some((s.f_blocks as u64 * s.f_frsize as u64, s.f_bavail as u64 * s.f_frsize as u64))
}

/// (all, caches) bytes on disk under a directory. Never follows links.
fn measure(dir: &Path, in_cache: bool) -> (u64, u64) {
    let (mut all, mut cache) = (0, 0);
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let Ok(m) = e.path().symlink_metadata() else { continue };
        let size = m.blocks() * 512;
        let c = in_cache || m.is_dir() && is_cache(&e.file_name().to_string_lossy());
        all += size;
        cache += if c { size } else { 0 };
        if m.is_dir() {
            let (a, k) = measure(&e.path(), c);
            all += a;
            cache += k;
        }
    }
    (all, cache)
}

fn is_cache(name: &str) -> bool {
    CACHES.contains(&name)
}

/// Empties every cache directory and returns the bytes freed.
fn clear(dir: &Path) -> u64 {
    let mut freed = 0;
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let Ok(m) = e.path().symlink_metadata() else { continue };
        if !m.is_dir() {
            continue;
        }
        if is_cache(&e.file_name().to_string_lossy()) {
            let size = measure(&e.path(), true).0;
            // The directory stays: a running browser expects it.
            for inner in std::fs::read_dir(e.path()).into_iter().flatten().flatten() {
                let p = inner.path();
                let _ = if p.symlink_metadata().is_ok_and(|m| m.is_dir()) { std::fs::remove_dir_all(&p) } else { std::fs::remove_file(&p) };
            }
            freed += size.saturating_sub(measure(&e.path(), true).0);
        } else {
            freed += clear(&e.path());
        }
    }
    freed
}

fn path_of(v: Option<&OwnedValue>) -> Option<OwnedObjectPath> {
    v?.try_clone().ok()?.try_into().ok()
}

/// The media library's name for a drive (services/mediad/src/usb.rs): its UUID, or FNV-1a of the udisks path without one.
fn media_id(uuid: &str, block: &str) -> String {
    if !uuid.is_empty() {
        return format!("usb-{uuid}");
    }
    format!("usb-{:016x}", block.bytes().fold(0xcbf29ce484222325u64, |h, b| (h ^ b as u64).wrapping_mul(0x100000001b3)))
}

struct Volume {
    block: String,
    drive: String,
    uuid: String,
    mounts: Vec<PathBuf>,
    label: String,
    size: u64,
}

fn removable(p: &Props) -> bool {
    let is = |n: &str| prop::<bool>(p, n).unwrap_or(false);
    // USB hard drives do not call themselves removable.
    (is("Removable") || is("MediaRemovable") || prop::<String>(p, "ConnectionBus").is_some_and(|b| b == "usb")) && !is("Optical")
}

fn volumes(o: &Objects) -> Vec<Volume> {
    let mut out = vec![];
    for (path, i) in o {
        let (Some(b), Some(f)) = (i.get(BLOCK), i.get(FS)) else { continue };
        let Some(drive) = path_of(b.get("Drive")) else { continue };
        let Some(d) = o.get(&drive).and_then(|i| i.get(DRIVE)) else { continue };
        // The installer's own USB stick is not a drive to unplug.
        if !removable(d) || prop::<bool>(b, "HintIgnore").unwrap_or(false) {
            continue;
        }
        let mounts: Vec<Vec<u8>> = f.get("MountPoints").and_then(|v| v.try_clone().ok()?.try_into().ok()).unwrap_or_default();
        let mounts: Vec<PathBuf> = mounts.into_iter().map(|m| String::from_utf8_lossy(&m).trim_end_matches('\0').into()).collect();
        if mounts.iter().any(|m| m == Path::new("/") || m == Path::new("/var") || m.starts_with("/boot")) {
            continue;
        }
        let label = prop::<String>(b, "IdLabel").filter(|l| !l.is_empty());
        let model = format!("{} {}", prop::<String>(d, "Vendor").unwrap_or_default(), prop::<String>(d, "Model").unwrap_or_default());
        let label = label.unwrap_or_else(|| if model.trim().is_empty() { "USB drive".into() } else { model.trim().into() });
        out.push(Volume { block: path.to_string(), drive: drive.to_string(), uuid: prop::<String>(b, "IdUUID").unwrap_or_default().to_lowercase(), mounts, label, size: prop::<u64>(b, "Size").unwrap_or(0) });
    }
    out.sort_by(|a, b| a.block.cmp(&b.block));
    out
}

pub struct Storage {
    ctx: Ctx,
}

impl Storage {
    pub fn new(ctx: Ctx) -> Self {
        if let Some(sys) = ctx.system.clone() {
            let ctx = ctx.clone();
            tokio::spawn(async move {
                let mut rx = watch(sys, UDISKS);
                while rx.recv().await.is_some() {
                    ctx.emit("Storage1", "Changed", &()).await;
                }
            });
        }
        Storage { ctx }
    }
}

#[interface(name = "org.tvos.Storage1")]
impl Storage {
    async fn usage(&self) -> Result<String> {
        tokio::task::spawn_blocking(|| {
            let dir = state_dir();
            let (total, free) = space(&dir).ok_or_else(|| Error::Failed("cannot read the disk".into()))?;
            let (profiles, cache) = measure(&dir.join("profiles"), false);
            let (runtimes, runtime_cache) = measure(&dir.join("runtimes"), false);
            let (flatpak, _) = measure(Path::new("/var/lib/flatpak"), false);
            let (all, all_cache) = measure(&dir, false);
            let apps = profiles + runtimes + flatpak - cache - runtime_cache;
            let used = total.saturating_sub(free);
            let system = space(Path::new("/")).map_or(0, |(t, f)| t - f);
            // On the TV the system is on its own partition, which is not part of `total`.
            let other = used.saturating_sub(apps + all_cache).max(all.saturating_sub(profiles + runtimes));
            Ok(json!({"total": total, "free": free, "apps": apps, "cache": all_cache, "system": system, "other": other}).to_string())
        })
        .await
        .map_err(failed)?
    }

    async fn drives(&self) -> Result<String> {
        let Some(sys) = &self.ctx.system else { return Ok("[]".into()) };
        let o = objects(sys, UDISKS, "/org/freedesktop/UDisks2").await.unwrap_or_default();
        let l: Vec<Value> = volumes(&o)
            .into_iter()
            .map(|v| {
                let mount = v.mounts.first();
                json!({"id": v.block, "name": v.label, "size": v.size, "free": mount.and_then(|m| space(m)).map(|s| s.1), "mounted": mount.is_some(), "path": mount})
            })
            .collect();
        Ok(Value::from(l).to_string())
    }

    async fn eject(&self, id: &str) -> Result<()> {
        let sys = self.ctx.system()?;
        let o = objects(sys, UDISKS, "/org/freedesktop/UDisks2").await.map_err(failed)?;
        let all = volumes(&o);
        let drive = all.iter().find(|v| v.block == id).map(|v| v.drive.clone()).ok_or_else(|| Error::NotFound("no such drive".into()))?;
        let options = || std::collections::HashMap::<&str, V>::new();
        // The media library mounts drives, and would mount this one again unless it is told.
        for v in all.iter().filter(|v| v.drive == drive) {
            const M: &str = "org.tvos.Media1";
            let _ = self.ctx.session.call_method(Some(M), "/org/tvos/Media1", Some(M), "Eject", &(media_id(&v.uuid, &v.block),)).await;
        }
        let all = volumes(&objects(sys, UDISKS, "/org/freedesktop/UDisks2").await.map_err(failed)?);
        // Every partition of the same stick.
        for v in all.iter().filter(|v| v.drive == drive && !v.mounts.is_empty()) {
            call(sys, UDISKS, &v.block, FS, "Unmount", &(options(),)).await.map_err(|e| {
                if e.to_string().contains("DeviceBusy") { Error::Failed("The drive is in use. Stop playback and try again.".into()) } else { failed(e) }
            })?;
        }
        // Not every drive can be powered off; unmounted is safe enough to unplug.
        let _ = call(sys, UDISKS, &drive, DRIVE, "PowerOff", &(options(),)).await;
        Ok(())
    }

    async fn clear_cache(&self) -> Result<u64> {
        tokio::task::spawn_blocking(|| clear(&state_dir())).await.map_err(failed)
    }

    #[zbus(signal)]
    async fn changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn names_drives_as_the_media_library_does() {
        assert_eq!(media_id("1234-abcd", "/x"), "usb-1234-abcd");
        assert_eq!(media_id("", "a"), "usb-af63dc4c8601ec8c"); // published FNV-1a value for "a"
    }
    #[test]
    fn clearing_caches_keeps_everything_else() {
        let d = std::env::temp_dir().join(format!("tvos-storage-{}", std::process::id()));
        let p = d.join("profiles/default/apps/youtube/Default");
        std::fs::create_dir_all(p.join("Cache/Cache_Data")).unwrap();
        std::fs::write(p.join("Cache/Cache_Data/f1"), vec![1; 100_000]).unwrap();
        std::fs::write(p.join("Cookies"), vec![1; 10_000]).unwrap();
        let outside = d.with_extension("outside");
        std::fs::create_dir_all(&outside).unwrap();
        std::fs::write(outside.join("keep"), "x").unwrap();
        std::os::unix::fs::symlink(&outside, p.join("Cache/link")).unwrap();
        assert!(measure(&d, false).1 >= 100_000);
        assert!(clear(&d) >= 100_000);
        assert!(p.join("Cookies").exists() && p.join("Cache").exists() && !p.join("Cache/Cache_Data").exists());
        assert!(outside.join("keep").exists());
        std::fs::remove_dir_all(&d).unwrap();
        std::fs::remove_dir_all(&outside).unwrap();
    }
}
