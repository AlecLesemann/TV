//! HDMI-CEC through the kernel API (linux/cec.h). Remote keys from the TV arrive as an ordinary input device;
//! this module claims an address, switches the TV on and off, and notices when the TV goes to standby.

use std::fs::{File, OpenOptions};
use std::io;
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use tokio::io::unix::AsyncFd;
use tokio::io::Interest;
use tokio::sync::mpsc;

const G_PHYS_ADDR: u64 = 0x8002_6101;
const S_LOG_ADDRS: u64 = 0xc05c_6104;
const TRANSMIT: u64 = 0xc038_6105;
const RECEIVE: u64 = 0xc038_6106;
const S_MODE: u64 = 0x4004_6109;

const MODE_INITIATOR_FOLLOWER: u32 = 0x11;
const FL_ALLOW_UNREG_FALLBACK: u32 = 1;
const FL_ALLOW_RC_PASSTHRU: u32 = 2;

#[repr(C)]
#[derive(Default)]
struct LogAddrs {
    log_addr: [u8; 4],
    log_addr_mask: u16,
    cec_version: u8,
    num_log_addrs: u8,
    vendor_id: u32,
    flags: u32,
    osd_name: [u8; 15],
    primary_device_type: [u8; 4],
    log_addr_type: [u8; 4],
    all_device_types: [u8; 4],
    features: [[u8; 12]; 4],
}

#[repr(C)]
#[derive(Default)]
struct Msg {
    tx_ts: u64,
    rx_ts: u64,
    len: u32,
    timeout: u32,
    sequence: u32,
    flags: u32,
    msg: [u8; 16],
    reply: u8,
    rx_status: u8,
    tx_status: u8,
    counts: [u8; 4],
}

const _: () = assert!(std::mem::size_of::<LogAddrs>() == 92 && std::mem::size_of::<Msg>() == 56);

fn ioctl<T>(f: &File, req: u64, arg: &mut T) -> io::Result<()> {
    // SAFETY: every request constant encodes the size of the struct it is used with (checked above).
    if unsafe { libc::ioctl(f.as_raw_fd(), req as _, arg as *mut T) } < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

fn send(f: &File, bytes: &[u8]) -> io::Result<()> {
    let mut m = Msg { len: bytes.len() as u32, ..Default::default() };
    m.msg[..bytes.len()].copy_from_slice(bytes);
    ioctl(f, TRANSMIT, &mut m)
}

struct Adapter {
    path: PathBuf,
    file: Arc<File>,
    task: tokio::task::JoinHandle<()>,
}

#[derive(Clone)]
pub struct Cec {
    adapters: Arc<Mutex<Vec<Adapter>>>,
    standby: mpsc::UnboundedSender<()>,
}

impl Cec {
    pub fn new(standby: mpsc::UnboundedSender<()>) -> Self {
        Cec { adapters: Default::default(), standby }
    }

    pub fn available(&self) -> bool {
        !self.adapters.lock().unwrap().is_empty()
    }

    /// Claims every new /dev/cecN, or gives all of them up when disabled.
    pub fn refresh(&self, enabled: bool) {
        let mut list = self.adapters.lock().unwrap();
        list.retain(|a| {
            let keep = enabled && a.path.exists() && !a.task.is_finished();
            if !keep {
                a.task.abort();
                let _ = ioctl(&a.file, S_LOG_ADDRS, &mut LogAddrs::default());
            }
            keep
        });
        if !enabled {
            return;
        }
        for i in 0..8 {
            let path = PathBuf::from(format!("/dev/cec{i}"));
            if !path.exists() || list.iter().any(|a| a.path == path) {
                continue;
            }
            match self.claim(&path) {
                Ok(a) => list.push(a),
                Err(e) => eprintln!("{}: {e}", path.display()),
            }
        }
    }

    fn claim(&self, path: &PathBuf) -> io::Result<Adapter> {
        let file = Arc::new(OpenOptions::new().read(true).write(true).custom_flags(libc::O_NONBLOCK).open(path)?);
        ioctl(&file, S_MODE, &mut { MODE_INITIATOR_FOLLOWER })?;
        let _ = ioctl(&file, S_LOG_ADDRS, &mut LogAddrs::default());
        let mut la = LogAddrs {
            cec_version: 5, // 1.4
            num_log_addrs: 1,
            vendor_id: 0xffff_ffff,
            flags: FL_ALLOW_UNREG_FALLBACK | FL_ALLOW_RC_PASSTHRU,
            ..Default::default()
        };
        la.osd_name[..8].copy_from_slice(b"SmartTV\0");
        la.primary_device_type[0] = 4; // playback device
        la.log_addr_type[0] = 3;
        la.all_device_types[0] = 0x10;
        ioctl(&file, S_LOG_ADDRS, &mut la)?;
        // SAFETY: a File keeps its descriptor open and unchanged for as long as it lives.
        let afd = unsafe { AsyncFd::register_with_interest(file.try_clone()?, Interest::READABLE)? };
        let standby = self.standby.clone();
        let task = tokio::spawn(async move {
            loop {
                let Ok(mut g) = afd.readable().await else { return };
                let mut m = Msg::default();
                match ioctl(afd.get_ref(), RECEIVE, &mut m) {
                    // Standby, from the TV (address 0).
                    Ok(()) if m.len >= 2 && m.msg[1] == 0x36 && m.msg[0] >> 4 == 0 => {
                        let _ = standby.send(());
                    }
                    Ok(()) => {}
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => g.clear_ready(),
                    Err(_) => return,
                }
            }
        });
        Ok(Adapter { path: path.clone(), file, task })
    }

    pub fn tv_power(&self, on: bool) -> io::Result<()> {
        let list = self.adapters.lock().unwrap();
        let mut result = Err(io::Error::new(io::ErrorKind::NotFound, "no HDMI-CEC adapter"));
        for a in list.iter() {
            let mut phys = 0xffffu16;
            ioctl(&a.file, G_PHYS_ADDR, &mut phys)?;
            let mut la = LogAddrs::default();
            ioctl(&a.file, 0x805c_6103, &mut la)?;
            let me = la.log_addr[0];
            if phys == 0xffff || me > 15 {
                continue;
            }
            result = if on {
                let [hi, lo] = phys.to_be_bytes();
                send(&a.file, &[me << 4, 0x04]).and_then(|()| send(&a.file, &[me << 4 | 0xf, 0x82, hi, lo]))
            } else {
                send(&a.file, &[me << 4, 0x36])
            };
        }
        result
    }
}
