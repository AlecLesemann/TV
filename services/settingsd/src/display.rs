//! Resolution, refresh rate and scale, through sway.
use crate::ctx::{on_change, Ctx};
use crate::sway::{self, Sway};
use common::{failed, Error, Result};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use zbus::{interface, object_server::SignalEmitter};

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Mode {
    pub width: u32,
    pub height: u32,
    /// Millihertz, as sway reports it.
    pub refresh: u32,
}

impl Mode {
    fn from_sway(v: &Value) -> Option<Mode> {
        let n = |k: &str| v[k].as_u64().map(|x| x as u32);
        Some(Mode { width: n("width")?, height: n("height")?, refresh: n("refresh")? })
    }
    fn json(self) -> Value {
        json!({"width": self.width, "height": self.height, "refresh": self.refresh as f64 / 1000.0})
    }
    /// The stored form of display.preferred_mode.
    fn text(self) -> String {
        format!("{}x{}@{:.3}", self.width, self.height, self.refresh as f64 / 1000.0)
    }
}

fn parse(s: &str) -> Option<Mode> {
    let (size, hz) = s.split_once('@')?;
    let (w, h) = size.split_once('x')?;
    Some(Mode { width: w.parse().ok()?, height: h.parse().ok()?, refresh: (hz.parse::<f64>().ok()? * 1000.0).round() as u32 })
}

/// The interface is laid out for 1920x1080, whatever the panel is.
pub fn scale(m: Mode) -> f64 {
    let s = (m.width as f64 / 1920.0).min(m.height as f64 / 1080.0);
    (s * 10000.0).round() / 10000.0
}

/// With "auto": the screen's own preference, unless that is a slow mode such as 4K at 30 Hz (typical of older
/// DisplayPort-to-HDMI adapters), where a smooth 1080p is the better television.
fn automatic(preferred: Mode, modes: &[Mode]) -> Mode {
    if preferred.refresh >= 48_000 {
        return preferred;
    }
    modes
        .iter()
        .copied()
        .filter(|m| m.refresh >= 48_000 && m.refresh <= 61_000 && m.height <= preferred.height && m.height <= 1080)
        .max_by_key(|m| (m.height, m.width.min(1920), m.refresh))
        .unwrap_or(preferred)
}

/// The offered mode closest to the wanted one; None if the size is not offered or the rate is over 1 Hz off.
fn matching(want: Mode, modes: &[Mode]) -> Option<Mode> {
    modes
        .iter()
        .copied()
        .filter(|m| m.width == want.width && m.height == want.height && m.refresh.abs_diff(want.refresh) <= 1000)
        .min_by_key(|m| m.refresh.abs_diff(want.refresh))
}

/// A virtual TV takes the size of the screen it is shown on, which vm-graphics got from the PC: the offered mode nearest
/// to 60 Hz. True when the size is not offered and has to be set as a custom mode.
fn hosted(vm: &str, modes: &[Mode]) -> Option<(Mode, bool)> {
    let (w, h) = vm.lines().find_map(|l| l.strip_prefix("size="))?.split_once('x')?;
    let want = Mode { width: w.parse().ok()?, height: h.parse().ok()?, refresh: 60_000 };
    let offered = modes.iter().copied().filter(|m| m.width == want.width && m.height == want.height);
    Some(offered.min_by_key(|m| m.refresh.abs_diff(60_000)).map_or((want, true), |m| (m, false)))
}

struct Output {
    name: String,
    raw: Value,
    current: Option<Mode>,
    modes: Vec<Mode>,
}

async fn outputs() -> Result<Vec<Output>> {
    let v = Sway::connect().await.map_err(failed)?.request(sway::GET_OUTPUTS, "").await.map_err(failed)?;
    Ok(v.as_array()
        .into_iter()
        .flatten()
        .map(|o| {
            let mut modes: Vec<Mode> = vec![];
            for m in o["modes"].as_array().into_iter().flatten().filter_map(Mode::from_sway) {
                if !modes.contains(&m) {
                    modes.push(m);
                }
            }
            Output { name: o["name"].as_str().unwrap_or("").into(), current: Mode::from_sway(&o["current_mode"]), modes, raw: o.clone() }
        })
        .collect())
}

