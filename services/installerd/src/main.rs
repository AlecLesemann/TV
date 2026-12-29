//! tvos-installerd: writes the running installation medium to an internal disk. Started only when booted from the ISO.
//!
//! The partition layout is the image build's own (`repart.d`); the root image and boot files are copied unchanged from
//! the medium, so an installed system is identical to the tested one.
use common::{failed, Error, Result};
use serde_json::{json, Value};
use std::{fs, path::{Path, PathBuf}, process::Stdio};
use tokio::{process::Command, sync::Mutex};
use zbus::{interface, object_server::SignalEmitter};

const MEDIUM: &str = "/run/tvosmedium";
const WORK: &str = "/run/tvos-installer";
const MIN_SIZE: u64 = 16_000_000_000;

struct Installer { busy: std::sync::Arc<Mutex<()>> }

async fn run(cmd: &str, args: &[&str]) -> Result<String> {
    let o = Command::new(cmd).args(args).stdin(Stdio::null()).output().await.map_err(failed)?;
    if !o.status.success() {
        let err = String::from_utf8_lossy(&o.stderr);
        eprintln!("{cmd} {args:?} failed: {err}");
        return Err(Error::Failed(format!("{cmd}: {}", err.lines().last().unwrap_or("unknown error"))));
    }
    Ok(String::from_utf8_lossy(&o.stdout).into_owned())
}

fn mounted_under(dev: &Value, prefix: &str) -> bool {
    dev["mountpoints"].as_array().is_some_and(|m| m.iter().any(|p| p.as_str().is_some_and(|p| p.starts_with(prefix))))
        || dev["children"].as_array().is_some_and(|c| c.iter().any(|d| mounted_under(d, prefix)))
}

/// What the user would lose, in plain words.
fn contents(dev: &Value) -> String {
    let parts = dev["children"].as_array().cloned().unwrap_or_default();
    let has = |k: &str, f: &dyn Fn(&str) -> bool| parts.iter().chain([dev]).any(|p| p[k].as_str().is_some_and(f));
    if has("partlabel", &|l| l == "tvos-data") { "SmartTV OS".into() }
    else if has("fstype", &|t| t == "ntfs" || t == "BitLocker") { "Windows or Windows files".into() }
    else if has("fstype", &|t| matches!(t, "ext4" | "btrfs" | "xfs" | "crypto_LUKS" | "LVM2_member")) { "Linux or other files".into() }
    else if !parts.is_empty() || dev["fstype"].is_string() { "Other files".into() }
    else { "Empty".into() }
}

/// Turn `lsblk` output into the interface's disk list. Offers only writable whole disks that are large enough.
fn parse_disks(lsblk: &Value) -> Vec<Value> {
    lsblk["blockdevices"].as_array().into_iter().flatten()
        .filter(|d| d["type"] == "disk" && d["ro"] != true && d["size"].as_u64().unwrap_or(0) >= MIN_SIZE)
        .filter(|d| !d["name"].as_str().is_some_and(|n| n.starts_with("zram")))
        .map(|d| json!({
            "id": d["path"],
            "model": d["model"].as_str().map(str::trim).filter(|m| !m.is_empty()).unwrap_or("Disk"),
            "size": d["size"],
            "removable": d["rm"] == true || d["hotplug"] == true || d["tran"] == "usb",
            "contents": contents(d),
            "is_boot_medium": mounted_under(d, MEDIUM),
        })).collect()
}

async fn disks() -> Result<Vec<Value>> {
    let out = run("lsblk", &["-J", "-b", "-o", "NAME,PATH,TYPE,SIZE,MODEL,RM,HOTPLUG,RO,TRAN,FSTYPE,PARTLABEL,MOUNTPOINTS"]).await?;
    Ok(parse_disks(&serde_json::from_str(&out).map_err(failed)?))
}

