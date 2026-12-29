//! Finds input devices, decides what they are, and streams their events.

use crate::engine::{AxisButtons, Source};
use crate::keys::Kind;
use evdev::{AbsoluteAxisCode as Abs, Device, EventType, KeyCode, RelativeAxisCode};
use std::path::{Path, PathBuf};
use tokio::sync::{mpsc, watch};

pub const VIRTUAL_NAME: &str = "TVOS Virtual Remote";

/// One /dev/input/eventN node.
#[derive(Clone, Debug)]
pub struct Node {
    pub kind: Kind,
    pub name: String,
    pub vendor: u16,
    pub product: u16,
    pub bus: &'static str,
    /// Same for all interfaces of one physical device.
    pub physical: String,
    /// False for nodes that carry pointer motion: grabbing those would kill the pointer.
    pub can_grab: bool,
    /// A full keyboard's letter keys are on this node.
    pub letters: bool,
    /// Has a Back or Home button, as remotes and couch keyboards do.
    pub remote_keys: bool,
    pub pointer: bool,
    pub sysfs: PathBuf,
}

pub enum Event {
    Key(Source, u32, bool),
    Scan(u32),
    Gone,
}

fn looks_like_remote(name: &str) -> bool {
    let n = name.to_lowercase();
    ["remote", "flirc", "air mouse", "airmouse", "fire tv", "firetv", "shield", "chromecast", "google tv", "media center ed"]
        .iter()
        .any(|w| n.contains(w))
}

fn bus_name(bus: u16) -> &'static str {
    match bus {
        0x03 => "usb",
        0x05 => "bluetooth",
        0x11 => "ps2",
        0x19 => "host",
        0x1e => "cec",
        _ => "other",
    }
}

/// Opens a node if it is something a person presses. Returns None for lid switches, HDMI jacks and so on.
pub fn probe(path: &Path) -> Option<(Device, Node)> {
    let dev = Device::open(path).ok()?;
    let name = dev.name().unwrap_or("").trim().to_string();
    if name == VIRTUAL_NAME {
        return None;
    }
    let id = dev.input_id();
    let bus = id.bus_type().0;
    let sysfs = std::fs::canonicalize(Path::new("/sys/class/input").join(path.file_name()?).join("device")).unwrap_or_default();
    let keys = dev.supported_keys()?;
    let has = |k: u16| keys.contains(KeyCode(k));
    let buttons = keys.iter().filter(|k| k.0 < 0x100 || (0x160..0x2c0).contains(&k.0)).count();
    // ACPI power button, video bus and laptop hotkeys belong to logind and the firmware.
    if bus == 0x19 && !sysfs.components().any(|c| c.as_os_str() == "rc") {
        return None;
    }
    let is_rc = sysfs.components().any(|c| c.as_os_str() == "rc");
    let pointer = dev.supported_relative_axes().is_some_and(|r| r.contains(RelativeAxisCode::REL_X)) && has(0x110);
    let touchpad = has(0x145);
    // Q to P, A to L and Z to M.
    let letters = (16..=25).chain(30..=38).chain(44..=50).all(has);
    let kind = if bus == 0x1e {
        Kind::Cec
    } else if is_rc {
        Kind::Infrared
    } else if has(0x130) && (has(0x131) || dev.supported_absolute_axes().is_some_and(|a| a.contains(Abs::ABS_X))) && !touchpad {
        Kind::Gamepad
    } else if letters && !looks_like_remote(&name) {
        Kind::Keyboard
    } else if (pointer || touchpad) && buttons < 5 {
        Kind::Mouse
    } else if buttons == 0 {
        return None;
    } else {
        Kind::Remote
    };
    let uniq = dev.unique_name().unwrap_or("").trim();
    let phys = dev.physical_path().unwrap_or("");
    let physical = if !uniq.is_empty() && kind != Kind::Infrared {
        uniq.to_string()
    } else {
        phys.split("/input").next().unwrap_or("").to_string()
    };
    let node = Node {
        kind,
        vendor: id.vendor(),
        product: id.product(),
        bus: bus_name(bus),
        physical,
        can_grab: !pointer && !touchpad,
        letters,
        remote_keys: has(158) || has(172),
        pointer,
        sysfs,
        name,
    };
    Some((dev, node))
}

