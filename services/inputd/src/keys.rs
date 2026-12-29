//! Canonical keys (docs/ARCHITECTURE.md section 7) and default maps from raw evdev codes.

/// Raw codes at or above this are infrared scancodes that the kernel has no key for.
pub const SCANCODE_FLAG: u32 = 0x4000_0000;

pub fn scancode_raw(scancode: u32) -> u32 {
    SCANCODE_FLAG | (scancode & 0x3fff_ffff)
}

pub const KEY_ESC: u16 = 1;
pub const OK: u16 = 28;
pub const BACK: u16 = 158;
pub const MENU: u16 = 127;
pub const HOME: u16 = 172;
pub const QUICK_SETTINGS: u16 = 148;

const NAMES: &[(&str, u16)] = &[
    ("up", 103),
    ("down", 108),
    ("left", 105),
    ("right", 106),
    ("ok", OK),
    ("back", BACK),
    ("menu", MENU),
    ("play_pause", 164),
    ("stop", 166),
    ("fast_forward", 208),
    ("rewind", 168),
    ("next", 163),
    ("previous", 165),
    ("home", HOME),
    ("quick_settings", QUICK_SETTINGS),
    ("search", 217),
    ("volume_up", 115),
    ("volume_down", 114),
    ("mute", 113),
    ("power", 116),
    ("page_up", 104),
    ("page_down", 109),
    ("none", 0),
];

/// Code for a canonical key name; `none` is 0 and makes the button do nothing.
pub fn by_name(name: &str) -> Option<u16> {
    NAMES.iter().find(|(n, _)| *n == name).map(|(_, c)| *c)
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Remote,
    Infrared,
    Gamepad,
    Cec,
    Keyboard,
    Mouse,
}

impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Kind::Remote => "remote",
            Kind::Infrared => "infrared",
            Kind::Gamepad => "gamepad",
            Kind::Cec => "cec",
            Kind::Keyboard => "keyboard",
            Kind::Mouse => "mouse",
        }
    }
}

/// What a raw code means before user mappings. `None` drops the key.
pub fn default_key(kind: Kind, raw: u32) -> Option<u16> {
    if kind == Kind::Gamepad {
        return Some(match raw {
            544 => 103,
            545 => 108,
            546 => 105,
            547 => 106,
            304 => OK,
            305 => BACK,
            307 => 164,          // X / square
            308 => 217,          // Y / triangle
            310 => 168,          // left bumper
            311 => 208,          // right bumper
            312 => 114,          // left trigger
            313 => 115,          // right trigger
            314 => QUICK_SETTINGS,
            315 => MENU,
            316 => HOME,
            // Remotes that pose as gamepads also have ordinary keys.
            1..=247 => return default_key(Kind::Remote, raw),
            _ => return None,
        });
    }
    // Typing keys keep their meaning on a keyboard.
    if kind == Kind::Keyboard && matches!(raw, 1 | 96 | 102) {
        return Some(raw as u16);
    }
    Some(match raw {
        352 | 353 | 96 => OK,                          // OK, SELECT, KPENTER
        174 | 223 | 1 => BACK,                         // EXIT, CANCEL, ESC
        102 => HOME,                                   // KEY_HOME
        139 | 357 | 358 | 438 => MENU,                 // MENU, OPTION, INFO, CONTEXT_MENU
        141 | 171 => QUICK_SETTINGS,                   // SETUP, CONFIG
        582 | 583 => 217,                              // VOICECOMMAND, ASSISTANT
        142 | 356 => 116,                              // SLEEP, POWER2
        207 | 119 | 200 | 201 => 164,                  // PLAY, PAUSE, PLAYCD, PAUSECD
        128 => 166,                                    // STOP
        402 => 104,                                    // CHANNELUP
        403 => 109,                                    // CHANNELDOWN
        512 => 11,                                     // NUMERIC_0
        513..=521 => (raw - 513 + 2) as u16,           // NUMERIC_1..9
        1..=247 => raw as u16,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_canonical_code_is_visible_to_xkb() {
        assert!(NAMES.iter().all(|(_, c)| *c < 248));
    }

    #[test]
    fn remote_defaults() {
        assert_eq!(default_key(Kind::Remote, 353), Some(OK));
        assert_eq!(default_key(Kind::Remote, 512), Some(11));
        assert_eq!(default_key(Kind::Remote, 513), Some(2));
        assert_eq!(default_key(Kind::Remote, 521), Some(10));
        assert_eq!(default_key(Kind::Remote, 700), None);
        assert_eq!(default_key(Kind::Remote, 102), Some(HOME));
        assert_eq!(default_key(Kind::Keyboard, 102), Some(102));
        assert_eq!(default_key(Kind::Gamepad, 304), Some(OK));
        assert_eq!(default_key(Kind::Gamepad, 158), Some(BACK));
    }
}
