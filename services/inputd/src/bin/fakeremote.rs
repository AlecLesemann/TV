//! Test tool: creates a virtual input device and presses keys on it, as a real remote would.

use evdev::{uinput::VirtualDevice, AbsInfo, AbsoluteAxisCode, AttributeSet, BusType, EventType, InputEvent, InputId, KeyCode, UinputAbsSetup};
use std::{io::BufRead, thread::sleep, time::Duration};

const USAGE: &str = "usage: tvos-fakeremote [--gamepad | --keyboard] [--name NAME] [--gap MS] [--settle MS] KEY...
KEY is up down left right ok back menu home search play stop ff rew next prev volup voldown mute power, a gamepad
button (a b x y lb rb start select guide), a letter or digit, or a raw evdev code. KEY:MS holds it for MS milliseconds,
wait:MS pauses, and stick-left/right/up/down push the gamepad's stick. With '-', keys are read from standard input.";

fn code(k: &str) -> Option<u16> {
    Some(match k {
        "up" => 103,
        "down" => 108,
        "left" => 105,
        "right" => 106,
        "ok" => 353, // KEY_SELECT: what remotes send, so this also proves the translation
        "back" => 158,
        "menu" => 139,
        "home" => 172,
        "search" => 217,
        "play" => 164,
        "stop" => 128,
        "ff" => 208,
        "rew" => 168,
        "next" => 163,
        "prev" => 165,
        "volup" => 115,
        "voldown" => 114,
        "mute" => 113,
        "power" => 116,
        "a" => 304,
        "b" => 305,
        "x" => 307,
        "y" => 308,
        "lb" => 310,
        "rb" => 311,
        "select" => 314,
        "start" => 315,
        "guide" => 316,
        "enter" => 28,
        "esc" => 1,
        "super" => 125,
        _ => return k.parse().ok(),
    })
}

/// Keyboard letters and digits, which would clash with gamepad names.
fn letter(k: &str) -> Option<u16> {
    let c = k.chars().next().filter(|_| k.len() == 1)?;
    for (row, first) in [("1234567890", 2), ("qwertyuiop", 16), ("asdfghjkl", 30), ("zxcvbnm", 44)] {
        if let Some(i) = row.find(c) {
            return Some(first + i as u16);
        }
    }
    None
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let (mut gamepad, mut keyboard, mut gap, mut settle, mut name) = (false, false, 150, 1500, None);
    let mut words = vec![];
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--gamepad" => gamepad = true,
            "--keyboard" => keyboard = true,
            "--name" => name = args.next(),
            "--gap" => gap = args.next().ok_or(USAGE)?.parse()?,
            "--settle" => settle = args.next().ok_or(USAGE)?.parse()?,
            "-h" | "--help" => return Err(USAGE.into()),
            _ => words.push(a),
        }
    }
    if words.is_empty() {
        return Err(USAGE.into());
    }
    let default = if gamepad { "Test Gamepad" } else if keyboard { "Test Keyboard" } else { "Test Remote" };
    let keys: AttributeSet<KeyCode> = if gamepad {
        (304..=318).map(KeyCode).collect()
    } else if keyboard {
        (1..=127).map(KeyCode).collect()
    } else {
        // No letters, or it would count as a keyboard.
        (1..=15).chain([28, 57]).chain(96..=248).chain(352..=440).chain(512..=522).chain(580..=590).map(KeyCode).collect()
    };
    let mut b = VirtualDevice::builder()?
        .name(name.as_deref().unwrap_or(default))
        .input_id(InputId::new(BusType::BUS_USB, 0x1209, if gamepad { 2 } else if keyboard { 3 } else { 1 }, 1))
        .with_keys(&keys)?;
    if gamepad {
        for axis in [AbsoluteAxisCode::ABS_X, AbsoluteAxisCode::ABS_Y] {
            b = b.with_absolute_axis(&UinputAbsSetup::new(axis, AbsInfo::new(0, -32768, 32767, 16, 128, 0)))?;
        }
        for axis in [AbsoluteAxisCode::ABS_HAT0X, AbsoluteAxisCode::ABS_HAT0Y] {
            b = b.with_absolute_axis(&UinputAbsSetup::new(axis, AbsInfo::new(0, -1, 1, 0, 0, 0)))?;
        }
    }
    let mut dev = b.build()?;
    // Time for the input service or the compositor to open the device.
    sleep(Duration::from_millis(settle));

    let mut press = |word: &str| -> Result<(), Box<dyn std::error::Error>> {
        let (k, ms) = match word.split_once(':') {
            Some((k, ms)) => (k, ms.parse()?),
            None => (word, 60),
        };
        let hold = Duration::from_millis(ms);
        if k == "wait" {
            sleep(hold);
            return Ok(());
        }
        let axis = match k {
            "stick-left" => Some((0, -32768)),
            "stick-right" => Some((0, 32767)),
            "stick-up" => Some((1, -32768)),
            "stick-down" => Some((1, 32767)),
            // On a gamepad the arrows are the D-pad.
            "left" if gamepad => Some((16, -1)),
            "right" if gamepad => Some((16, 1)),
            "up" if gamepad => Some((17, -1)),
            "down" if gamepad => Some((17, 1)),
            _ => None,
        };
        let (kind, code, on) = match axis {
            Some((c, v)) => (EventType::ABSOLUTE.0, c, v),
            None => {
                let c = if gamepad { None } else { letter(k) }.or_else(|| code(k)).ok_or_else(|| format!("unknown key {k}"))?;
                (EventType::KEY.0, c, 1)
            }
        };
        dev.emit(&[InputEvent::new(kind, code, on)])?;
        sleep(hold);
        dev.emit(&[InputEvent::new(kind, code, 0)])?;
        sleep(Duration::from_millis(gap));
        Ok(())
    };
    for w in &words {
        if w == "-" {
            for line in std::io::stdin().lock().lines() {
                for w in line?.split_whitespace() {
                    press(w)?;
                }
            }
        } else {
            press(w)?;
        }
    }
    Ok(())
}
