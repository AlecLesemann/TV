//! Minimal client for the sway IPC protocol.
use serde_json::Value;
use std::io;
use std::path::PathBuf;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::UnixStream;

pub const RUN_COMMAND: u32 = 0;
pub const SUBSCRIBE: u32 = 2;
pub const GET_OUTPUTS: u32 = 3;

pub struct Sway(UnixStream);

fn socket() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("SWAYSOCK").map(PathBuf::from).filter(|p| p.exists()) {
        return Some(p);
    }
    // sway may have restarted since we were started, with another socket name.
    let dir = std::env::var_os("XDG_RUNTIME_DIR")?;
    let mut found: Vec<_> = std::fs::read_dir(dir)
        .ok()?
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with("sway-ipc."))
        .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
        .collect();
    found.sort();
    found.pop().map(|(_, p)| p)
}

impl Sway {
    pub async fn connect() -> io::Result<Self> {
        let p = socket().ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "sway is not running"))?;
        Ok(Sway(UnixStream::connect(p).await?))
    }

    pub async fn request(&mut self, kind: u32, payload: &str) -> io::Result<Value> {
        let mut m = b"i3-ipc".to_vec();
        m.extend((payload.len() as u32).to_ne_bytes());
        m.extend(kind.to_ne_bytes());
        m.extend(payload.as_bytes());
        self.0.write_all(&m).await?;
        self.read().await
    }

    /// The next reply or, after SUBSCRIBE, the next event.
    pub async fn read(&mut self) -> io::Result<Value> {
        let mut head = [0u8; 14];
        self.0.read_exact(&mut head).await?;
        let len = u32::from_ne_bytes(head[6..10].try_into().unwrap()) as usize;
        let mut body = vec![0; len];
        self.0.read_exact(&mut body).await?;
        serde_json::from_slice(&body).map_err(io::Error::other)
    }
}

pub async fn command(cmd: &str) -> common::Result<()> {
    let r = Sway::connect().await.map_err(common::failed)?.request(RUN_COMMAND, cmd).await.map_err(common::failed)?;
    match r.as_array().into_iter().flatten().find(|x| x["success"] == false) {
        Some(bad) => Err(common::Error::Failed(bad["error"].as_str().unwrap_or("sway refused").into())),
        None => Ok(()),
    }
}
