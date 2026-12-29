//! Turns raw key events into canonical key events. Pure logic: time is passed in, so it is testable.

use crate::keys::{self, Kind, BACK, HOME, KEY_ESC, MENU, OK, QUICK_SETTINGS};
use std::collections::HashMap;
use std::time::{Duration, Instant};

pub const HOLD: Duration = Duration::from_millis(500);
/// Holding Back goes home, for remotes (and TVs over CEC) that have no usable Home button.
pub const HOLD_BACK: Duration = Duration::from_millis(900);
/// Infrared scancodes have no release event; the receiver repeats them about every 110 ms.
pub const SCAN_RELEASE: Duration = Duration::from_millis(250);

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Keymap {
    Native,
    Web,
    /// The app reads gamepads itself; only Home is taken from them.
    Game,
}

impl Keymap {
    pub fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "native" => Keymap::Native,
            "web" => Keymap::Web,
            "game" => Keymap::Game,
            _ => return None,
        })
    }
    pub fn name(self) -> &'static str {
        match self {
            Keymap::Native => "native",
            Keymap::Web => "web",
            Keymap::Game => "game",
        }
    }
}

/// Which physical control produced a raw code. A pad can report one button in two ways.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Source {
    Key,
    Hat,
    Stick,
    Trigger,
    Scan,
}

pub type Out = (u16, bool);

enum Press {
    /// Emitted on press, released on release.
    Down(u16),
    /// Emitted on press; becomes a tap of `hold` when held until `at`.
    DownOrHold { code: u16, hold: u16, at: Instant },
    /// Nothing emitted yet: a tap of `tap` on release, or of `hold` at `at`.
    TapOrHold { tap: u16, hold: u16, at: Instant },
    /// Already dealt with; the release means nothing.
    Done,
}

pub type DeviceKey = u64;

pub struct Engine {
    keymap: Keymap,
    pressed: HashMap<(DeviceKey, Source, u32), Press>,
    scan_expiry: HashMap<(DeviceKey, u32), Instant>,
    refs: HashMap<u16, u32>,
}

impl Engine {
    pub fn new() -> Self {
        Engine { keymap: Keymap::Native, pressed: HashMap::new(), scan_expiry: HashMap::new(), refs: HashMap::new() }
    }

    pub fn keymap(&self) -> Keymap {
        self.keymap
    }

    pub fn set_keymap(&mut self, k: Keymap) {
        self.keymap = k;
    }

    fn down(&mut self, code: u16, out: &mut Vec<Out>) {
        let n = self.refs.entry(code).or_insert(0);
        *n += 1;
        if *n == 1 {
            out.push((code, true));
        }
    }

    fn up(&mut self, code: u16, out: &mut Vec<Out>) {
        if let Some(n) = self.refs.get_mut(&code) {
            *n -= 1;
            if *n == 0 {
                self.refs.remove(&code);
                out.push((code, false));
            }
        }
    }

    fn tap(&mut self, code: u16, out: &mut Vec<Out>) {
        self.down(code, out);
        self.up(code, out);
    }

    fn translate(&self, code: u16) -> u16 {
        match (self.keymap, code) {
            (Keymap::Web, BACK) => KEY_ESC,
            _ => code,
        }
    }

    /// `mapping` is the user's map for the device and wins over the defaults.
    pub fn key(
        &mut self,
        dev: DeviceKey,
        kind: Kind,
        mapping: &HashMap<u32, u16>,
        source: Source,
        raw: u32,
        pressed: bool,
        now: Instant,
    ) -> Vec<Out> {
        let mut out = Vec::new();
        let id = (dev, source, raw);
        if !pressed {
            match self.pressed.remove(&id) {
                Some(Press::Down(c)) | Some(Press::DownOrHold { code: c, .. }) => self.up(c, &mut out),
                Some(Press::TapOrHold { tap, .. }) => self.tap(tap, &mut out),
                Some(Press::Done) | None => {}
            }
            return out;
        }
        if self.pressed.contains_key(&id) {
            return out;
        }
        let code = match mapping.get(&raw).copied().or_else(|| keys::default_key(kind, raw)) {
            Some(0) | None => return out,
            Some(c) => c,
        };
        if self.keymap == Keymap::Game && kind == Kind::Gamepad && code != HOME {
            return out;
        }
        let press = match code {
            // Enter on a keyboard acts at once and repeats, as in any text field.
            OK if kind == Kind::Keyboard && raw == OK as u32 => {
                self.down(OK, &mut out);
                Press::Down(OK)
            }
            OK => Press::TapOrHold { tap: OK, hold: MENU, at: now + HOLD },
            HOME => Press::TapOrHold { tap: HOME, hold: QUICK_SETTINGS, at: now + HOLD },
            BACK => {
                let code = self.translate(BACK);
                self.down(code, &mut out);
                Press::DownOrHold { code, hold: HOME, at: now + HOLD_BACK }
            }
            c => {
                let c = self.translate(c);
                self.down(c, &mut out);
                Press::Down(c)
            }
        };
        self.pressed.insert(id, press);
        out
    }

