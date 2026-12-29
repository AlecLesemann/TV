//! Helpers for talking to NetworkManager, BlueZ and udisks2.
use futures_util::StreamExt;
use std::collections::HashMap;
use std::time::Duration;
use tokio::sync::mpsc;
use zbus::zvariant::{DynamicType, OwnedObjectPath, OwnedValue, Value as V};
use zbus::{Connection, MatchRule, Message, MessageStream};

pub type Props = HashMap<String, OwnedValue>;
pub type Objects = HashMap<OwnedObjectPath, HashMap<String, Props>>;

pub async fn call<B: serde::Serialize + DynamicType>(c: &Connection, service: &str, path: &str, iface: &str, method: &str, body: &B) -> zbus::Result<Message> {
    c.call_method(Some(service), path, Some(iface), method, body).await
}

pub async fn get<T>(c: &Connection, service: &str, path: &str, iface: &str, prop: &str) -> Option<T>
where
    T: TryFrom<OwnedValue>,
{
    let m = call(c, service, path, "org.freedesktop.DBus.Properties", "Get", &(iface, prop)).await.ok()?;
    let v: OwnedValue = m.body().deserialize().ok()?;
    T::try_from(v).ok()
}

pub async fn set(c: &Connection, service: &str, path: &str, iface: &str, prop: &str, value: V<'_>) -> zbus::Result<()> {
    call(c, service, path, "org.freedesktop.DBus.Properties", "Set", &(iface, prop, value)).await.map(|_| ())
}

pub async fn objects(c: &Connection, service: &str, path: &str) -> zbus::Result<Objects> {
    call(c, service, path, "org.freedesktop.DBus.ObjectManager", "GetManagedObjects", &()).await?.body().deserialize()
}

pub fn prop<T: TryFrom<OwnedValue>>(p: &Props, name: &str) -> Option<T> {
    T::try_from(p.get(name)?.try_clone().ok()?).ok()
}

/// Signals matching a rule. They are read off the bus at once, however busy the receiver is: zbus stops reading a
/// connection when one of its streams is full, so a receiver waiting for a reply on it would wait for ever.
pub async fn signals(c: &Connection, rule: MatchRule<'static>) -> zbus::Result<mpsc::UnboundedReceiver<Message>> {
    let mut s = MessageStream::for_match_rule(rule, c, None).await?;
    let (tx, rx) = mpsc::unbounded_channel();
    tokio::spawn(async move {
        loop {
            tokio::select! {
                m = s.next() => match m {
                    Some(Ok(m)) => if tx.send(m).is_err() { return },
                    Some(Err(_)) => {}
                    None => return,
                },
                _ = tx.closed() => return,
            }
        }
    });
    Ok(rx)
}

/// Sends a message after any burst of signals from `service`, including it starting or stopping, and once at first.
pub fn watch(c: Connection, service: &'static str) -> mpsc::Receiver<()> {
    let (tx, rx) = mpsc::channel(1);
    tokio::spawn(async move {
        let signal = || MatchRule::builder().msg_type(zbus::message::Type::Signal);
        let from = signal().sender(service).unwrap().build();
        let owner = signal().interface("org.freedesktop.DBus").unwrap().member("NameOwnerChanged").unwrap().arg(0, service).unwrap().build();
        let (Ok(mut a), Ok(mut b)) = (MessageStream::for_match_rule(from, &c, None).await, MessageStream::for_match_rule(owner, &c, None).await) else { return };
        loop {
            // A message still waiting covers this burst too. Waiting here instead would stop the connection, see `signals`.
            if let Err(mpsc::error::TrySendError::Closed(())) = tx.try_send(()) {
                return;
            }
            let more = tokio::select! { x = a.next() => x.is_some(), x = b.next() => x.is_some() };
            if !more {
                return;
            }
            let quiet = tokio::time::sleep(Duration::from_millis(250));
            tokio::pin!(quiet);
            loop {
                tokio::select! { _ = &mut quiet => break, _ = a.next() => {}, _ = b.next() => {} }
            }
        }
    });
    rx
}