async fn apply(output: &str, m: Mode, custom: bool) -> Result<()> {
    let kind = if custom { "--custom " } else { "" };
    sway::command(&format!("output \"{output}\" mode {kind}{}Hz scale {}", m.text(), scale(m))).await
}

struct Pending {
    output: String,
    before: Mode,
    after: Mode,
    timer: tokio::task::JoinHandle<()>,
}

#[derive(Clone)]
pub struct Display {
    ctx: Ctx,
    pending: Arc<Mutex<Option<Pending>>>,
}

impl Display {
    pub fn new(ctx: Ctx) -> Self {
        Display { ctx, pending: Default::default() }
    }

    /// Follows sway: applies the stored mode and key repeat at start, on hotplug and after a sway restart.
    pub fn start(&self) {
        let me = self.clone();
        tokio::spawn(async move {
            loop {
                if let Err(e) = me.follow().await {
                    if e.kind() != std::io::ErrorKind::NotFound {
                        eprintln!("sway: {e}");
                    }
                }
                tokio::time::sleep(Duration::from_secs(1)).await;
            }
        });
        let me = self.clone();
        on_change(&self.ctx, &["display.preferred_mode", "remote.repeat"], move |k, _| {
            let me = me.clone();
            async move {
                if k.starts_with("remote.") { me.apply_repeat().await } else { me.apply_stored().await }
            }
        });
    }

    async fn follow(&self) -> std::io::Result<()> {
        let mut s = Sway::connect().await?;
        s.request(sway::SUBSCRIBE, r#"["output"]"#).await?;
        self.apply_repeat().await;
        self.apply_stored().await;
        loop {
            s.read().await?;
            self.apply_stored().await;
            self.ctx.emit("Display1", "Changed", &()).await;
        }
    }

    async fn apply_repeat(&self) {
        let (d, r) = (self.ctx.get_u32("remote.repeat_delay_ms"), self.ctx.get_u32("remote.repeat_rate"));
        if let Err(e) = sway::command(&format!("input type:keyboard repeat_delay {d}; input type:keyboard repeat_rate {r}")).await {
            eprintln!("key repeat: {e}");
        }
    }

    async fn apply_stored(&self) {
        if self.pending.lock().unwrap().is_some() {
            return;
        }
        let Ok(list) = outputs().await else { return };
        let vm = std::fs::read_to_string("/run/tvos-vm").unwrap_or_default();
        let stored = parse(&self.ctx.get_str("display.preferred_mode"));
        for o in list {
            let Some(current) = o.current else { continue };
            // The kernel lists the screen's preferred mode first.
            let native = o.modes.first().copied().unwrap_or(current);
            // An output with no mode list (virtual machines) only takes custom modes.
            let (want, custom) = stored.and_then(|m| matching(m, &o.modes)).map(|m| (m, o.modes.is_empty()))
                .or_else(|| hosted(&vm, &o.modes)).unwrap_or_else(|| (automatic(native, &o.modes), o.modes.is_empty()));
            let scale_now = o.raw["scale"].as_f64().unwrap_or(0.0);
            if want != current || (scale_now - scale(want)).abs() > 0.01 {
                if let Err(e) = apply(&o.name, want, custom).await {
                    eprintln!("{}: {e}", o.name);
                }
            }
        }
    }

    async fn finish(&self, keep: bool) -> Result<()> {
        let Some(p) = self.pending.lock().unwrap().take() else { return Ok(()) };
        if keep {
            p.timer.abort();
            self.ctx.set("display.preferred_mode", Some(p.after.text().into())).await
        } else {
            // Called from the timer itself or from a new SetMode.
            apply(&p.output, p.before, false).await
        }
    }
}

#[interface(name = "org.tvos.Display1")]
impl Display {
    async fn list(&self) -> Result<String> {
        let l: Vec<Value> = outputs()
            .await?
            .into_iter()
            .map(|o| {
                json!({"name": o.name, "make": o.raw["make"], "model": o.raw["model"], "current": o.current.map(Mode::json),
                       "modes": o.modes.iter().map(|m| m.json()).collect::<Vec<_>>(), "scale": o.raw["scale"]})
            })
            .collect();
        Ok(Value::from(l).to_string())
    }