    /// An infrared scancode without a kernel key, seen for the first time or repeated.
    pub fn scan(&mut self, dev: DeviceKey, mapping: &HashMap<u32, u16>, raw: u32, now: Instant) -> Vec<Out> {
        self.scan_expiry.insert((dev, raw), now + SCAN_RELEASE);
        self.key(dev, Kind::Infrared, mapping, Source::Scan, raw, true, now)
    }

    pub fn next_deadline(&self) -> Option<Instant> {
        let holds = self.pressed.values().filter_map(|p| match p {
            Press::DownOrHold { at, .. } | Press::TapOrHold { at, .. } => Some(*at),
            _ => None,
        });
        holds.chain(self.scan_expiry.values().copied()).min()
    }

    pub fn tick(&mut self, now: Instant) -> Vec<Out> {
        let mut out = Vec::new();
        let due: Vec<_> = self
            .pressed
            .iter()
            .filter(|(_, p)| matches!(p, Press::DownOrHold { at, .. } | Press::TapOrHold { at, .. } if *at <= now))
            .map(|(id, _)| *id)
            .collect();
        for id in due {
            match self.pressed.insert(id, Press::Done) {
                Some(Press::DownOrHold { code, hold, .. }) => {
                    self.up(code, &mut out);
                    self.tap(hold, &mut out);
                }
                Some(Press::TapOrHold { hold, .. }) => self.tap(hold, &mut out),
                _ => {}
            }
        }
        let gone: Vec<_> = self.scan_expiry.iter().filter(|(_, t)| **t <= now).map(|(k, _)| *k).collect();
        for (dev, raw) in gone {
            self.scan_expiry.remove(&(dev, raw));
            let none = HashMap::new();
            out.extend(self.key(dev, Kind::Infrared, &none, Source::Scan, raw, false, now));
        }
        out
    }

    /// Releases everything a device was holding (unplugged, or its grab changed).
    pub fn release_device(&mut self, dev: DeviceKey) -> Vec<Out> {
        let mut out = Vec::new();
        let ids: Vec<_> = self.pressed.keys().filter(|(d, _, _)| *d == dev).copied().collect();
        for id in ids {
            if let Some(Press::Down(c) | Press::DownOrHold { code: c, .. }) = self.pressed.remove(&id) {
                self.up(c, &mut out);
            }
        }
        self.scan_expiry.retain(|(d, _), _| *d != dev);
        out
    }
}

/// Turns an axis into two opposite buttons, with hysteresis so that a resting stick does not chatter.
pub struct AxisButtons {
    pub negative: u32,
    pub positive: u32,
    pub source: Source,
    min: i32,
    max: i32,
    state: i8,
}

impl AxisButtons {
    pub fn new(negative: u32, positive: u32, source: Source, min: i32, max: i32) -> Self {
        AxisButtons { negative, positive, source, min, max, state: 0 }
    }

