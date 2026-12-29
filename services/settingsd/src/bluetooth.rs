//! Bluetooth devices and pairing, through BlueZ. Works without an adapter and picks one up when plugged in.
use crate::bus::{call, objects, prop, set, watch, Objects, Props};
use crate::ctx::Ctx;
use common::{failed, Error, Result};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use zbus::zvariant::{ObjectPath, OwnedObjectPath};
use zbus::{interface, object_server::SignalEmitter, Connection};

const BLUEZ: &str = "org.bluez";
const ADAPTER: &str = "org.bluez.Adapter1";
const DEVICE: &str = "org.bluez.Device1";
const AGENT_PATH: &str = "/org/tvos/BluetoothAgent";
/// Searching slows down devices in use, so it never runs on forever.
const SCAN_LIMIT: Duration = Duration::from_secs(180);

#[derive(Clone)]
pub struct Bluetooth {
    ctx: Ctx,
    last: Arc<Mutex<(String, String)>>,
    /// Address of the device being paired. Requests about any other device are refused.
    pairing: Arc<Mutex<Option<String>>>,
    scan_timer: Arc<Mutex<Option<tokio::task::JoinHandle<()>>>>,
}

/// AA:BB:CC:DD:EE:FF from /org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF
fn address(path: &str) -> String {
    path.rsplit("dev_").next().unwrap_or("").replace('_', ":")
}

fn kind(p: &Props) -> &'static str {
    let icon: String = prop(p, "Icon").unwrap_or_default();
    let name = prop::<String>(p, "Alias").unwrap_or_default().to_lowercase();
    match icon.as_str() {
        _ if name.contains("remote") => "remote",
        "input-gaming" => "gamepad",
        "input-keyboard" => "keyboard",
        "input-mouse" | "input-tablet" => "mouse",
        "phone" => "phone",
        "computer" => "computer",
        i if i.starts_with("audio-") => "audio",
        _ => "other",
    }
}

fn adapter(o: &Objects) -> Option<(&OwnedObjectPath, &Props)> {
    o.iter().filter_map(|(p, i)| Some((p, i.get(ADAPTER)?))).min_by_key(|(p, _)| p.as_str())
}

impl Bluetooth {
    pub fn new(ctx: Ctx) -> Self {
        Bluetooth { ctx, last: Default::default(), pairing: Default::default(), scan_timer: Default::default() }
    }

    pub async fn start(&self) {
        let Some(sys) = self.ctx.system.clone() else { return };
        let agent = Agent { bt: self.clone() };
        if let Err(e) = sys.object_server().at(AGENT_PATH, agent).await {
            eprintln!("bluetooth agent: {e}");
        }
        let me = self.clone();
        tokio::spawn(async move {
            let mut rx = watch(sys.clone(), BLUEZ);
            let mut registered = false;
            while rx.recv().await.is_some() {
                let up = objects(&sys, BLUEZ, "/").await.is_ok();
                if up && !registered {
                    let path = ObjectPath::try_from(AGENT_PATH).unwrap();
                    // DisplayYesNo: we can show a PIN and confirm one, but not type one.
                    let a = call(&sys, BLUEZ, "/org/bluez", "org.bluez.AgentManager1", "RegisterAgent", &(&path, "DisplayYesNo")).await;
                    let b = call(&sys, BLUEZ, "/org/bluez", "org.bluez.AgentManager1", "RequestDefaultAgent", &(&path,)).await;
                    if let Err(e) = a.and(b) {
                        eprintln!("bluetooth agent: {e}");
                    }
                }
                registered = up;
                let s = me.status_json().await.to_string();
                let d = me.devices_json().await.to_string();
                let (s_new, d_new) = {
                    let mut l = me.last.lock().unwrap();
                    let r = (l.0 != s, l.1 != d);
                    *l = (s.clone(), d);
                    r
                };
                if s_new {
                    me.ctx.emit("Bluetooth1", "StatusChanged", &(s,)).await;
                }
                if d_new {
                    me.ctx.emit("Bluetooth1", "DevicesChanged", &()).await;
                }
            }
        });
    }

    async fn objects(&self) -> Objects {
        match &self.ctx.system {
            Some(s) => objects(s, BLUEZ, "/").await.unwrap_or_default(),
            None => Objects::new(),
        }
    }

    async fn status_json(&self) -> Value {
        let o = self.objects().await;
        let a = adapter(&o).map(|(_, p)| p);
        let is = |n: &str| a.and_then(|p| prop::<bool>(p, n)).unwrap_or(false);
        json!({"available": a.is_some(), "enabled": is("Powered"), "scanning": is("Discovering")})
    }