    async fn set_mode(&self, output: &str, width: u32, height: u32, refresh: f64, confirm_seconds: u32) -> Result<()> {
        self.finish(false).await?;
        let list = outputs().await?;
        let o = list.iter().find(|o| o.name == output).ok_or_else(|| Error::NotFound(format!("no output {output}")))?;
        let want = Mode { width, height, refresh: (refresh * 1000.0).round() as u32 };
        let mode = matching(want, &o.modes).ok_or_else(|| Error::InvalidArgument("the screen does not offer this mode".into()))?;
        let before = o.current.unwrap_or(mode);
        if confirm_seconds == 0 {
            apply(output, mode, false).await?;
            return self.ctx.set("display.preferred_mode", Some(mode.text().into())).await;
        }
        let me = self.clone();
        let timer = tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(confirm_seconds.min(60) as u64)).await;
            if let Err(e) = me.finish(false).await {
                eprintln!("could not go back to the previous mode: {e}");
            }
        });
        // Set before applying, so that the output event does not undo it.
        *self.pending.lock().unwrap() = Some(Pending { output: output.into(), before, after: mode, timer });
        let r = apply(output, mode, false).await;
        if r.is_err() {
            if let Some(p) = self.pending.lock().unwrap().take() {
                p.timer.abort();
            }
        }
        r
    }

    async fn confirm(&self) -> Result<()> {
        self.finish(true).await
    }

    async fn revert(&self) -> Result<()> {
        if let Some(p) = &*self.pending.lock().unwrap() {
            p.timer.abort();
        }
        self.finish(false).await
    }

    #[zbus(signal)]
    async fn changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
}

#[cfg(test)]
mod tests {
    use super::*;
    const fn m(width: u32, height: u32, refresh: u32) -> Mode {
        Mode { width, height, refresh }
    }

    #[test]
    fn scales_to_the_layout_size() {
        assert_eq!(scale(m(3840, 2160, 60000)), 2.0);
        assert_eq!(scale(m(1920, 1080, 60000)), 1.0);
        assert_eq!(scale(m(1280, 720, 60000)), 0.6667);
        assert_eq!(scale(m(1360, 768, 60000)), 0.7083);
    }

    #[test]
    fn slow_4k_gives_way_to_smooth_1080p() {
        let modes = [m(3840, 2160, 30000), m(1920, 1080, 120000), m(1920, 1080, 60000), m(1920, 1080, 59940), m(1280, 720, 60000)];
        assert_eq!(automatic(modes[0], &modes), modes[2]);
        assert_eq!(automatic(m(3840, 2160, 60000), &modes), m(3840, 2160, 60000));
        assert_eq!(automatic(m(3840, 2160, 30000), &[m(3840, 2160, 30000)]), m(3840, 2160, 30000));
    }

    #[test]
    fn stored_modes_round_trip_and_match_loosely() {
        let modes = [m(1920, 1080, 60000), m(1920, 1080, 59940)];
        assert_eq!(parse(&modes[1].text()), Some(modes[1]));
        assert_eq!(matching(parse("1920x1080@59.94").unwrap(), &modes), Some(modes[1]));
        assert_eq!(matching(m(1920, 1080, 50000), &modes), None);
        assert_eq!(parse("auto"), None);
    }
}