    /// Button changes caused by the new value.
    pub fn update(&mut self, value: i32) -> Vec<(u32, bool)> {
        let half = ((self.max as f32) - (self.min as f32)) / 2.0;
        if half <= 0.0 {
            return vec![];
        }
        // Triggers rest at the minimum, everything else in the middle.
        let v = if self.source == Source::Trigger {
            (value as f32 - self.min as f32) / (2.0 * half)
        } else {
            (value as f32 - self.min as f32) / half - 1.0
        };
        let limit = |held: bool| if held { 0.4 } else { 0.6 };
        let new = if v > limit(self.state > 0) {
            1
        } else if v < -limit(self.state < 0) {
            -1
        } else {
            0
        };
        let mut out = vec![];
        if new != self.state {
            let code = |s: i8| if s > 0 { self.positive } else { self.negative };
            if self.state != 0 {
                out.push((code(self.state), false));
            }
            if new != 0 {
                out.push((code(new), true));
            }
            self.state = new;
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Source::Key;

    struct T {
        e: Engine,
        t: Instant,
        map: HashMap<u32, u16>,
        kind: Kind,
    }
    impl T {
        fn new(kind: Kind) -> T {
            T { e: Engine::new(), t: Instant::now(), map: HashMap::new(), kind }
        }
        fn k(&mut self, raw: u32, down: bool) -> Vec<Out> {
            self.e.key(1, self.kind, &self.map, Key, raw, down, self.t)
        }
        fn wait(&mut self, ms: u64) -> Vec<Out> {
            self.t += Duration::from_millis(ms);
            self.e.tick(self.t)
        }
    }

    #[test]
    fn arrows_are_immediate_and_held() {
        let mut t = T::new(Kind::Remote);
        assert_eq!(t.k(103, true), [(103, true)]);
        assert_eq!(t.wait(3000), []);
        assert_eq!(t.k(103, false), [(103, false)]);
    }

    #[test]
    fn ok_taps_on_release_and_opens_menu_when_held() {
        let mut t = T::new(Kind::Remote);
        assert_eq!(t.k(353, true), []);
        assert_eq!(t.k(353, false), [(OK, true), (OK, false)]);
        t.k(353, true);
        assert_eq!(t.wait(499), []);
        assert_eq!(t.wait(1), [(MENU, true), (MENU, false)]);
        assert_eq!(t.wait(5000), []);
        assert_eq!(t.k(353, false), []);
        assert_eq!(t.e.next_deadline(), None);
    }

    #[test]
    fn keyboard_enter_is_immediate() {
        let mut t = T::new(Kind::Keyboard);
        assert_eq!(t.k(28, true), [(OK, true)]);
        assert_eq!(t.wait(2000), []);
        assert_eq!(t.k(28, false), [(OK, false)]);
        assert_eq!(t.k(353, true), []);
        assert_eq!(t.k(353, false), [(OK, true), (OK, false)]);
    }

    #[test]
    fn home_hold_is_quick_settings_and_back_hold_is_home() {
        let mut t = T::new(Kind::Remote);
        t.k(172, true);
        assert_eq!(t.wait(500), [(QUICK_SETTINGS, true), (QUICK_SETTINGS, false)]);
        t.k(172, false);
        assert_eq!(t.k(158, true), [(BACK, true)]);
        assert_eq!(t.wait(900), [(BACK, false), (HOME, true), (HOME, false)]);
        assert_eq!(t.k(158, false), []);
    }

    #[test]
    fn web_keymap_and_change_while_held() {
        let mut t = T::new(Kind::Remote);
        t.e.set_keymap(Keymap::Web);
        assert_eq!(t.k(158, true), [(KEY_ESC, true)]);
        t.e.set_keymap(Keymap::Native);
        assert_eq!(t.k(158, false), [(KEY_ESC, false)]);
        assert_eq!(t.k(158, true), [(BACK, true)]);
    }

    #[test]
    fn user_mapping_wins_and_none_disables() {
        let mut t = T::new(Kind::Remote);
        t.map.insert(700, HOME);
        t.map.insert(103, 0);
        t.k(700, true);
        assert_eq!(t.k(700, false), [(HOME, true), (HOME, false)]);
        assert_eq!(t.k(103, true), []);
        assert_eq!(t.k(103, false), []);
    }

    #[test]
    fn same_button_from_two_sources_is_one_press() {
        let mut t = T::new(Kind::Gamepad);
        assert_eq!(t.k(313, true), [(115, true)]);
        assert_eq!(t.e.key(1, Kind::Gamepad, &t.map, Source::Trigger, 313, true, t.t), []);
        assert_eq!(t.k(313, false), []);
        assert_eq!(t.e.key(1, Kind::Gamepad, &t.map, Source::Trigger, 313, false, t.t), [(115, false)]);
    }

    #[test]
    fn game_keymap_leaves_only_home() {
        let mut t = T::new(Kind::Gamepad);
        t.e.set_keymap(Keymap::Game);
        assert_eq!(t.k(544, true), []);
        t.k(316, true);
        assert_eq!(t.k(316, false), [(HOME, true), (HOME, false)]);
    }

    #[test]
    fn unplugging_releases_keys() {
        let mut t = T::new(Kind::Remote);
        t.k(103, true);
        t.k(353, true);
        assert_eq!(t.e.release_device(1), [(103, false)]);
        assert_eq!(t.wait(5000), []);
        assert_eq!(t.e.next_deadline(), None);
    }

    #[test]
    fn scancode_repeats_hold_then_release() {
        let mut t = T::new(Kind::Infrared);
        let raw = keys::scancode_raw(0x800f0422);
        t.map.insert(raw, 103);
        assert_eq!(t.e.scan(1, &t.map, raw, t.t), [(103, true)]);
        assert_eq!(t.wait(110), []);
        assert_eq!(t.e.scan(1, &t.map, raw, t.t), []);
        assert_eq!(t.wait(200), []);
        assert_eq!(t.wait(50), [(103, false)]);
    }

    #[test]
    fn unmapped_scancode_does_not_leave_a_timer() {
        let mut t = T::new(Kind::Infrared);
        assert_eq!(t.e.scan(1, &t.map, keys::scancode_raw(5), t.t), []);
        t.wait(300);
        assert_eq!(t.e.next_deadline(), None);
    }

    #[test]
    fn stick_has_hysteresis_and_trigger_rests_at_minimum() {
        let mut a = AxisButtons::new(546, 547, Source::Stick, -32768, 32767);
        assert_eq!(a.update(15000), []);
        assert_eq!(a.update(21000), [(547, true)]);
        assert_eq!(a.update(15000), []);
        assert_eq!(a.update(-30000), [(547, false), (546, true)]);
        assert_eq!(a.update(0), [(546, false)]);
        let mut t = AxisButtons::new(0, 313, Source::Trigger, 0, 255);
        assert_eq!(t.update(0), []);
        assert_eq!(t.update(200), [(313, true)]);
        assert_eq!(t.update(10), [(313, false)]);
    }
}
