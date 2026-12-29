//! What this PC can decode smoothly, so that media servers convert the rest and the viewer is told in advance.
use serde::{Deserialize, Serialize};
use std::process::Stdio;

#[derive(Serialize, Deserialize, Default, Clone, Debug, PartialEq)]
pub struct Video { pub codec: String, pub width: i64, pub height: i64, pub fps: f64, pub bits: i64 }

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Caps {
    /// ffmpeg codec name and bit depth decoded by the graphics chip.
    pub hw: Vec<(String, i64)>,
    pub cores: usize,
}

const PROFILES: &[(&str, &str, i64)] = &[
    ("VAProfileH264High10", "h264", 10), ("VAProfileH264High", "h264", 8), ("VAProfileMPEG2Main", "mpeg2video", 8), ("VAProfileVC1Advanced", "vc1", 8),
    ("VAProfileHEVCMain10", "hevc", 10), ("VAProfileHEVCMain", "hevc", 8), ("VAProfileVP8Version0_3", "vp8", 8), ("VAProfileVP9Profile2", "vp9", 10),
    ("VAProfileVP9Profile0", "vp9", 8), ("VAProfileAV1Profile0", "av1", 10),
];

pub fn parse_vainfo(text: &str) -> Vec<(String, i64)> {
    let decodable: Vec<&str> = text.lines().filter(|l| l.contains("VAEntrypointVLD")).filter_map(|l| l.split(':').next()).map(str::trim).collect();
    PROFILES.iter().filter(|(p, ..)| decodable.contains(p)).map(|(_, c, b)| (c.to_string(), *b)).collect()
}

impl Caps {
    pub async fn detect() -> Self {
        let run = tokio::process::Command::new("vainfo").args(["--display", "drm"]).stdin(Stdio::null()).stderr(Stdio::null()).kill_on_drop(true).output();
        let text = match tokio::time::timeout(std::time::Duration::from_secs(5), run).await { Ok(Ok(o)) => String::from_utf8_lossy(&o.stdout).into_owned(), _ => String::new() };
        Self { hw: parse_vainfo(&text), cores: std::thread::available_parallelism().map_or(2, |n| n.get()) }
    }
    pub fn hardware(&self, v: &Video) -> bool {
        let bits = if v.bits == 0 { 8 } else { v.bits };
        self.hw.iter().any(|(c, b)| *c == v.codec && *b >= bits)
    }
    /// Megapixels per second that software decoding can be expected to sustain. An estimate for a 4th generation
    /// Core processor, on the careful side; the player measures dropped frames for the truth.
    fn software_budget(&self, codec: &str, bits: i64) -> f64 {
        let per_core = match codec { "h264" => 60.0, "hevc" => 40.0, "vp9" => 45.0, "av1" => 35.0, "mpeg2video" | "mpeg4" | "vp8" => 90.0, _ => 40.0 };
        per_core * self.cores as f64 * if bits > 8 { 0.7 } else { 1.0 }
    }
    pub fn smooth(&self, v: &Video) -> bool {
        if v.codec.is_empty() || self.hardware(v) { return true; }
        let fps = if v.fps > 0.0 { v.fps } else { 30.0 };
        (v.width * v.height) as f64 * fps / 1e6 <= self.software_budget(&v.codec, v.bits)
    }
    pub fn warning(&self, v: &Video) -> String {
        if self.smooth(v) { return String::new(); }
        let name = match v.codec.as_str() { "hevc" => "HEVC", "av1" => "AV1", "vp9" => "VP9", "h264" => "H.264", c => c };
        format!("This {} {name} video is probably too demanding for this TV and may not play smoothly.", if v.height >= 2000 || v.width >= 3800 { "4K".into() } else { format!("{}p", v.height) })
    }
    /// Codecs to accept at 1080p from a media server without conversion.
    pub fn direct_codecs(&self) -> Vec<&'static str> {
        [("h264", 8), ("hevc", 10), ("vp9", 8), ("av1", 10), ("mpeg2video", 8), ("vc1", 8), ("mpeg4", 8), ("vp8", 8)].into_iter()
            .filter(|(c, b)| self.smooth(&Video { codec: c.to_string(), width: 1920, height: 1080, fps: 30.0, bits: *b })).map(|(c, _)| c).collect()
    }
    pub fn max_height(&self) -> i64 { if self.smooth(&Video { codec: "hevc".into(), width: 3840, height: 2160, fps: 30.0, bits: 10 }) { 2160 } else { 1080 } }
}

#[cfg(test)]
mod tests {
    use super::*;
    const HASWELL: &str = "vainfo: Supported profile and entrypoints\n      VAProfileMPEG2Main              :\tVAEntrypointVLD\n      VAProfileH264High               :\tVAEntrypointVLD\n      VAProfileH264High               :\tVAEntrypointEncSlice\n      VAProfileVC1Advanced            :\tVAEntrypointVLD\n      VAProfileJPEGBaseline           :\tVAEntrypointVLD\n";
    #[test]
    fn haswell() {
        let c = Caps { hw: parse_vainfo(HASWELL), cores: 4 };
        assert_eq!(c.hw.len(), 3);
        let v = |codec: &str, w, h, fps, bits| Video { codec: codec.into(), width: w, height: h, fps, bits };
        assert!(c.hardware(&v("h264", 1920, 1080, 24.0, 8)) && !c.hardware(&v("h264", 1920, 1080, 24.0, 10)));
        assert!(c.smooth(&v("h264", 3840, 2160, 60.0, 8)));
        assert!(c.smooth(&v("hevc", 1920, 1080, 24.0, 10)));
        assert!(!c.smooth(&v("hevc", 3840, 2160, 24.0, 10)));
        assert!(c.warning(&v("hevc", 3840, 1600, 24.0, 10)).contains("4K HEVC"));
        assert!(c.direct_codecs().contains(&"h264"));
        assert_eq!(c.max_height(), 1080);
    }
}