    async fn devices_json(&self) -> Value {
        let o = self.objects().await;
        let mut l = vec![];
        for (path, i) in &o {
            let Some(p) = i.get(DEVICE) else { continue };
            let paired = prop::<bool>(p, "Paired").unwrap_or(false);
            // Without a name it is one of the neighbours' countless beacons.
            let Some(name) = prop::<String>(p, "Name").or_else(|| paired.then(|| prop(p, "Alias")).flatten()) else { continue };
            let battery = i.get("org.bluez.Battery1").and_then(|b| prop::<u8>(b, "Percentage"));
            let connected = prop::<bool>(p, "Connected").unwrap_or(false);
            let rssi = prop::<i16>(p, "RSSI");
            // Seen earlier but not here now.
            if !paired && !connected && rssi.is_none() {
                continue;
            }
            l.push(((!connected, !paired, name.clone()), json!({"id": address(path), "name": name, "kind": kind(p), "paired": paired, "connected": connected, "battery": battery})));
        }
        l.sort_by(|a, b| a.0.cmp(&b.0));
        l.into_iter().map(|(_, v)| v).collect()
    }

    async fn device(&self, id: &str) -> Result<(Connection, String)> {
        let sys = self.ctx.system()?.clone();
        let o = self.objects().await;
        let p = o.iter().find(|(p, i)| i.contains_key(DEVICE) && address(p) == id).map(|(p, _)| p.to_string());
        Ok((sys, p.ok_or_else(|| Error::NotFound(format!("no device {id}")))?))
    }

    async fn adapter_path(&self) -> Result<(Connection, String)> {
        let sys = self.ctx.system()?.clone();
        let o = self.objects().await;
        let p = adapter(&o).map(|(p, _)| p.to_string());
        Ok((sys, p.ok_or_else(|| Error::NotSupported("no Bluetooth adapter".into()))?))
    }

    async fn stop_scan(&self) {
        if let Some(t) = self.scan_timer.lock().unwrap().take() {
            t.abort();
        }
        if let Ok((sys, a)) = self.adapter_path().await {
            let _ = call(&sys, BLUEZ, &a, ADAPTER, "StopDiscovery", &()).await;
        }
    }

    async fn pair_and_connect(&self, sys: &Connection, path: &str) -> zbus::Result<()> {
        match call(sys, BLUEZ, path, DEVICE, "Pair", &()).await {
            Err(e) if !e.to_string().contains("AlreadyExists") => return Err(e),
            _ => {}
        }
        // Trusted devices may reconnect by themselves, which is how a remote wakes up.
        set(sys, BLUEZ, path, DEVICE, "Trusted", true.into()).await?;
        // Lets a remote or keyboard wake the computer. Not every adapter can.
        let _ = set(sys, BLUEZ, path, DEVICE, "WakeAllowed", true.into()).await;
        match call(sys, BLUEZ, path, DEVICE, "Connect", &()).await {
            // Many remotes connect by themselves the moment they are paired.
            Err(e) if !e.to_string().contains("AlreadyConnected") => Err(e),
            _ => Ok(()),
        }
    }
}

fn reason(e: &zbus::Error) -> &'static str {
    let e = e.to_string();
    if e.contains("AuthenticationTimeout") || e.contains("Timeout") {
        "The device did not answer. Put it in pairing mode and try again."
    } else if e.contains("AuthenticationFailed") || e.contains("AuthenticationRejected") {
        "The code was not accepted. Try again."
    } else if e.contains("AuthenticationCanceled") {
        "Pairing was cancelled on the device."
    } else if e.contains("ConnectionAttemptFailed") {
        "Could not reach the device. Put it in pairing mode and move it closer."
    } else {
        "Pairing did not work. Put the device in pairing mode and try again."
    }
}

#[interface(name = "org.tvos.Bluetooth1")]
impl Bluetooth {
    async fn status(&self) -> String {
        self.status_json().await.to_string()
    }

    async fn set_enabled(&self, enabled: bool) -> Result<()> {
        let (sys, a) = self.adapter_path().await?;
        set(&sys, BLUEZ, &a, ADAPTER, "Powered", enabled.into()).await.map_err(failed)
    }

    async fn devices(&self) -> String {
        self.devices_json().await.to_string()
    }

    async fn set_scanning(&self, enabled: bool) -> Result<()> {
        self.stop_scan().await;
        if !enabled {
            return Ok(());
        }
        let (sys, a) = self.adapter_path().await?;
        set(&sys, BLUEZ, &a, ADAPTER, "Powered", true.into()).await.map_err(failed)?;
        // Classic and low-energy devices alike; remotes are usually the latter.
        let filter = std::collections::HashMap::from([("Transport", zbus::zvariant::Value::from("auto"))]);
        let _ = call(&sys, BLUEZ, &a, ADAPTER, "SetDiscoveryFilter", &(filter,)).await;
        call(&sys, BLUEZ, &a, ADAPTER, "StartDiscovery", &()).await.map_err(failed)?;
        let me = self.clone();
        *self.scan_timer.lock().unwrap() = Some(tokio::spawn(async move {
            tokio::time::sleep(SCAN_LIMIT).await;
            let _ = call(&sys, BLUEZ, &a, ADAPTER, "StopDiscovery", &()).await;
            me.scan_timer.lock().unwrap().take();
        }));
        Ok(())
    }

