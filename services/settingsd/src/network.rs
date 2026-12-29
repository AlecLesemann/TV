//! Network state and Wi-Fi, through NetworkManager. Works without any Wi-Fi adapter and picks one up when plugged in.
use crate::bus::{call, get, set, watch, Props};
use crate::ctx::Ctx;
use common::{failed, Error, Result};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use zbus::zvariant::{OwnedObjectPath, Value as V};
use futures_util::StreamExt;
use zbus::{interface, object_server::SignalEmitter, Connection, MatchRule, MessageStream};

const NM: &str = "org.freedesktop.NetworkManager";
const ROOT: &str = "/org/freedesktop/NetworkManager";

macro_rules! nm {
    ($s:literal) => {
        concat!("org.freedesktop.NetworkManager.", $s)
    };
}

type Settings = HashMap<String, Props>;

#[derive(Clone)]
pub struct Network {
    ctx: Ctx,
    last: Arc<Mutex<(String, String)>>,
}

#[derive(Default)]
struct Ap {
    strength: u8,
    key: Security,
    active: bool,
}

#[derive(Default, Clone, Copy, PartialEq, Debug)]
enum Security {
    #[default]
    Open,
    Psk,
    Sae,
    Enterprise,
    Wep,
}

fn security(flags: u32, wpa: u32, rsn: u32) -> Security {
    const PSK: u32 = 0x100;
    const EAP: u32 = 0x200;
    const SAE: u32 = 0x400;
    let all = wpa | rsn;
    if all & PSK != 0 {
        Security::Psk
    } else if all & SAE != 0 {
        Security::Sae
    } else if all & EAP != 0 {
        Security::Enterprise
    } else if flags & 1 != 0 && all == 0 {
        Security::Wep
    } else {
        Security::Open
    }
}

impl Network {
    pub fn new(ctx: Ctx) -> Self {
        Network { ctx, last: Default::default() }
    }

    pub fn start(&self) {
        let Some(sys) = self.ctx.system.clone() else { return };
        let me = self.clone();
        tokio::spawn(async move {
            let mut rx = watch(sys, NM);
            while rx.recv().await.is_some() {
                let s = me.status_json().await.to_string();
                let n = me.networks_json().await.to_string();
                let (s_new, n_new) = {
                    let mut l = me.last.lock().unwrap();
                    let r = (l.0 != s, l.1 != n);
                    *l = (s.clone(), n);
                    r
                };
                if s_new {
                    me.ctx.emit("Network1", "StatusChanged", &(s,)).await;
                }
                if n_new {
                    me.ctx.emit("Network1", "NetworksChanged", &()).await;
                }
            }
        });
    }

    /// (device path, interface name) of the first Wi-Fi adapter.
    async fn wifi(sys: &Connection) -> Option<String> {
        let devices: Vec<OwnedObjectPath> = call(sys, NM, ROOT, NM, "GetDevices", &()).await.ok()?.body().deserialize().ok()?;
        for d in devices {
            if get::<u32>(sys, NM, &d, nm!("Device"), "DeviceType").await == Some(2) {
                return Some(d.to_string());
            }
        }
        None
    }

    async fn path(sys: &Connection, path: &str, iface: &str, prop: &str) -> Option<String> {
        get::<OwnedObjectPath>(sys, NM, path, iface, prop).await.map(|p| p.to_string()).filter(|p| p != "/")
    }