/// The shared partition definitions, plus what goes into each partition.
fn write_definitions(from: &Path, to: &Path, version: &str) -> std::io::Result<()> {
    let _ = fs::remove_dir_all(to);
    fs::create_dir_all(to)?;
    for f in fs::read_dir(from)? {
        let f = f?;
        let name = f.file_name().to_string_lossy().into_owned();
        let extra = match name.as_str() {
            "10-esp.conf" => format!("CopyFiles={MEDIUM}/tvos/esp:/\n"),
            "20-slot-a.conf" => format!("Label=tvos_{version}\nCopyBlocks={MEDIUM}/tvos/root.erofs\n"),
            _ => String::new(),
        };
        fs::write(to.join(name), fs::read_to_string(f.path())? + &extra)?;
    }
    Ok(())
}

fn image_version() -> String {
    fs::read_to_string("/usr/lib/os-release").unwrap_or_default().lines()
        .find_map(|l| l.strip_prefix("IMAGE_VERSION=")).unwrap_or("0").trim_matches('"').into()
}

async fn install(disk: &str, e: &SignalEmitter<'_>) -> Result<()> {
    let defs = PathBuf::from(WORK).join("repart.d");
    write_definitions(Path::new("/usr/share/tvos/repart.d"), &defs, &image_version()).map_err(failed)?;
    Installer::progress(e, 1, "Preparing the disk").await?;
    // The live system never mounts internal disks itself, but udisks may have.
    let _ = run("sh", &["-c", "for p in $(lsblk -nro PATH \"$1\"); do umount -q \"$p\"; swapoff \"$p\" 2>/dev/null; done; true", "sh", disk]).await;

    let total = fs::metadata(format!("{MEDIUM}/tvos/root.erofs")).map_err(failed)?.len().max(1);
    let mut child = Command::new("systemd-repart")
        .args(["--dry-run=no", "--empty=force", "--discard=yes", "--definitions"]).arg(&defs).arg(disk)
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped()).kill_on_drop(true).spawn().map_err(failed)?;
    let io = format!("/proc/{}/io", child.id().unwrap_or(0));
    let mut stderr = child.stderr.take().unwrap();
    let log = tokio::spawn(async move { let mut s = String::new(); let _ = tokio::io::AsyncReadExt::read_to_string(&mut stderr, &mut s).await; s });
    let status = loop {
        tokio::select! {
            s = child.wait() => break s.map_err(failed)?,
            _ = tokio::time::sleep(std::time::Duration::from_secs(1)) => {
                let written = fs::read_to_string(&io).ok()
                    .and_then(|t| t.lines().find_map(|l| l.strip_prefix("wchar: ").and_then(|v| v.parse::<u64>().ok()))).unwrap_or(0);
                Installer::progress(e, 2 + (written.min(total) * 88 / total) as i32, "Copying the system").await?;
            }
        }
    };
    let log = log.await.unwrap_or_default();
    if !status.success() {
        eprintln!("systemd-repart failed:\n{log}");
        return Err(Error::Failed(format!("Could not write to the disk. {}", log.lines().last().unwrap_or(""))));
    }
    Installer::progress(e, 92, "Finishing").await?;
    let _ = run("udevadm", &["settle", "--timeout=20"]).await;

    // Firmware boot entry. If this fails, the removable-media path EFI/BOOT/BOOTX64.EFI on the disk still works.
    if Path::new("/sys/firmware/efi/efivars").exists() {
        if let Ok(list) = run("efibootmgr", &[]).await {
            for old in boot_entries(&list) { let _ = run("efibootmgr", &["-q", "-b", &old, "-B"]).await; }
        }
        let _ = run("efibootmgr", &["-q", "-c", "-d", disk, "-p", "1", "-L", "SmartTV OS", "-l", r"\EFI\systemd\systemd-bootx64.efi"]).await;
    }
    run("sync", &[]).await?;
    Ok(())
}

/// Numbers of our own old firmware entries.
fn boot_entries(list: &str) -> Vec<String> {
    list.lines().filter_map(|l| {
        let (num, rest) = l.strip_prefix("Boot")?.split_at_checked(4)?;
        (num.chars().all(|c| c.is_ascii_hexdigit()) && rest.trim_start_matches('*').trim_start().starts_with("SmartTV OS")).then(|| num.to_string())
    }).collect()
}

