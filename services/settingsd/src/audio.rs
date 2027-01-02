//! Outputs and volume, through PipeWire's PulseAudio interface (pactl).
use crate::ctx::{on_change, Ctx};
use common::{failed, Error, Result};
use serde_json::{json, Value};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;
use tokio::sync::{mpsc, Notify};
use zbus::{interface, object_server::SignalEmitter};

async fn pactl(args: &[&str]) -> Result<Vec<u8>> {
    let o = Command::new("pactl").args(["-f", "json"]).args(args).env("LC_ALL", "C.UTF-8").kill_on_drop(true).output();
    let o = tokio::time::timeout(Duration::from_secs(5), o).await.map_err(failed)?.map_err(failed)?;
    if o.status.success() { Ok(o.stdout) } else { Err(Error::Failed(String::from_utf8_lossy(&o.stderr).trim().into())) }
}

async fn query(args: &[&str]) -> Result<Value> {
    serde_json::from_slice(&pactl(args).await?).map_err(failed)
}

/// A place sound can go: a port of a sound card, or a sink that belongs to no card.
#[derive(Debug, Clone, PartialEq)]
struct Output {
    id: String,
    name: String,
    card: String,
    port: String,
    /// Best first: Bluetooth (someone just connected it), then the television, then everything else.
    rank: u8,
    priority: u64,
    stereo: Option<String>,
    surround: Option<String>,
}

