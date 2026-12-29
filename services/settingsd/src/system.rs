//! Device information, time zone and factory reset.
use crate::ctx::{on_change, Ctx};
use crate::profiles::Profiles;
use common::{failed, state_dir, Error, Result};
use serde_json::{json, Value};
use std::fs::read_to_string;
use std::path::Path;
use zbus::interface;

const ZONES: &str = "/usr/share/zoneinfo";

pub fn valid_zone(name: &str) -> bool {
    !name.is_empty() && !name.contains("..") && !name.starts_with('/') && Path::new(ZONES).join(name).is_file()
}

/// /etc is read-only, so /etc/localtime links to this link.
fn link_zone(name: &str) {
    if !valid_zone(name) {
        return;
    }
    let (link, tmp) = (state_dir().join("localtime"), state_dir().join("localtime.tmp"));
    let _ = std::fs::remove_file(&tmp);
    if let Err(e) = std::os::unix::fs::symlink(Path::new(ZONES).join(name), &tmp).and_then(|()| std::fs::rename(&tmp, &link)) {
        eprintln!("time zone: {e}");
    }
}

fn after<'a>(text: &'a str, key: &str) -> Option<&'a str> {
    text.lines().find_map(|l| l.strip_prefix(key)).map(|v| v.trim_start_matches([' ', '\t', ':', '=']).trim_matches('"').trim())
}

fn graphics() -> String {
    for i in 0..4 {
        let vendor = read_to_string(format!("/sys/class/drm/card{i}/device/vendor")).unwrap_or_default();
        match vendor.trim() {
            "0x8086" => return "Intel".into(),
            "0x1002" => return "AMD".into(),
            "0x10de" => return "NVIDIA".into(),
            _ => {}
        }
    }
    "Unknown".into()
}

pub struct System {
    ctx: Ctx,
    profiles: Profiles,
}

impl System {
    pub fn new(ctx: Ctx, profiles: Profiles) -> Self {
        link_zone(&ctx.get_str("system.timezone"));
        on_change(&ctx, &["system.timezone"], |_, v| async move { link_zone(v.as_str().unwrap_or("")) });
        System { ctx, profiles }
    }
}

#[interface(name = "org.tvos.System1")]
impl System {
    fn info(&self) -> String {
        let os = read_to_string("/etc/os-release").unwrap_or_default();
        let dmi = |f: &str| read_to_string(format!("/sys/class/dmi/id/{f}")).unwrap_or_default().trim().to_string();
        let mem = read_to_string("/proc/meminfo").unwrap_or_default();
        let memory = after(&mem, "MemTotal").and_then(|v| v.split(' ').next()?.parse::<u64>().ok()).unwrap_or(0) * 1024;
        let uptime = read_to_string("/proc/uptime").ok().and_then(|u| u.split('.').next()?.parse::<u64>().ok()).unwrap_or(0);
        json!({
            "name": self.ctx.get("system.name"),
            "version": after(&os, "IMAGE_VERSION=").or(after(&os, "VERSION_ID=")).unwrap_or(""),
            "model": format!("{} {}", dmi("sys_vendor"), dmi("product_name")).trim(),
            "cpu": after(&read_to_string("/proc/cpuinfo").unwrap_or_default(), "model name").unwrap_or(""),
            "graphics": graphics(), "memory": memory, "uptime": uptime,
        })
        .to_string()
    }

    fn timezones(&self) -> Result<String> {
        let tab = read_to_string(format!("{ZONES}/tzdata.zi")).or_else(|_| read_to_string(format!("{ZONES}/tzdata/tzdata.zi")));
        // zone1970.tab has exactly the zones a person would choose from.
        let mut z: Vec<String> = match read_to_string(format!("{ZONES}/zone1970.tab")) {
            Ok(t) => t.lines().filter(|l| !l.starts_with('#')).filter_map(|l| l.split('\t').nth(2)).map(Into::into).collect(),
            Err(_) => tab.map_err(failed)?.lines().filter_map(|l| l.strip_prefix("Z ")?.split(' ').next()).map(Into::into).collect(),
        };
        z.push("UTC".into());
        z.sort();
        Ok(Value::from(z).to_string())
    }

    /// tvos-factory-reset.service does the erasing at the next start, before anything has files open.
    async fn factory_reset(&self, confirm: &str) -> Result<()> {
        if confirm != "erase" {
            return Err(Error::InvalidArgument("not confirmed".into()));
        }
        self.profiles.require_unlocked()?;
        std::fs::write(state_dir().join(".factory-reset"), "").map_err(failed)?;
        let sys = self.ctx.system()?;
        sys.call_method(Some("org.freedesktop.login1"), "/org/freedesktop/login1", Some("org.freedesktop.login1.Manager"), "Reboot", &(false,))
            .await
            .map_err(failed)?;
        Ok(())
    }
}
