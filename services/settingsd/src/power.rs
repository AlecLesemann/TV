//! Sleep, restart, idle detection, the sleep timer, and the television's own power over HDMI-CEC.
use crate::bus::signals;
use crate::ctx::{on_change, Ctx};
use crate::sway;
use common::{failed, Error, Result};
use std::collections::HashMap;
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;
use tokio::sync::Notify;
use zbus::{interface, message::Header, object_server::SignalEmitter, MatchRule};

const LOGIN: (&str, &str, &str) = ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager");

#[derive(Clone)]
pub struct Power {
    ctx: Ctx,
    inhibitors: Arc<Mutex<HashMap<u32, (String, String)>>>,
    next_cookie: Arc<Mutex<u32>>,
    timer: Arc<Mutex<Option<tokio::task::JoinHandle<()>>>>,
    /// What the timer is set to: minutes, 0 for off, -1 for when the video ends.
    timer_setting: Arc<Mutex<i32>>,
    idle: Arc<AtomicBool>,
    /// Asleep without hardware suspend: the screen is off until a key is pressed.
    dark: Arc<AtomicBool>,
    /// Restarts the idle watcher, and so its countdown.
    rewatch: Arc<Notify>,
}

impl Power {
    pub fn new(ctx: Ctx) -> Self {
        Power {
            ctx,
            inhibitors: Default::default(),
            next_cookie: Arc::new(Mutex::new(1)),
            timer: Default::default(),
            timer_setting: Default::default(),
            idle: Default::default(),
            dark: Default::default(),
            rewatch: Default::default(),
        }
    }

    pub fn start(&self) {
        tokio::spawn(self.clone().watch_idle());
        let me = self.clone();
        on_change(&self.ctx, &["screensaver.", "power."], move |k, v| {
            let me = me.clone();
            async move {
                if k == "power.cec_control" {
                    me.input("Configure", &(serde_json::json!({ "cec": v }).to_string(),)).await;
                }
                me.rewatch.notify_one();
            }
        });
        tokio::spawn(self.clone().watch_session_bus());
        if self.ctx.system.is_some() {
            tokio::spawn(self.clone().watch_system_bus());
        }
    }

    async fn input<B: serde::Serialize + zbus::zvariant::DynamicType>(&self, method: &str, body: &B) {
        let Some(sys) = &self.ctx.system else { return };
        let r = sys.call_method(Some("org.tvos.Input1"), "/org/tvos/Input1", Some("org.tvos.Input1"), method, body).await;
        // Most computers have no CEC, so NotSupported is the normal answer.
        if let Err(e) = r {
            if !e.to_string().contains("NotSupported") {
                eprintln!("Input1.{method}: {e}");
            }
        }
    }

    async fn tv_power(&self, on: bool) {
        if self.ctx.get_bool("power.cec_control") {
            let _ = tokio::time::timeout(Duration::from_secs(4), self.input("TvPower", &(on,))).await;
        }
    }

    /// Releases the inhibitors of programs that crashed or quit.
    async fn watch_session_bus(self) {
        let rule = MatchRule::builder().msg_type(zbus::message::Type::Signal).interface("org.freedesktop.DBus").unwrap().member("NameOwnerChanged").unwrap().build();
        let Ok(mut s) = signals(&self.ctx.session, rule).await else { return };
        while let Some(m) = s.recv().await {
            if let Ok((name, _, new)) = m.body().deserialize::<(String, String, String)>() {
                if new.is_empty() {
                    self.drop_inhibitors(|_, owner| owner == name);
                }
            }
        }
    }

    async fn watch_system_bus(self) {
        let sys = self.ctx.system.clone().unwrap();
        let rule = |i: &'static str, m: &'static str| MatchRule::builder().msg_type(zbus::message::Type::Signal).interface(i).unwrap().member(m).unwrap().build();
        let (Ok(mut sleep), Ok(mut standby)) = (
            signals(&sys, rule(LOGIN.2, "PrepareForSleep")).await,
            signals(&sys, rule("org.tvos.Input1", "TvStandby")).await,
        ) else {
            return;
        };
        loop {
            tokio::select! {
                Some(m) = sleep.recv() => {
                    if m.body().deserialize::<bool>().is_ok_and(|starting| !starting) {
                        let _ = sway::command("output * power on").await;
                        self.set_idle(false).await;
                        self.rewatch.notify_one();
                        self.tv_power(true).await;
                    }
                }
                Some(_) = standby.recv() => {
                    // The TV was switched off with its own remote. Going to sleep must not wait on the TV again.
                    if self.ctx.get_bool("power.cec_control") && !self.dark.load(SeqCst) {
                        if let Err(e) = self.suspend().await { eprintln!("sleep: {e}"); }
                    }
                }
                else => return,
            }
        }
    }

