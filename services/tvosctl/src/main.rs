//! Small command-line client. Compositor key bindings and tests use it.
use anyhow::{bail, Result};
use zbus::Connection;

const USAGE: &str = "usage: tvosctl home | launch ID | close ID | apps | foreground | overlay NAME | volume DELTA | mute | power | get KEY | set KEY JSON";

async fn call<B: serde::Serialize + zbus::zvariant::DynamicType>(c: &Connection, name: &str, method: &str, body: &B) -> Result<zbus::Message> {
    let path = format!("/org/tvos/{name}");
    let iface = format!("org.tvos.{name}");
    Ok(c.call_method(Some(iface.as_str()), path.as_str(), Some(iface.as_str()), method, body).await?)
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let a: Vec<&str> = args.iter().map(String::as_str).collect();
    let c = Connection::session().await?;
    match a[..] {
        ["home"] => { call(&c, "Apps1", "GoHome", &()).await?; }
        ["launch", id] => { call(&c, "Apps1", "Launch", &(id, "{}")).await?; }
        ["close", id] => { call(&c, "Apps1", "Close", &(id,)).await?; }
        ["apps"] => println!("{}", call(&c, "Apps1", "List", &()).await?.body().deserialize::<String>()?),
        ["foreground"] => {
            let p = zbus::Proxy::new(&c, "org.tvos.Apps1", "/org/tvos/Apps1", "org.tvos.Apps1").await?;
            println!("{}", p.get_property::<String>("Foreground").await?);
        }
        ["overlay", name] => { call(&c, "Shell1", "ShowOverlay", &(name,)).await?; }
        ["volume", d] => { call(&c, "Audio1", "StepVolume", &(d.parse::<i32>()?,)).await?; }
        ["mute"] => { call(&c, "Audio1", "ToggleMute", &()).await?; }
        // The power button does what the setting says; the menu is also the answer when settingsd is away.
        ["power"] => {
            let action = match call(&c, "Settings1", "Get", &("power.button_action",)).await {
                Ok(m) => m.body().deserialize::<String>()?,
                Err(_) => String::new(),
            };
            match action.as_str() {
                "\"sleep\"" => call(&c, "Power1", "Sleep", &()).await?,
                "\"off\"" => call(&c, "Power1", "PowerOff", &()).await?,
                _ => call(&c, "Shell1", "ShowOverlay", &("power",)).await?,
            };
        }
        ["get", key] => println!("{}", call(&c, "Settings1", "Get", &(key,)).await?.body().deserialize::<String>()?),
        ["set", key, v] => { call(&c, "Settings1", "Set", &(key, v)).await?; }
        _ => bail!(USAGE),
    }
    Ok(())
}