    async fn status_json(&self) -> Value {
        let mut out = json!({"state": "offline", "kind": "none", "ssid": "", "strength": 0, "address": "", "wifi_available": false, "wifi_enabled": false});
        let Some(sys) = &self.ctx.system else { return out };
        let wifi = Self::wifi(sys).await;
        out["wifi_available"] = wifi.is_some().into();
        out["wifi_enabled"] = get::<bool>(sys, NM, ROOT, NM, "WirelessEnabled").await.unwrap_or(false).into();
        let Some(active) = Self::path(sys, ROOT, NM, "PrimaryConnection").await else { return out };
        let connectivity = get::<u32>(sys, NM, ROOT, NM, "Connectivity").await.unwrap_or(0);
        // 0 means that checking is switched off; a primary connection is then the best evidence there is.
        out["state"] = if matches!(connectivity, 0 | 4) { "online" } else { "limited" }.into();
        let kind = get::<String>(sys, NM, &active, nm!("Connection.Active"), "Type").await.unwrap_or_default();
        out["kind"] = if kind.contains("wireless") { "wifi" } else { "ethernet" }.into();
        if let Some(ip) = Self::path(sys, &active, nm!("Connection.Active"), "Ip4Config").await {
            let list: Option<Vec<Props>> = get::<zbus::zvariant::OwnedValue>(sys, NM, &ip, nm!("IP4Config"), "AddressData").await.and_then(|v| v.try_into().ok());
            if let Some(a) = list.iter().flatten().find_map(|a| crate::bus::prop::<String>(a, "address")) {
                out["address"] = a.into();
            }
        }
        if let (true, Some(dev)) = (kind.contains("wireless"), wifi) {
            if let Some(ap) = Self::path(sys, &dev, nm!("Device.Wireless"), "ActiveAccessPoint").await {
                out["ssid"] = Self::ssid(sys, &ap).await.unwrap_or_default().into();
                out["strength"] = get::<u8>(sys, NM, &ap, nm!("AccessPoint"), "Strength").await.unwrap_or(0).into();
            }
        }
        out
    }

    async fn ssid(sys: &Connection, ap: &str) -> Option<String> {
        let v: zbus::zvariant::OwnedValue = get(sys, NM, ap, nm!("AccessPoint"), "Ssid").await?;
        let b: Vec<u8> = v.try_into().ok()?;
        Some(String::from_utf8_lossy(&b).into_owned())
    }

    async fn scan_results(sys: &Connection, dev: &str) -> BTreeMap<String, Ap> {
        let mut found: BTreeMap<String, Ap> = BTreeMap::new();
        let active = Self::path(sys, dev, nm!("Device.Wireless"), "ActiveAccessPoint").await;
        let Ok(m) = call(sys, NM, dev, nm!("Device.Wireless"), "GetAllAccessPoints", &()).await else { return found };
        let aps: Vec<OwnedObjectPath> = m.body().deserialize().unwrap_or_default();
        for ap in aps {
            let Some(ssid) = Self::ssid(sys, &ap).await.filter(|s| !s.is_empty()) else { continue };
            let n = |p: &'static str| get::<u32>(sys, NM, ap.as_str(), nm!("AccessPoint"), p);
            let key = security(n("Flags").await.unwrap_or(0), n("WpaFlags").await.unwrap_or(0), n("RsnFlags").await.unwrap_or(0));
            let strength = get::<u8>(sys, NM, &ap, nm!("AccessPoint"), "Strength").await.unwrap_or(0);
            let is_active = active.as_deref() == Some(ap.as_str());
            // One entry per name: the strongest of several access points.
            let e = found.entry(ssid).or_default();
            if strength >= e.strength {
                e.strength = strength;
                e.key = key;
            }
            e.active |= is_active;
        }
        found
    }

    /// Saved Wi-Fi networks: name to connection path.
    async fn saved(sys: &Connection) -> HashMap<String, String> {
        let mut out = HashMap::new();
        let settings = format!("{ROOT}/Settings");
        let Ok(m) = call(sys, NM, &settings, nm!("Settings"), "ListConnections", &()).await else { return out };
        let paths: Vec<OwnedObjectPath> = m.body().deserialize().unwrap_or_default();
        for p in paths {
            let Ok(m) = call(sys, NM, &p, nm!("Settings.Connection"), "GetSettings", &()).await else { continue };
            let Ok(s) = m.body().deserialize::<Settings>() else { continue };
            let ssid: Option<Vec<u8>> = s.get("802-11-wireless").and_then(|w| w.get("ssid")?.try_clone().ok()?.try_into().ok());
            if let Some(ssid) = ssid {
                out.insert(String::from_utf8_lossy(&ssid).into_owned(), p.to_string());
            }
        }
        out
    }