    async fn login(&self, method: &str) -> Result<()> {
        self.ctx.store.lock().unwrap().flush();
        let sys = self.ctx.system()?;
        sys.call_method(Some(LOGIN.0), LOGIN.1, Some(LOGIN.2), method, &(false,)).await.map_err(failed)?;
        Ok(())
    }

    async fn suspend(&self) -> Result<()> {
        let can = match &self.ctx.system {
            Some(sys) => sys
                .call_method(Some(LOGIN.0), LOGIN.1, Some(LOGIN.2), "CanSuspend", &())
                .await
                .and_then(|m| m.body().deserialize::<String>())
                .unwrap_or_default(),
            None => String::new(),
        };
        if can == "yes" {
            return self.login("Suspend").await;
        }
        // No hardware sleep: the screen goes dark and any key brings it back.
        self.set_idle(true).await;
        self.dark.store(true, SeqCst);
        sway::command("output * power off").await?;
        self.rewatch.notify_one();
        Ok(())
    }

    async fn set_idle(&self, idle: bool) {
        if self.idle.swap(idle, SeqCst) != idle {
            self.ctx.emit("Power1", "IdleChanged", &(idle,)).await;
        }
    }

    /// Stops a running sleep timer and notes what replaces it.
    async fn reset_timer(&self, setting: i32) {
        if let Some(t) = self.timer.lock().unwrap().take() {
            t.abort();
        }
        self.note_timer(setting).await;
    }

    async fn note_timer(&self, setting: i32) {
        *self.timer_setting.lock().unwrap() = setting;
        if let Ok(i) = self.ctx.session.object_server().interface::<_, Power>("/org/tvos/Power1").await {
            let _ = i.get().await.sleep_timer_changed(i.signal_emitter()).await;
        }
    }

    async fn toast(&self, text: &str) {
        let toast = (text, r#"{"icon":"sleep","timeout_ms":10000}"#);
        let _ = self.ctx.session.call_method(Some("org.tvos.Shell1"), "/org/tvos/Shell1", Some("org.tvos.Shell1"), "Toast", &toast).await;
    }

    fn drop_inhibitors(&self, f: impl Fn(u32, &str) -> bool) {
        let mut i = self.inhibitors.lock().unwrap();
        let before = i.len();
        i.retain(|c, (owner, _)| !f(*c, owner));
        if i.len() != before && i.is_empty() {
            // The countdown starts again now, not when playback began.
            self.rewatch.notify_one();
        }
    }

    /// Arguments for swayidle, or None when nothing should happen while idle.
    fn idle_args(&self) -> Option<Vec<String>> {
        let mut a = vec![];
        let mut add = |secs: u32, word: &str| a.extend(["timeout".into(), secs.to_string(), format!("echo {word}"), "resume".into(), "echo active".into()]);
        if self.dark.load(SeqCst) {
            // Only waiting for a key. The delay lets go of the press that sent us to sleep.
            add(1, "dark");
            return Some(a);
        }
        if !self.inhibitors.lock().unwrap().is_empty() {
            return None;
        }
        if self.ctx.get_bool("screensaver.enabled") {
            add(self.ctx.get_u32("screensaver.after_minutes") * 60, "idle");
        }
        let sleep = self.ctx.get_u32("power.sleep_after_minutes");
        if sleep > 0 {
            add(sleep * 60, "sleep");
        }
        (!a.is_empty()).then_some(a)
    }

    async fn watch_idle(self) {
        loop {
            let Some(args) = self.idle_args() else {
                self.rewatch.notified().await;
                continue;
            };
            let mut cmd = Command::new("swayidle");
            cmd.args(args).stdout(Stdio::piped()).stderr(Stdio::null()).stdin(Stdio::null()).kill_on_drop(true);
            if std::env::var_os("WAYLAND_DISPLAY").is_none() {
                cmd.env("WAYLAND_DISPLAY", "wayland-1");
            }
            let mut child = match cmd.spawn() {
                Ok(c) => c,
                Err(e) => {
                    eprintln!("swayidle: {e}");
                    tokio::time::sleep(Duration::from_secs(30)).await;
                    continue;
                }
            };
            let mut lines = BufReader::new(child.stdout.take().unwrap()).lines();
            loop {
                tokio::select! {
                    _ = self.rewatch.notified() => break,
                    l = lines.next_line() => match l.ok().flatten().as_deref() {
                        Some("idle") => self.set_idle(true).await,
                        Some("sleep") => { if let Err(e) = self.sleep().await { eprintln!("sleep: {e}"); } }
                        Some("active") => {
                            if self.dark.swap(false, SeqCst) {
                                let _ = sway::command("output * power on").await;
                                let me = self.clone();
                                tokio::spawn(async move { me.tv_power(true).await });
                                self.set_idle(false).await;
                                break;
                            }
                            self.set_idle(false).await;
                        }
                        Some(_) => {}
                        None => {
                            // The compositor went away, or is not up yet.
                            tokio::time::sleep(Duration::from_secs(2)).await;
                            break;
                        }
                    }
                }
            }
            let _ = child.kill().await;
        }
    }
}

#[interface(name = "org.tvos.Power1")]
impl Power {
    async fn sleep(&self) -> Result<()> {
        self.tv_power(false).await;
        self.suspend().await
    }

