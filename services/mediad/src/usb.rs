//! Mounts removable drives through udisks2, read-only so that pulling a drive out cannot damage it.
use crate::Ctx;
use std::{collections::HashMap, path::PathBuf, sync::Arc};
use futures_util::StreamExt;
use zbus::{fdo::ObjectManagerProxy, names::OwnedInterfaceName, zvariant::{ObjectPath, OwnedObjectPath, OwnedValue, Value}, Connection, Proxy};

const UD: &str = "org.freedesktop.UDisks2";
type Props = HashMap<String, OwnedValue>;
type Objects = HashMap<OwnedObjectPath, HashMap<OwnedInterfaceName, Props>>;

fn s(p: &Props, k: &str) -> String { p.get(k).and_then(|v| v.downcast_ref::<String>().ok()).unwrap_or_default() }
fn b(p: &Props, k: &str) -> bool { p.get(k).and_then(|v| v.downcast_ref::<bool>().ok()).unwrap_or(false) }
/// Paths are NUL-terminated byte arrays.
fn path(v: &[u8]) -> PathBuf { String::from_utf8_lossy(v.split(|c| *c == 0).next().unwrap_or(&[])).into_owned().into() }

#[derive(Clone, Debug, PartialEq)]
pub struct Volume { pub object: String, pub source: String, pub name: String, pub mount: Option<PathBuf> }

fn volumes(all: &Objects) -> Vec<Volume> {
    let iface = |o: &HashMap<OwnedInterfaceName, Props>, n: &str| o.iter().find(|(k, _)| k.as_str() == n).map(|(_, v)| v.iter().map(|(k, v)| (k.clone(), v.try_clone().unwrap())).collect::<Props>());
    let mut out = vec![];
    for (p, o) in all {
        let (Some(block), Some(fs)) = (iface(o, "org.freedesktop.UDisks2.Block"), iface(o, "org.freedesktop.UDisks2.Filesystem")) else { continue };
        let drive = block.get("Drive").and_then(|v| v.downcast_ref::<ObjectPath>().ok()).and_then(|d| all.iter().find(|(k, _)| k.as_str() == d.as_str())).and_then(|(_, o)| iface(o, "org.freedesktop.UDisks2.Drive"));
        let removable = drive.as_ref().is_some_and(|d| b(d, "Removable") || b(d, "MediaRemovable") || s(d, "ConnectionBus") == "usb" || s(d, "ConnectionBus") == "sdio");
        // The installer stick and the TV's own partitions are not media.
        let label = s(&block, "IdLabel");
        if !removable || b(&block, "HintIgnore") || b(&block, "HintSystem") && s(drive.as_ref().unwrap(), "ConnectionBus") != "usb" || label.to_lowercase().starts_with("tvos") { continue; }
        let mount = fs.get("MountPoints").and_then(|v| v.try_clone().ok()).and_then(|v| Vec::<Vec<u8>>::try_from(v).ok()).and_then(|m| m.first().map(|m| path(m)));
        let uuid = s(&block, "IdUUID");
        let key = if uuid.is_empty() { crate::names::hash(p.as_str()) } else { uuid.to_lowercase() };
        let name = [label, drive.map(|d| format!("{} {}", s(&d, "Vendor"), s(&d, "Model")).trim().to_string()).unwrap_or_default(), "USB drive".into()].into_iter().find(|n| !n.is_empty()).unwrap();
        out.push(Volume { object: p.to_string(), source: format!("usb-{key}"), name, mount });
    }
    out.sort_by(|a, b| a.source.cmp(&b.source));
    out
}

async fn mount(bus: &Connection, object: &str) -> zbus::Result<PathBuf> {
    let p = Proxy::new(bus, UD, object, "org.freedesktop.UDisks2.Filesystem").await?;
    let opts: HashMap<&str, Value> = HashMap::from([("options", "ro,noexec,nosuid,nodev".into()), ("auth.no_user_interaction", true.into())]);
    p.call::<_, _, String>("Mount", &(opts,)).await.map(Into::into)
}

/// Unmounts and powers down, for a safe removal.
pub async fn eject(ctx: &Ctx, source: &str) -> zbus::Result<()> {
    let bus = Connection::system().await?;
    let om = ObjectManagerProxy::builder(&bus).destination(UD)?.path("/org/freedesktop/UDisks2")?.build().await?;
    let v = volumes(&om.get_managed_objects().await?).into_iter().find(|v| v.source == source).ok_or(zbus::Error::Failure("not connected".into()))?;
    ctx.set_mount(source, None).await;
    // Do not mount it again until it has been taken out.
    ctx.ejected.lock().unwrap().insert(source.into());
    let p = Proxy::new(&bus, UD, v.object, "org.freedesktop.UDisks2.Filesystem").await?;
    let none = || HashMap::<&str, Value>::new();
    if v.mount.is_some() { p.call::<_, _, ()>("Unmount", &(none(),)).await?; }
    Ok(())
}

pub async fn watch(ctx: Arc<Ctx>) {
    loop {
        if let Err(e) = follow(&ctx).await { eprintln!("usb: {e}"); }
        tokio::time::sleep(std::time::Duration::from_secs(10)).await;
    }
}

async fn follow(ctx: &Arc<Ctx>) -> zbus::Result<()> {
    let bus = Connection::system().await?;
    let om = ObjectManagerProxy::builder(&bus).destination(UD)?.path("/org/freedesktop/UDisks2")?.build().await?;
    let (added, removed) = (om.inner().receive_signal("InterfacesAdded").await?, om.inner().receive_signal("InterfacesRemoved").await?);
    let props = zbus::MatchRule::builder().msg_type(zbus::message::Type::Signal).sender(UD)?.interface("org.freedesktop.DBus.Properties")?.path_namespace("/org/freedesktop/UDisks2/block_devices")?.build();
    let changed = zbus::MessageStream::for_match_rule(props, &bus, None).await?;
    let stopped = om.inner().receive_owner_changed().await?.filter(|o| std::future::ready(o.is_none()));
    let ((tx, mut news), (tx_stopped, mut ended)) = (tokio::sync::mpsc::channel(1), tokio::sync::mpsc::channel(1));
    crate::nudge(added, tx.clone());
    crate::nudge(removed, tx.clone());
    crate::nudge(changed, tx);
    crate::nudge(stopped, tx_stopped);
    let mut tried: HashMap<String, u32> = HashMap::new();
    loop {
        let now = volumes(&om.get_managed_objects().await?);
        ctx.ejected.lock().unwrap().retain(|s| now.iter().any(|v| v.source == *s));
        tried.retain(|o, _| now.iter().any(|v| v.object == *o));
        for v in &now {
            if ctx.ejected.lock().unwrap().contains(&v.source) { continue; }
            let at = match &v.mount {
                Some(m) => m.clone(),
                None => {
                    let n = tried.entry(v.object.clone()).or_default();
                    *n += 1;
                    if *n > 3 { continue; }
                    match mount(&bus, &v.object).await { Ok(m) => m, Err(e) => { eprintln!("usb: cannot mount {}: {e}", v.name); continue; } }
                }
            };
            ctx.usb_present(&v.source, &v.name, at).await;
        }
        ctx.usb_gone(&now.iter().map(|v| v.source.clone()).collect::<Vec<_>>()).await;
        tokio::select! {
            Some(()) = news.recv() => {}
            _ = ended.recv() => { ctx.usb_gone(&[]).await; return Err(zbus::Error::Failure("udisks2 stopped".into())); }
        }
        // Several signals arrive for one drive.
        tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    }
}
