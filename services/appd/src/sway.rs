//! The part of sway's IPC protocol that appd needs.
use anyhow::{bail, ensure, Context, Result};
use serde_json::Value;
use std::path::PathBuf;
use tokio::{io::{AsyncReadExt, AsyncWriteExt}, net::UnixStream};

const MAGIC: &[u8] = b"i3-ipc";
const RUN_COMMAND: u32 = 0;
const GET_WORKSPACES: u32 = 1;
const SUBSCRIBE: u32 = 2;
const GET_TREE: u32 = 4;

pub fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR").map(Into::into).unwrap_or_else(|| "/run/user/1000".into())
}

/// Newest file in the runtime directory that matches; used when the variable was not passed to us.
fn newest(matches: impl Fn(&str) -> bool) -> Option<PathBuf> {
    std::fs::read_dir(runtime_dir()).ok()?.flatten()
        .filter(|e| matches(&e.file_name().to_string_lossy()))
        .max_by_key(|e| e.metadata().and_then(|m| m.modified()).ok())
        .map(|e| e.path())
}

fn socket() -> Result<PathBuf> {
    std::env::var_os("SWAYSOCK").map(PathBuf::from).filter(|p| p.exists())
        .or_else(|| newest(|n| n.starts_with("sway-ipc.") && n.ends_with(".sock")))
        .context("sway is not running")
}

pub fn wayland_socket() -> Result<PathBuf> {
    std::env::var_os("WAYLAND_DISPLAY").map(|d| runtime_dir().join(d)).filter(|p| p.exists())
        .or_else(|| newest(|n| n.starts_with("wayland-") && !n.contains('.')))
        .context("no Wayland display")
}

/// Xwayland's display. sway listens on it from the start and runs Xwayland when the first app connects.
pub fn x11_display() -> Option<String> {
    std::env::var("DISPLAY").ok().filter(|d| !d.is_empty()).or_else(|| {
        std::fs::read_dir("/tmp/.X11-unix").ok()?.flatten()
            .filter_map(|e| e.file_name().to_str()?.strip_prefix('X')?.parse::<u32>().ok()).min().map(|n| format!(":{n}"))
    })
}

pub struct Ipc(UnixStream);

impl Ipc {
    pub async fn connect() -> Result<Self> { Ok(Self(UnixStream::connect(socket()?).await?)) }

    async fn send(&mut self, kind: u32, payload: &str) -> Result<()> {
        let mut m = MAGIC.to_vec();
        m.extend((payload.len() as u32).to_ne_bytes());
        m.extend(kind.to_ne_bytes());
        m.extend(payload.as_bytes());
        Ok(self.0.write_all(&m).await?)
    }

    /// Next message: (type, body). Events have the top bit of the type set.
    pub async fn receive(&mut self) -> Result<(u32, Value)> {
        let mut head = [0u8; 14];
        self.0.read_exact(&mut head).await?;
        ensure!(&head[..6] == MAGIC, "not sway's protocol");
        let len = u32::from_ne_bytes(head[6..10].try_into()?);
        let kind = u32::from_ne_bytes(head[10..14].try_into()?);
        let mut body = vec![0; len as usize];
        self.0.read_exact(&mut body).await?;
        Ok((kind, serde_json::from_slice(&body)?))
    }

    async fn request(&mut self, kind: u32, payload: &str) -> Result<Value> {
        self.send(kind, payload).await?;
        Ok(self.receive().await?.1)
    }

    pub async fn subscribe(&mut self) -> Result<()> {
        let r = self.request(SUBSCRIBE, r#"["window","workspace"]"#).await?;
        ensure!(r["success"] == true, "sway refused the subscription");
        Ok(())
    }
}

pub async fn command(cmd: &str) -> Result<()> {
    let r = Ipc::connect().await?.request(RUN_COMMAND, cmd).await?;
    if let Some(e) = r.as_array().into_iter().flatten().find(|r| r["success"] != true) { bail!("{cmd}: {}", e["error"]); }
    Ok(())
}

pub async fn focused_workspace() -> Result<String> {
    let w = Ipc::connect().await?.request(GET_WORKSPACES, "").await?;
    Ok(w.as_array().into_iter().flatten().find(|w| w["focused"] == true).and_then(|w| w["name"].as_str()).unwrap_or("home").into())
}

/// (container id, pid) of every window.
pub async fn windows() -> Result<Vec<(i64, u32)>> {
    fn walk(n: &Value, out: &mut Vec<(i64, u32)>) {
        if let (Some(id), Some(pid)) = (n["id"].as_i64(), n["pid"].as_u64()) { out.push((id, pid as u32)); }
        for key in ["nodes", "floating_nodes"] {
            for c in n[key].as_array().into_iter().flatten() { walk(c, out); }
        }
    }
    let tree = Ipc::connect().await?.request(GET_TREE, "").await?;
    let mut out = vec![];
    walk(&tree, &mut out);
    Ok(out)
}