/// Streams a node's events until it goes away. `grab` says whether we should own it exclusively.
pub fn spawn_reader(key: u64, dev: Device, node: &Node, mut grab: watch::Receiver<bool>, tx: mpsc::UnboundedSender<(u64, Event)>) {
    let mut axes: Vec<(u16, AxisButtons)> = vec![];
    if node.kind == Kind::Gamepad {
        for (axis, info) in dev.get_absinfo().into_iter().flatten() {
            let (min, max) = (info.minimum(), info.maximum());
            let b = match axis {
                Abs::ABS_HAT0X => AxisButtons::new(546, 547, Source::Hat, min, max),
                Abs::ABS_HAT0Y => AxisButtons::new(544, 545, Source::Hat, min, max),
                Abs::ABS_X => AxisButtons::new(546, 547, Source::Stick, min, max),
                Abs::ABS_Y => AxisButtons::new(544, 545, Source::Stick, min, max),
                // Some pads put the right stick on Z/RZ. That rests in the middle, a trigger at the minimum.
                Abs::ABS_Z if is_trigger(info.value(), min, max) => AxisButtons::new(0, 312, Source::Trigger, min, max),
                Abs::ABS_RZ if is_trigger(info.value(), min, max) => AxisButtons::new(0, 313, Source::Trigger, min, max),
                _ => continue,
            };
            axes.push((axis.0, b));
        }
    }
    let infrared = node.kind == Kind::Infrared;
    let name = node.name.clone();
    tokio::spawn(async move {
        let mut stream = match dev.into_event_stream() {
            Ok(s) => s,
            Err(e) => {
                eprintln!("{name}: {e}");
                let _ = tx.send((key, Event::Gone));
                return;
            }
        };
        let mut grabbed = false;
        let mut scan = None;
        let mut packet_has_key = false;
        let mut held = 0i32;
        loop {
            let want = *grab.borrow_and_update();
            if want != grabbed {
                let r = if want { stream.device_mut().grab() } else { stream.device_mut().ungrab() };
                match r {
                    Ok(()) => {}
                    Err(e) => eprintln!("{name}: grab={want}: {e}"),
                }
                grabbed = want;
            }
            let ev = tokio::select! {
                r = grab.changed() => { if r.is_err() { return; } continue; }
                ev = stream.next_event() => ev,
            };
            let Ok(ev) = ev else {
                let _ = tx.send((key, Event::Gone));
                return;
            };
            let send = |e| {
                let _ = tx.send((key, e));
            };
            match ev.event_type() {
                // 2 is the kernel's own repeat; the compositor does repeats from the held state.
                EventType::KEY if ev.value() != 2 => {
                    packet_has_key = true;
                    held = (held + if ev.value() == 1 { 1 } else { -1 }).max(0);
                    send(Event::Key(Source::Key, ev.code() as u32, ev.value() == 1));
                }
                EventType::ABSOLUTE => {
                    for (_, b) in axes.iter_mut().filter(|(a, _)| *a == ev.code()) {
                        let source = b.source;
                        for (raw, down) in b.update(ev.value()) {
                            send(Event::Key(source, raw, down));
                        }
                    }
                }
                EventType::MISC if infrared && ev.code() == 4 => scan = Some(ev.value() as u32),
                EventType::SYNCHRONIZATION => {
                    if let Some(code) = scan.take() {
                        // With a kernel key, the scancode comes with the key event or while the key is held.
                        if !packet_has_key && held == 0 {
                            send(Event::Scan(code));
                        }
                    }
                    packet_has_key = false;
                }
                _ => {}
            }
        }
    });
}

fn is_trigger(value: i32, min: i32, max: i32) -> bool {
    (value as i64 - min as i64) * 4 < (max as i64 - min as i64)
}

/// Lets a press on this device wake the computer from sleep.
pub fn enable_wakeup(node: &Node) {
    let mut p = node.sysfs.as_path();
    while let Some(parent) = p.parent() {
        let f = p.join("power/wakeup");
        if let Ok(v) = std::fs::read_to_string(&f) {
            if v.trim() == "disabled" {
                let _ = std::fs::write(&f, "enabled");
            }
            if !v.trim().is_empty() {
                return;
            }
        }
        p = parent;
    }
}

/// Makes an infrared receiver decode every protocol, so that any remote can be taught.
pub fn enable_all_protocols(node: &Node) {
    let Some(rc) = node.sysfs.ancestors().find(|p| {
        p.file_name().is_some_and(|n| n.to_string_lossy().starts_with("rc")) && p.join("protocols").exists()
    }) else {
        return;
    };
    let f = rc.join("protocols");
    for p in std::fs::read_to_string(&f).unwrap_or_default().split_whitespace() {
        // Enabled ones are shown in brackets. "lirc" is not a decoder and "other"/"unknown" cannot be set.
        if !p.starts_with('[') && !matches!(p, "lirc" | "other" | "unknown") {
            let _ = std::fs::write(&f, format!("+{p}"));
        }
    }
}
