//! Finds servers on the local network, so that nobody has to type an address with a remote.
use serde::Serialize;
use std::{collections::BTreeMap, net::{Ipv4Addr, SocketAddr}, time::Duration};
use tokio::{net::UdpSocket, time::{timeout_at, Instant}};

#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Found { pub kind: String, pub name: String, pub address: String }

const WAIT: Duration = Duration::from_millis(2500);

pub async fn discover(kind: &str, http: &reqwest::Client) -> Vec<Found> {
    let r = match kind {
        "jellyfin" => jellyfin().await,
        "plex" => plex().await,
        "dlna" => dlna(http).await,
        "smb" => mdns("_smb._tcp.local").await,
        "nfs" => mdns("_nfs._tcp.local").await,
        _ => Ok(vec![]),
    };
    r.unwrap_or_else(|e| { eprintln!("discover {kind}: {e}"); vec![] })
}

/// Sends one question and collects every answer until the time is up.
async fn ask(msg: &[u8], to: &[&str], port: u16) -> std::io::Result<Vec<(Vec<u8>, SocketAddr)>> {
    let s = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).await?;
    s.set_broadcast(true)?;
    let mut err = None;
    let mut sent = false;
    // Twice, because UDP may lose one.
    for _ in 0..2 { for t in to { match s.send_to(msg, (*t, port)).await { Ok(_) => sent = true, Err(e) => err = Some(e) } } }
    if let (false, Some(e)) = (sent, err) { return Err(e); }
    let (end, mut out, mut buf) = (Instant::now() + WAIT, vec![], vec![0u8; 9000]);
    while let Ok(r) = timeout_at(end, s.recv_from(&mut buf)).await {
        let (n, from) = r?;
        out.push((buf[..n].to_vec(), from));
        if out.len() > 200 { break; }
    }
    Ok(out)
}
fn unique(v: impl IntoIterator<Item = Found>) -> Vec<Found> { v.into_iter().map(|f| (f.address.clone(), f)).collect::<BTreeMap<_, _>>().into_values().collect() }

async fn jellyfin() -> std::io::Result<Vec<Found>> {
    Ok(unique(ask(b"Who is JellyfinServer?", &["255.255.255.255", "127.0.0.1"], 7359).await?.iter().filter_map(|(b, _)| {
        let j: serde_json::Value = serde_json::from_slice(b).ok()?;
        Some(Found { kind: "jellyfin".into(), name: j["Name"].as_str()?.into(), address: j["Address"].as_str()?.trim_end_matches('/').into() })
    })))
}

fn header<'a>(text: &'a str, name: &str) -> Option<&'a str> { text.lines().filter_map(|l| l.split_once(':')).find(|(k, _)| k.trim().eq_ignore_ascii_case(name)).map(|(_, v)| v.trim()) }

/// Plex "GDM".
async fn plex() -> std::io::Result<Vec<Found>> {
    Ok(unique(ask(b"M-SEARCH * HTTP/1.1\r\n\r\n", &["239.0.0.250", "255.255.255.255", "127.0.0.1"], 32414).await?.iter().filter_map(|(b, from)| {
        let t = String::from_utf8_lossy(b);
        Some(Found { kind: "plex".into(), name: header(&t, "Name")?.into(), address: format!("http://{}:{}", from.ip(), header(&t, "Port").unwrap_or("32400")) })
    })))
}

async fn dlna(http: &reqwest::Client) -> std::io::Result<Vec<Found>> {
    let q = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: urn:schemas-upnp-org:device:MediaServer:1\r\n\r\n";
    let mut urls: Vec<String> = ask(q.as_bytes(), &["239.255.255.250"], 1900).await?.iter().filter_map(|(b, _)| header(&String::from_utf8_lossy(b), "location").map(String::from)).collect();
    urls.sort(); urls.dedup();
    let named = urls.into_iter().map(|u| async move { crate::remote::dlna::describe(http, &u).await.ok().map(|d| Found { kind: "dlna".into(), name: d.name, address: u }) });
    Ok(futures_util::future::join_all(named).await.into_iter().flatten().collect())
}

// ---- multicast DNS, just enough to list the instances of one service ----