    async fn networks_json(&self) -> Value {
        let Some(sys) = &self.ctx.system else { return json!([]) };
        let Some(dev) = Self::wifi(sys).await else { return json!([]) };
        let saved = Self::saved(sys).await;
        let mut l: Vec<(Ap, String)> = Self::scan_results(sys, &dev).await.into_iter().map(|(s, a)| (a, s)).collect();
        l.sort_by_key(|(a, s)| (!a.active, !saved.contains_key(s), std::cmp::Reverse(a.strength)));
        l.into_iter()
            .map(|(a, s)| json!({"ssid": s, "strength": a.strength, "secure": a.key != Security::Open, "saved": saved.contains_key(&s), "active": a.active,
                                 "supported": !matches!(a.key, Security::Enterprise | Security::Wep)}))
            .collect()
    }

    async fn join(&self, sys: &Connection, ssid: &str, password: &str) -> std::result::Result<(), String> {
        let dev = Self::wifi(sys).await.ok_or("No Wi-Fi adapter is connected.")?;
        let ap = Self::scan_results(sys, &dev).await.remove(ssid).ok_or("This network is out of range.")?;
        let saved = Self::saved(sys).await.remove(ssid);
        let text = |e: zbus::Error| {
            eprintln!("Wi-Fi: {e}");
            "The network settings were not accepted.".to_string()
        };
        let device = OwnedObjectPath::try_from(dev.clone()).unwrap();
        let none = OwnedObjectPath::try_from("/").unwrap();
        let rule = MatchRule::builder().msg_type(zbus::message::Type::Signal).interface(nm!("Device")).and_then(|r| r.member("StateChanged")).and_then(|r| r.path(dev.clone()));
        let mut changes = MessageStream::for_match_rule(rule.map_err(text)?.build(), sys, None).await.map_err(text)?;
        let (active, created) = match saved {
            Some(path) if password.is_empty() => {
                let p = OwnedObjectPath::try_from(path).unwrap();
                let m = call(sys, NM, ROOT, NM, "ActivateConnection", &(p, device, none)).await.map_err(text)?;
                (m.body().deserialize::<OwnedObjectPath>().map_err(text)?, None)
            }
            old => {
                if ap.key == Security::Psk && !(8..=64).contains(&password.len()) || ap.key == Security::Sae && password.is_empty() {
                    return Err("The password is at least 8 characters.".into());
                }
                let mut s: HashMap<&str, HashMap<&str, V>> = HashMap::new();
                s.insert("connection", HashMap::from([("id", V::from(ssid)), ("type", "802-11-wireless".into()), ("autoconnect", true.into())]));
                s.insert("802-11-wireless", HashMap::from([("ssid", V::from(ssid.as_bytes().to_vec())), ("mode", "infrastructure".into())]));
                match ap.key {
                    Security::Open => {}
                    Security::Psk | Security::Sae => {
                        let km = if ap.key == Security::Psk { "wpa-psk" } else { "sae" };
                        s.insert("802-11-wireless-security", HashMap::from([("key-mgmt", V::from(km)), ("psk", password.into())]));
                    }
                    Security::Enterprise => return Err("Networks that need a user name are not supported.".into()),
                    Security::Wep => return Err("This network uses WEP, which is too old to be safe.".into()),
                }
                if let Some(old) = old {
                    let _ = call(sys, NM, &old, nm!("Settings.Connection"), "Delete", &()).await;
                }
                let m = call(sys, NM, ROOT, NM, "AddAndActivateConnection", &(s, device, none)).await.map_err(text)?;
                let (c, a): (OwnedObjectPath, OwnedObjectPath) = m.body().deserialize().map_err(text)?;
                (a, Some(c))
            }
        };
        // Followed through signals: the states in between are too short to be seen by asking.
        // Device states: 60 needs a password, which nobody can answer here; 100 connected; 120 failed; 30 idle again.
        let mut reason = 0;
        let mut started = false;
        let deadline = tokio::time::sleep(Duration::from_secs(60));
        tokio::pin!(deadline);
        loop {
            // Also asked now and then, in case the connection was up before the first signal.
            let state = tokio::select! {
                _ = &mut deadline => break,
                Some(Ok(m)) = changes.next() => match m.body().deserialize::<(u32, u32, u32)>() {
                    Ok((new, _, r)) => {
                        if matches!(new, 60 | 120) && r != 0 { reason = r; }
                        new
                    }
                    Err(_) => continue,
                },
                _ = tokio::time::sleep(Duration::from_secs(2)) => match get::<u32>(sys, NM, &active, nm!("Connection.Active"), "State").await {
                    Some(2) => 100,
                    Some(0 | 1) => 40,
                    _ => 120,
                },
            };
            match state {
                100 if started || get::<u32>(sys, NM, &active, nm!("Connection.Active"), "State").await == Some(2) => return Ok(()),
                120 => break,
                // Switching networks first takes the old one down, so idle only counts after the start.
                40..=90 => started = true,
                30 if started => break,
                _ => {}
            }
        }
        if let Some(c) = created {
            let _ = call(sys, NM, &c, nm!("Settings.Connection"), "Delete", &()).await;
        }
        Err(match reason {
            // no-secrets, supplicant-disconnect, supplicant-failed, supplicant-timeout
            7..=10 if ap.key != Security::Open => "The password may be wrong.".into(),
            15..=17 => "The router did not give this TV an address.".into(),
            _ => "Could not connect. Try moving closer to the router.".to_string(),
        })
    }
}