fn card_outputs(cards: &Value) -> Vec<Output> {
    let mut out = vec![];
    for c in cards.as_array().into_iter().flatten() {
        let card = c["name"].as_str().unwrap_or("");
        let description = c["properties"]["device.description"].as_str().unwrap_or(card);
        for (port, p) in c["ports"].as_object().into_iter().flatten() {
            // Microphones and line inputs are listed too, and appear in combined profiles.
            if p["availability"] == "not available" || port.contains("input") {
                continue;
            }
            let mut profiles: Vec<(u64, &str)> = p["profiles"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .filter_map(|n| Some((n, c["profiles"].get(n)?)))
                .filter(|(n, d)| d["sinks"].as_u64().unwrap_or(0) > 0 && d["available"] != false && *n != "pro-audio")
                .map(|(n, d)| (d["priority"].as_u64().unwrap_or(0), n))
                .collect();
            profiles.sort_by(|a, b| b.cmp(a));
            if profiles.is_empty() {
                continue;
            }
            let kind = p["type"].as_str().unwrap_or("");
            let hdmi = kind.eq_ignore_ascii_case("hdmi") || port.starts_with("hdmi");
            let bluetooth = card.starts_with("bluez");
            let pick = |want: bool| profiles.iter().find(|(_, n)| n.contains("surround") == want).map(|(_, n)| n.to_string());
            let tv = p["properties"]["device.product.name"].as_str().filter(|s| !s.is_empty());
            let name = match (hdmi, bluetooth, tv) {
                (true, _, Some(tv)) => format!("TV ({tv})"),
                (true, ..) => "TV (HDMI / DisplayPort)".into(),
                (_, true, _) => description.into(),
                _ => {
                    let d = p["description"].as_str().unwrap_or(port);
                    if description.is_empty() { d.into() } else { format!("{d} ({description})") }
                }
            };
            out.push(Output {
                id: format!("{card}|{port}"),
                name,
                card: card.into(),
                port: port.clone(),
                rank: if bluetooth { 0 } else if hdmi { 1 } else { 2 },
                priority: p["priority"].as_u64().unwrap_or(0),
                stereo: pick(false),
                surround: pick(true),
            });
        }
    }
    out.sort_by(|a, b| (a.rank, std::cmp::Reverse(a.priority), &a.id).cmp(&(b.rank, std::cmp::Reverse(b.priority), &b.id)));
    out
}

struct State {
    volume: u32,
    muted: bool,
    sink: Option<String>,
    /// The output in use, as listed.
    current: Option<String>,
}

#[derive(Clone)]
pub struct Audio {
    ctx: Ctx,
    state: Arc<Mutex<State>>,
    push: Arc<Notify>,
    route: mpsc::UnboundedSender<()>,
    last_step: Arc<std::sync::Mutex<Option<(std::time::Instant, bool)>>>,
}

const STEP_INTERVAL: std::time::Duration = std::time::Duration::from_millis(110);

impl Audio {
    pub fn new(ctx: Ctx) -> Self {
        let (route, rx) = mpsc::unbounded_channel();
        let state = State { volume: ctx.get_u32("audio.volume"), muted: false, sink: None, current: None };
        let me = Audio { ctx, state: Arc::new(Mutex::new(state)), push: Default::default(), route, last_step: Default::default() };
        tokio::spawn(me.clone().router(rx));
        me
    }

    pub fn start(&self) {
        // Applies the newest volume; presses that arrive meanwhile are merged, so a held key never lags behind.
        let me = self.clone();
        tokio::spawn(async move {
            loop {
                me.push.notified().await;
                me.apply_volume().await;
            }
        });
        let route = self.route.clone();
        tokio::spawn(async move {
            loop {
                let _ = route.send(());
                let _ = watch_server(&route).await;
                tokio::time::sleep(Duration::from_secs(2)).await;
            }
        });
        let me = self.clone();
        tokio::spawn(async move {
            loop {
                me.obey_limit().await;
                tokio::time::sleep(Duration::from_secs(30)).await;
            }
        });
        let me = self.clone();
        on_change(&self.ctx, &["audio.max_volume", "audio.quiet_"], move |_, _| {
            let me = me.clone();
            async move { me.obey_limit().await }
        });
        let me = self.clone();
        on_change(&self.ctx, &["audio.output", "audio.surround", "audio.passthrough", "audio.volume"], move |k, v| {
            let me = me.clone();
            async move {
                if k == "audio.volume" {
                    let v = v.as_u64().unwrap_or(0) as u32;
                    let differs = me.state.lock().unwrap().volume != v;
                    if differs {
                        me.change(|s| s.volume = v).await;
                    }
                } else {
                    let _ = me.route.send(());
                }
            }
        });
    }

    /// The loudest volume allowed now: the household's limit, and a lower one during quiet hours.
    fn limit(&self) -> u32 {
        let max = self.ctx.get_u32("audio.max_volume").clamp(10, 100);
        let quiet = self.ctx.get_bool("audio.quiet_hours") && within(local_hour(), self.ctx.get_u32("audio.quiet_from"), self.ctx.get_u32("audio.quiet_until"));
        if quiet { max.min(self.ctx.get_u32("audio.quiet_volume")) } else { max }
    }

    async fn obey_limit(&self) {
        let loud = self.state.lock().unwrap().volume > self.limit();
        if loud {
            self.change(|_| {}).await;
        }
    }

    async fn apply_volume(&self) {
        let (sink, volume, muted) = {
            let s = self.state.lock().unwrap();
            (s.sink.clone().unwrap_or_else(|| "@DEFAULT_SINK@".into()), s.volume, s.muted)
        };
        let _ = pactl(&["set-sink-volume", &sink, &format!("{volume}%")]).await;
        let _ = pactl(&["set-sink-mute", &sink, if muted { "1" } else { "0" }]).await;
    }

    async fn change(&self, f: impl FnOnce(&mut State)) {
        let (volume, muted) = {
            let mut s = self.state.lock().unwrap();
            f(&mut s);
            s.volume = s.volume.min(self.limit());
            (s.volume, s.muted)
        };
        self.push.notify_one();
        // Always announced, even at the limits: the volume bar must answer every press.
        self.ctx.emit("Audio1", "VolumeChanged", &(volume, muted)).await;
        let props = std::collections::HashMap::from([("Volume", zbus::zvariant::Value::from(volume)), ("Muted", muted.into())]);
        let body = ("org.tvos.Audio1", props, Vec::<&str>::new());
        let _ = self.ctx.session.emit_signal(None::<&str>, "/org/tvos/Audio1", "org.freedesktop.DBus.Properties", "PropertiesChanged", &body).await;
        let _ = self.ctx.set("audio.volume", Some(volume.into())).await;
    }

    async fn router(self, mut rx: mpsc::UnboundedReceiver<()>) {
        while rx.recv().await.is_some() {
            // Plugging in one screen causes a burst of events.
            tokio::time::sleep(Duration::from_millis(250)).await;
            while rx.try_recv().is_ok() {}
            // At start PipeWire answers before its session manager can switch outputs, so failures are tried again.
            for n in 1..=15 {
                let Err(e) = self.apply_route().await else { break };
                if n == 15 {
                    eprintln!("audio: {e}");
                }
                tokio::time::sleep(Duration::from_secs(1)).await;
                if rx.try_recv().is_ok() {
                    let _ = self.route.send(());
                    break;
                }
            }
        }
    }

    async fn apply_route(&self) -> Result<()> {
        let cards = query(&["list", "cards"]).await?;
        let outputs = card_outputs(&cards);
        let wanted = self.ctx.get_str("audio.output");
        let loose = outputs.is_empty() || (wanted != "auto" && !wanted.contains('|'));
        let sink = if loose {
            // No sound card at all, or a network sink was chosen.
            if wanted != "auto" { Some(wanted.clone()) } else { None }
        } else {
            let o = outputs.iter().find(|o| o.id == wanted).unwrap_or(&outputs[0]);
            let profile = self.ctx.get_bool("audio.surround").then_some(o.surround.as_ref()).flatten().or(o.stereo.as_ref()).or(o.surround.as_ref());
            let card = cards.as_array().into_iter().flatten().find(|c| c["name"] == o.card.as_str()).unwrap_or(&Value::Null);
            if let Some(p) = profile.filter(|p| card["active_profile"] != p.as_str()) {
                pactl(&["set-card-profile", &o.card, p]).await?;
            }
            self.state.lock().unwrap().current = Some(o.id.clone());
            Some(self.card_sink(o).await?)
        };
        if let Some(sink) = &sink {
            pactl(&["set-default-sink", sink]).await?;
            self.apply_passthrough(sink).await;
        }
        self.state.lock().unwrap().sink = sink;
        self.apply_volume().await;
        Ok(())
    }

    /// The sink of a card appears a moment after its profile was chosen.
    async fn card_sink(&self, o: &Output) -> Result<String> {
        for _ in 0..20 {
            for s in query(&["list", "sinks"]).await?.as_array().into_iter().flatten() {
                if s["properties"]["device.name"] == o.card.as_str() && s["ports"].as_array().into_iter().flatten().any(|p| p["name"] == o.port.as_str()) {
                    let name = s["name"].as_str().unwrap_or("").to_string();
                    if s["active_port"] != o.port.as_str() {
                        pactl(&["set-sink-port", &name, &o.port]).await?;
                    }
                    return Ok(name);
                }
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        Err(Error::Failed(format!("no sink appeared for {}", o.id)))
    }

    async fn apply_passthrough(&self, sink: &str) {
        let formats = if self.ctx.get_bool("audio.passthrough") { "pcm; ac3-iec61937; eac3-iec61937; dts-iec61937" } else { "pcm" };
        let Ok(sinks) = query(&["list", "sinks"]).await else { return };
        let Some(index) = sinks.as_array().into_iter().flatten().find(|s| s["name"] == sink).and_then(|s| s["index"].as_u64()) else { return };
        if sink.contains("hdmi") {
            if let Err(e) = pactl(&["set-sink-formats", &index.to_string(), formats]).await {
                eprintln!("audio passthrough: {e}");
            }
        }
    }
}

/// Whether an hour lies in a span that may cross midnight.
fn within(hour: u32, from: u32, until: u32) -> bool {
    if from <= until { (from..until).contains(&hour) } else { hour >= from || hour < until }
}

fn local_hour() -> u32 {
    unsafe extern "C" {
        fn tzset();
    }
    // SAFETY: both calls only read the time zone files and write to `t`. tzset notices when the zone was changed.
    unsafe {
        let now = libc::time(std::ptr::null_mut());
        let mut t: libc::tm = std::mem::zeroed();
        tzset();
        libc::localtime_r(&now, &mut t);
        t.tm_hour as u32
    }
}

async fn watch_server(route: &mpsc::UnboundedSender<()>) -> std::io::Result<()> {
    let mut c = Command::new("pactl").arg("subscribe").env("LC_ALL", "C.UTF-8").stdout(Stdio::piped()).stderr(Stdio::null()).kill_on_drop(true).spawn()?;
    let mut lines = BufReader::new(c.stdout.take().unwrap()).lines();
    while let Some(l) = lines.next_line().await? {
        // For example: Event 'change' on card #42
        if l.contains(" on card ") || (l.contains(" on sink ") && !l.contains("'change'")) {
            let _ = route.send(());
        }
    }
    Ok(())
}

#[interface(name = "org.tvos.Audio1")]
impl Audio {
    async fn list(&self) -> Result<String> {
        let outputs = card_outputs(&query(&["list", "cards"]).await?);
        let current = self.state.lock().unwrap().current.clone();
        let mut l: Vec<Value> = outputs.iter().map(|o| json!({"id": o.id, "name": o.name, "default": current.as_ref() == Some(&o.id)})).collect();
        if l.is_empty() {
            let default = query(&["info"]).await?["default_sink_name"].clone();
            for s in query(&["list", "sinks"]).await?.as_array().into_iter().flatten().filter(|s| s["name"] != "auto_null") {
                l.push(json!({"id": s["name"], "name": s["description"], "default": s["name"] == default}));
            }
        }
        Ok(Value::from(l).to_string())
    }

    /// Also stored, so it is used again whenever it is connected. "auto" goes back to automatic.
    async fn set_default(&self, id: &str) -> Result<()> {
        if id != "auto" && !self.list().await?.contains(&Value::from(id).to_string()) {
            return Err(Error::NotFound(format!("no output {id}")));
        }
        self.ctx.set("audio.output", Some(id.into())).await
    }

    async fn step_volume(&self, delta: i32) {
        // A held key repeats faster than anyone can stop in time, so steps in one direction have a minimum distance.
        let now = std::time::Instant::now();
        {
            let mut last = self.last_step.lock().unwrap();
            if last.is_some_and(|(at, up)| up == (delta > 0) && now.duration_since(at) < STEP_INTERVAL) {
                return;
            }
            *last = Some((now, delta > 0));
        }
        self.change(|s| {
            s.volume = s.volume.saturating_add_signed(delta).min(100);
            if delta > 0 {
                s.muted = false;
            }
        })
        .await;
    }

    async fn set_volume(&self, percent: u32) {
        self.change(|s| {
            s.volume = percent.min(100);
            s.muted &= percent == 0;
        })
        .await;
    }

    async fn toggle_mute(&self) {
        self.change(|s| s.muted = !s.muted).await;
    }

    #[zbus(signal, name = "VolumeChanged")]
    async fn volume_changed_signal(e: &SignalEmitter<'_>, percent: u32, muted: bool) -> zbus::Result<()>;

    #[zbus(property)]
    fn volume(&self) -> u32 {
        self.state.lock().unwrap().volume
    }
    #[zbus(property)]
    fn muted(&self) -> bool {
        self.state.lock().unwrap().muted
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// An OptiPlex 3020: a Haswell display-audio card for DisplayPort, and the analogue card.
    fn optiplex(tv: &str) -> Value {
        json!([
          {"name": "alsa_card.pci-0000_00_1b.0", "properties": {"device.description": "Built-in Audio"}, "active_profile": "output:analog-stereo",
           "profiles": {"output:analog-stereo": {"sinks": 1, "sources": 0, "priority": 6500, "available": true},
                        "input:analog-stereo": {"sinks": 0, "sources": 1, "priority": 65, "available": true},
                        "output:analog-stereo+input:analog-stereo": {"sinks": 1, "sources": 1, "priority": 6565, "available": true},
                        "off": {"sinks": 0, "sources": 0, "priority": 0, "available": true},
                        "pro-audio": {"sinks": 1, "sources": 1, "priority": 1, "available": true}},
           "ports": {"analog-output-lineout": {"description": "Line Out", "type": "Line", "priority": 9000, "availability": "availability unknown", "profiles": ["output:analog-stereo"], "properties": {}},
                     "analog-input-mic": {"description": "Mic", "type": "Mic", "priority": 8700, "availability": "availability unknown", "profiles": ["input:analog-stereo", "output:analog-stereo+input:analog-stereo"], "properties": {}},
                     "analog-output-headphones": {"description": "Headphones", "type": "Headphones", "priority": 9900, "availability": "not available", "profiles": ["output:analog-stereo"], "properties": {}}}},
          {"name": "alsa_card.pci-0000_00_03.0", "properties": {"device.description": "Display Audio"}, "active_profile": "off",
           "profiles": {"output:hdmi-stereo": {"sinks": 1, "sources": 0, "priority": 5900, "available": true},
                        "output:hdmi-surround": {"sinks": 1, "sources": 0, "priority": 800, "available": true},
                        "output:hdmi-stereo-extra1": {"sinks": 1, "sources": 0, "priority": 5700, "available": false}},
           "ports": {"hdmi-output-0": {"description": "HDMI / DisplayPort", "type": "HDMI", "priority": 5900, "availability": tv, "properties": {"device.product.name": "SAMSUNG"},
                                       "profiles": ["output:hdmi-stereo", "output:hdmi-surround", "pro-audio"]},
                     "hdmi-output-1": {"description": "HDMI / DisplayPort 2", "type": "HDMI", "priority": 5800, "availability": "not available", "properties": {},
                                       "profiles": ["output:hdmi-stereo-extra1"]}}}])
    }

    #[test]
    fn quiet_hours_cross_midnight() {
        assert_eq!([21, 22, 23, 0, 6, 7].map(|h| within(h, 22, 7)), [false, true, true, true, true, false]);
        assert_eq!([12, 13, 15].map(|h| within(h, 13, 15)), [false, true, false]);
        assert!(!within(5, 5, 5));
    }

    #[test]
    fn the_television_is_the_default() {
        let o = card_outputs(&optiplex("available"));
        assert_eq!(o.iter().map(|o| o.name.as_str()).collect::<Vec<_>>(), ["TV (SAMSUNG)", "Line Out (Built-in Audio)"]);
        assert_eq!(o[0].id, "alsa_card.pci-0000_00_03.0|hdmi-output-0");
        assert_eq!(o[0].stereo.as_deref(), Some("output:hdmi-stereo"));
        assert_eq!(o[0].surround.as_deref(), Some("output:hdmi-surround"));
        assert_eq!(o[1].surround, None);
    }

    #[test]
    fn analogue_when_the_screen_has_no_sound() {
        let o = card_outputs(&optiplex("not available"));
        assert_eq!(o.iter().map(|o| o.port.as_str()).collect::<Vec<_>>(), ["analog-output-lineout"]);
    }

    #[test]
    fn a_connected_bluetooth_speaker_comes_first() {
        let mut c = optiplex("available");
        c.as_array_mut().unwrap().push(json!({"name": "bluez_card.AA_BB", "properties": {"device.description": "Kitchen speaker"}, "active_profile": "a2dp-sink",
            "profiles": {"a2dp-sink": {"sinks": 1, "sources": 0, "priority": 132, "available": true}},
            "ports": {"speaker-output": {"description": "Speaker", "type": "Speaker", "priority": 0, "availability": "available", "profiles": ["a2dp-sink"], "properties": {}}}}));
        assert_eq!(card_outputs(&c)[0].name, "Kitchen speaker");
    }
}