fn question(name: &str) -> Vec<u8> {
    let mut m = vec![0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for l in name.split('.') { m.push(l.len() as u8); m.extend(l.as_bytes()); }
    m.extend([0, 0, 12, 0x80, 1]); // PTR, answer by unicast
    m
}
/// Reads a name and returns its labels and the offset behind it.
fn dns_name(m: &[u8], mut i: usize) -> Option<(Vec<String>, usize)> {
    let (mut out, mut end, mut jumps) = (vec![], None, 0);
    loop {
        let n = *m.get(i)? as usize;
        if n == 0 { return Some((out, end.unwrap_or(i + 1))); }
        if n & 0xc0 == 0xc0 {
            end.get_or_insert(i + 2);
            i = (n & 0x3f) << 8 | *m.get(i + 1)? as usize;
            jumps += 1;
            if jumps > 20 { return None; }
        } else { out.push(String::from_utf8_lossy(m.get(i + 1..i + 1 + n)?).into_owned()); i += n + 1; }
    }
}
fn instances(m: &[u8], service: &str) -> Option<Vec<String>> {
    let count = |i: usize| Some(u16::from_be_bytes([*m.get(i)?, *m.get(i + 1)?]) as usize);
    let (qs, rs) = (count(4)?, count(6)? + count(8)? + count(10)?);
    let (mut i, mut out) = (12, vec![]);
    for _ in 0..qs { i = dns_name(m, i)?.1 + 4; }
    for _ in 0..rs {
        let (name, at) = dns_name(m, i)?;
        let (kind, len) = (count(at)?, count(at + 8)?);
        if kind == 12 && name.join(".").eq_ignore_ascii_case(service) { if let Some((l, _)) = dns_name(m, at + 10) { out.extend(l.first().cloned()); } }
        i = at + 10 + len;
    }
    Some(out)
}
async fn mdns(service: &str) -> std::io::Result<Vec<Found>> {
    let kind = service[1..].split('.').next().unwrap_or("");
    Ok(unique(ask(&question(service), &["224.0.0.251"], 5353).await?.iter().flat_map(|(b, from)| {
        instances(b, service).unwrap_or_default().into_iter().map(|name| Found { kind: kind.into(), name, address: from.ip().to_string() }).collect::<Vec<_>>()
    })))
}

/// Shared folders of a Windows or Samba server.
pub async fn shares(host: &str, user: &str, password: &str) -> common::Result<Vec<String>> {
    if host.starts_with('-') || !host.chars().all(|c| c.is_ascii_alphanumeric() || ".-:_".contains(c)) { return Err(common::Error::InvalidArgument("host".into())); }
    let mut c = tokio::process::Command::new("smbclient");
    c.args(["-g", "-L", &format!("//{host}")]).stdin(std::process::Stdio::null()).kill_on_drop(true);
    // Through the environment: arguments are visible to other processes.
    if user.is_empty() { c.arg("-N"); } else { c.env("USER", user).env("PASSWD", password); }
    let o = tokio::time::timeout(Duration::from_secs(15), c.output()).await.map_err(|_| common::Error::Failed("The server did not answer.".into()))?.map_err(common::failed)?;
    let t = String::from_utf8_lossy(&o.stdout) + String::from_utf8_lossy(&o.stderr);
    if ["LOGON_FAILURE", "ACCESS_DENIED", "ACCOUNT_"].iter().any(|e| t.contains(e)) { return Err(common::Error::Denied("The user name or password was not accepted.".into())); }
    if !o.status.success() { return Err(common::Error::Failed("The server could not be reached.".into())); }
    Ok(t.lines().filter_map(|l| l.strip_prefix("Disk|")).filter_map(|l| l.split('|').next()).filter(|n| !n.ends_with('$')).map(String::from).collect())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn dns_answer_with_compression() {
        let mut m = question("_smb._tcp.local");
        m[7] = 1; // one answer
        m.extend([0xc0, 12, 0, 12, 0, 1, 0, 0, 0, 9, 0, 6, 3, b'N', b'A', b'S', 0xc0, 12]);
        assert_eq!(instances(&m, "_smb._tcp.local").unwrap(), ["NAS"]);
        for n in 0..m.len() { let _ = instances(&m[..n], "_smb._tcp.local"); }
        // A name that points at itself.
        assert!(dns_name(&[0xc0, 0], 0).is_none());
    }
}
