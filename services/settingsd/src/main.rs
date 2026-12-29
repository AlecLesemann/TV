//! tvos-settingsd: settings, profiles and the system functions behind the settings app.
//! Interfaces are in interfaces/dbus. Each module serves one of them.
mod audio;
mod bluetooth;
mod bus;
mod ctx;
mod display;
mod network;
mod power;
mod profiles;
mod settings;
mod storage;
mod store;
mod sway;
mod system;
mod updates;

use common::state_dir;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::signal::unix::{signal, SignalKind};

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let session = zbus::Connection::session().await?;
    let system = match zbus::Connection::system().await {
        Ok(c) => Some(c),
        Err(e) => {
            eprintln!("no system bus: {e}");
            None
        }
    };
    let profiles = profiles::Profiles::open(state_dir().join("profiles.json"));
    let mut store = store::Store::open(state_dir().join("settings.json"));
    store.switch_profile(&profiles.active());
    let store = Arc::new(Mutex::new(store));
    let ctx = ctx::Ctx { store: store.clone(), changes: tokio::sync::broadcast::channel(64).0, session: session.clone(), system };

    let audio = audio::Audio::new(ctx.clone());
    let display = display::Display::new(ctx.clone());
    let network = network::Network::new(ctx.clone());
    let bluetooth = bluetooth::Bluetooth::new(ctx.clone());
    let power = power::Power::new(ctx.clone());

    let s = session.object_server();
    s.at("/org/tvos/Settings1", settings::Settings { ctx: ctx.clone(), profiles: profiles.clone() }).await?;
    s.at("/org/tvos/Profiles1", profiles::ProfilesBus { ctx: ctx.clone(), profiles: profiles.clone() }).await?;
    s.at("/org/tvos/Audio1", audio.clone()).await?;
    s.at("/org/tvos/Display1", display.clone()).await?;
    s.at("/org/tvos/Network1", network.clone()).await?;
    s.at("/org/tvos/Bluetooth1", bluetooth.clone()).await?;
    s.at("/org/tvos/Power1", power.clone()).await?;
    s.at("/org/tvos/Storage1", storage::Storage::new(ctx.clone())).await?;
    s.at("/org/tvos/System1", system::System::new(ctx.clone(), profiles)).await?;
    for n in ["Settings1", "Profiles1", "Audio1", "Display1", "Network1", "Bluetooth1", "Power1", "Storage1", "System1"] {
        session.request_name(format!("org.tvos.{n}")).await?;
    }
    // Names first: none of the following may delay the rest of the TV.
    audio.start();
    display.start();
    network.start();
    bluetooth.start().await;
    power.start();
    updates::start(ctx);

    let (mut term, mut int) = (signal(SignalKind::terminate())?, signal(SignalKind::interrupt())?);
    let mut tick = tokio::time::interval(Duration::from_millis(1500));
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        tokio::select! {
            // Saves are gathered, so that holding the volume key does not write the disk at every step.
            _ = tick.tick() => {
                let mut s = store.lock().unwrap();
                if s.is_dirty() { s.flush(); }
            }
            _ = term.recv() => break,
            _ = int.recv() => break,
        }
    }
    store.lock().unwrap().flush();
    Ok(())
}