    async fn wake(&self) -> Result<()> {
        if self.dark.swap(false, SeqCst) { self.tv_power(true).await; }
        sway::command("output * power on").await?;
        self.set_idle(false).await;
        self.rewatch.notify_one();
        Ok(())
    }

    async fn restart(&self) -> Result<()> {
        self.login("Reboot").await
    }

    async fn power_off(&self) -> Result<()> {
        self.tv_power(false).await;
        self.login("PowerOff").await
    }

    async fn set_sleep_timer(&self, minutes: u32) -> Result<()> {
        if minutes > 24 * 60 {
            return Err(Error::InvalidArgument("at most 24 hours".into()));
        }
        self.reset_timer(minutes as i32).await;
        if minutes == 0 {
            return Ok(());
        }
        let me = self.clone();
        let task = tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs((minutes as u64 - 1) * 60)).await;
            me.toast("Going to sleep in one minute").await;
            tokio::time::sleep(Duration::from_secs(60)).await;
            me.timer.lock().unwrap().take();
            me.note_timer(0).await;
            if let Err(e) = me.sleep().await {
                eprintln!("sleep timer: {e}");
            }
        });
        *self.timer.lock().unwrap() = Some(task);
        Ok(())
    }

    async fn sleep_after_video(&self, on: bool) {
        self.reset_timer(if on { -1 } else { 0 }).await;
    }

    async fn video_ended(&self) -> bool {
        if *self.timer_setting.lock().unwrap() != -1 {
            return false;
        }
        self.reset_timer(0).await;
        let me = self.clone();
        let task = tokio::spawn(async move {
            me.toast("The video has ended. Going to sleep").await;
            tokio::time::sleep(Duration::from_secs(5)).await;
            me.timer.lock().unwrap().take();
            if let Err(e) = me.sleep().await {
                eprintln!("sleep after the video: {e}");
            }
        });
        *self.timer.lock().unwrap() = Some(task);
        true
    }

    #[zbus(property)]
    fn sleep_timer(&self) -> i32 {
        *self.timer_setting.lock().unwrap()
    }

    async fn inhibit(&self, who: &str, reason: &str, #[zbus(header)] h: Header<'_>) -> Result<u32> {
        let owner = h.sender().map(|s| s.to_string()).unwrap_or_default();
        let cookie = {
            let mut n = self.next_cookie.lock().unwrap();
            *n = n.wrapping_add(1).max(1);
            *n
        };
        self.inhibitors.lock().unwrap().insert(cookie, (owner, format!("{who}: {reason}")));
        self.rewatch.notify_one();
        self.set_idle(false).await;
        Ok(cookie)
    }

    fn release(&self, cookie: u32) {
        self.drop_inhibitors(|c, _| c == cookie);
    }

    #[zbus(signal)]
    async fn idle_changed(e: &SignalEmitter<'_>, idle: bool) -> zbus::Result<()>;
}