#[interface(name = "org.tvos.Network1")]
impl Network {
    async fn status(&self) -> String {
        self.status_json().await.to_string()
    }

    async fn scan(&self) -> Result<()> {
        let sys = self.ctx.system()?;
        let dev = Self::wifi(sys).await.ok_or_else(|| Error::NotSupported("no Wi-Fi adapter".into()))?;
        // Refused when the last scan was moments ago, in which case the results are fresh anyway.
        let _ = call(sys, NM, &dev, nm!("Device.Wireless"), "RequestScan", &(HashMap::<&str, V>::new(),)).await;
        Ok(())
    }

    async fn networks(&self) -> String {
        self.networks_json().await.to_string()
    }

    fn connect(&self, ssid: String, password: String) -> Result<()> {
        let sys = self.ctx.system()?.clone();
        let me = self.clone();
        tokio::spawn(async move {
            if let Err(reason) = me.join(&sys, &ssid, &password).await {
                me.ctx.emit("Network1", "ConnectFailed", &(ssid, reason)).await;
            }
        });
        Ok(())
    }

    async fn forget(&self, ssid: &str) -> Result<()> {
        let sys = self.ctx.system()?;
        let p = Self::saved(sys).await.remove(ssid).ok_or_else(|| Error::NotFound(format!("{ssid} is not saved")))?;
        call(sys, NM, &p, nm!("Settings.Connection"), "Delete", &()).await.map_err(failed)?;
        Ok(())
    }

    async fn set_wifi_enabled(&self, enabled: bool) -> Result<()> {
        set(self.ctx.system()?, NM, ROOT, NM, "WirelessEnabled", enabled.into()).await.map_err(failed)
    }

    #[zbus(signal)]
    async fn status_changed(e: &SignalEmitter<'_>, status: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn networks_changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn connect_failed(e: &SignalEmitter<'_>, ssid: &str, reason: &str) -> zbus::Result<()>;
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads_security_flags() {
        assert_eq!(security(0, 0, 0), Security::Open);
        assert_eq!(security(1, 0, 0x188), Security::Psk);
        assert_eq!(security(1, 0, 0x588), Security::Psk); // WPA2/WPA3 mixed
        assert_eq!(security(1, 0, 0x488), Security::Sae);
        assert_eq!(security(1, 0, 0x288), Security::Enterprise);
        assert_eq!(security(1, 0, 0), Security::Wep);
    }
}