#[interface(name = "org.tvos.Installer1")]
impl Installer {
    async fn disks(&self) -> Result<String> { Ok(Value::from(disks().await?).to_string()) }

    async fn install(&self, disk: String, confirm: String, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> Result<()> {
        if disk != confirm { return Err(Error::InvalidArgument("confirm must equal disk".into())); }
        let found = disks().await?.into_iter().find(|d| d["id"] == disk.as_str()).ok_or_else(|| Error::NotFound(format!("no such disk {disk}")))?;
        if found["is_boot_medium"] == true { return Err(Error::Denied("this is the disk the installer runs from".into())); }
        let guard = self.busy.clone().try_lock_owned().map_err(|_| Error::Denied("already installing".into()))?;
        let e = e.to_owned();
        tokio::spawn(async move {
            let _guard = guard;
            let (percent, message) = match install(&disk, &e).await {
                Ok(()) => (100, "Installed".to_string()),
                Err(Error::Failed(m)) => (-1, m),
                Err(x) => (-1, x.to_string()),
            };
            let _ = Installer::progress(&e, percent, &message).await;
        });
        Ok(())
    }

    #[zbus(signal)]
    async fn progress(e: &SignalEmitter<'_>, percent: i32, message: &str) -> zbus::Result<()>;
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let _bus = zbus::connection::Builder::system()?.serve_at("/org/tvos/Installer1", Installer { busy: Default::default() })?
        .name("org.tvos.Installer1")?.build().await?;
    std::future::pending::<()>().await;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn disk_list() {
        let d = parse_disks(&json!({"blockdevices": [
            {"name":"sda","path":"/dev/sda","type":"disk","size":500_000_000_000u64,"model":" WDC ","rm":false,"ro":false,"tran":"sata",
             "children":[{"fstype":"ntfs","mountpoints":[null]}]},
            {"name":"sdb","path":"/dev/sdb","type":"disk","size":32_000_000_000u64,"rm":true,"ro":false,"tran":"usb","fstype":"iso9660",
             "children":[{"fstype":"iso9660","mountpoints":["/run/tvosmedium"]}]},
            {"name":"sdc","path":"/dev/sdc","type":"disk","size":8_000_000_000u64,"ro":false},
            {"name":"zram0","path":"/dev/zram0","type":"disk","size":80_000_000_000u64,"ro":false},
            {"name":"sr0","path":"/dev/sr0","type":"rom","size":80_000_000_000u64,"ro":false}]}));
        assert_eq!(d.len(), 2);
        assert_eq!((d[0]["model"].as_str(), d[0]["contents"].as_str(), &d[0]["is_boot_medium"]), (Some("WDC"), Some("Windows or Windows files"), &json!(false)));
        assert_eq!((&d[1]["is_boot_medium"], &d[1]["removable"]), (&json!(true), &json!(true)));
    }
    #[test]
    fn finds_only_our_boot_entries() {
        let l = "BootCurrent: 0001\nBootOrder: 0001,000A\nBoot0001* Windows Boot Manager\nBoot000A* SmartTV OS\tHD(1)\nBoot0002  SmartTV OS";
        assert_eq!(boot_entries(l), ["000A", "0002"]);
    }
    #[test]
    fn definitions_match_the_image_build() {
        let to = std::env::temp_dir().join(format!("tvos-defs-{}", std::process::id()));
        write_definitions(Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../image/repart.d")), &to, "9.9").unwrap();
        assert!(fs::read_to_string(to.join("20-slot-a.conf")).unwrap().contains("Label=tvos_9.9\nCopyBlocks="));
        assert!(fs::read_to_string(to.join("10-esp.conf")).unwrap().contains("CopyFiles="));
        assert!(fs::read_to_string(to.join("21-slot-b.conf")).unwrap().contains("Label=_empty"));
        let _ = fs::remove_dir_all(to);
    }
}