    async fn pair(&self, id: &str) -> Result<()> {
        let (sys, path) = self.device(id).await?;
        {
            let mut p = self.pairing.lock().unwrap();
            if p.is_some() {
                return Err(Error::Failed("another device is being paired".into()));
            }
            *p = Some(id.into());
        }
        let (me, id) = (self.clone(), id.to_string());
        tokio::spawn(async move {
            // Pairing while searching is unreliable on cheap adapters.
            me.stop_scan().await;
            let r = tokio::time::timeout(Duration::from_secs(60), me.pair_and_connect(&sys, &path)).await;
            me.pairing.lock().unwrap().take();
            let text = match r {
                Ok(Ok(())) => return,
                Ok(Err(e)) => {
                    eprintln!("pairing {id}: {e}");
                    reason(&e)
                }
                Err(_) => {
                    let _ = call(&sys, BLUEZ, &path, DEVICE, "CancelPairing", &()).await;
                    "The device did not answer. Put it in pairing mode and try again."
                }
            };
            me.ctx.emit("Bluetooth1", "PairFailed", &(id, text)).await;
        });
        Ok(())
    }

    async fn connect(&self, id: &str) -> Result<()> {
        let (sys, p) = self.device(id).await?;
        call(&sys, BLUEZ, &p, DEVICE, "Connect", &()).await.map_err(|_| Error::Failed("Could not connect. Is the device switched on and nearby?".into()))?;
        Ok(())
    }

    async fn disconnect(&self, id: &str) -> Result<()> {
        let (sys, p) = self.device(id).await?;
        call(&sys, BLUEZ, &p, DEVICE, "Disconnect", &()).await.map_err(failed)?;
        Ok(())
    }

    async fn remove(&self, id: &str) -> Result<()> {
        let (sys, p) = self.device(id).await?;
        let (_, a) = self.adapter_path().await?;
        let path = ObjectPath::try_from(p.as_str()).map_err(failed)?;
        call(&sys, BLUEZ, &a, ADAPTER, "RemoveDevice", &(path,)).await.map_err(failed)?;
        Ok(())
    }

    #[zbus(signal)]
    async fn devices_changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn status_changed(e: &SignalEmitter<'_>, status: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn pairing_pin(e: &SignalEmitter<'_>, id: &str, pin: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn pair_failed(e: &SignalEmitter<'_>, id: &str, reason: &str) -> zbus::Result<()>;
}

/// Errors in the form BlueZ expects from an agent.
#[derive(Debug, zbus::DBusError)]
#[zbus(prefix = "org.bluez.Error")]
enum AgentError {
    #[zbus(error)]
    ZBus(zbus::Error),
    Rejected(String),
}

struct Agent {
    bt: Bluetooth,
}

impl Agent {
    /// Only what the user started here is accepted; a stranger cannot pair with the TV.
    fn ours(&self, device: &ObjectPath<'_>) -> std::result::Result<String, AgentError> {
        let a = address(device);
        if self.bt.pairing.lock().unwrap().as_deref() == Some(a.as_str()) { Ok(a) } else { Err(AgentError::Rejected("not requested on this TV".into())) }
    }
    async fn show(&self, device: &ObjectPath<'_>, pin: String) -> std::result::Result<(), AgentError> {
        let id = self.ours(device)?;
        self.bt.ctx.emit("Bluetooth1", "PairingPin", &(id, pin)).await;
        Ok(())
    }
}

#[interface(name = "org.bluez.Agent1")]
impl Agent {
    fn release(&self) {}
    fn cancel(&self) {}
    /// Old devices with a fixed PIN; nearly all of them use 0000.
    fn request_pin_code(&self, device: ObjectPath<'_>) -> std::result::Result<String, AgentError> {
        self.ours(&device).map(|_| "0000".into())
    }
    fn request_passkey(&self, device: ObjectPath<'_>) -> std::result::Result<u32, AgentError> {
        self.ours(&device).map(|_| 0)
    }
    async fn display_pin_code(&self, device: ObjectPath<'_>, pincode: &str) -> std::result::Result<(), AgentError> {
        self.show(&device, pincode.into()).await
    }
    async fn display_passkey(&self, device: ObjectPath<'_>, passkey: u32, entered: u16) -> std::result::Result<(), AgentError> {
        // Called again for every digit typed.
        if entered == 0 { self.show(&device, format!("{passkey:06}")).await } else { Ok(()) }
    }
    async fn request_confirmation(&self, device: ObjectPath<'_>, passkey: u32) -> std::result::Result<(), AgentError> {
        self.show(&device, format!("{passkey:06}")).await
    }
    fn request_authorization(&self, device: ObjectPath<'_>) -> std::result::Result<(), AgentError> {
        self.ours(&device).map(|_| ())
    }
    async fn authorize_service(&self, device: ObjectPath<'_>, _uuid: &str) -> std::result::Result<(), AgentError> {
        if self.ours(&device).is_ok() {
            return Ok(());
        }
        let o = self.bt.objects().await;
        let paired = o.iter().any(|(p, i)| p.as_str() == device.as_str() && i.get(DEVICE).and_then(|d| prop::<bool>(d, "Paired")).unwrap_or(false));
        if paired { Ok(()) } else { Err(AgentError::Rejected("not paired".into())) }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn address_from_path() {
        assert_eq!(super::address("/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"), "AA:BB:CC:DD:EE:FF");
    }
}
