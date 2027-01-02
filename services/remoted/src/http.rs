//! As much of HTTP/1.1 as the phone's page needs, with a limit on everything a stranger can make the TV hold.
use serde_json::Value;
use std::net::{IpAddr, SocketAddr};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::time::timeout;

const MAX_HEAD: usize = 8 * 1024;
const MAX_BODY: usize = 64 * 1024; // a piece of a photo
/// For a whole request, and for a phone that says nothing.
const REQUEST_TIME: Duration = Duration::from_secs(10);
const QUIET_TIME: Duration = Duration::from_secs(90);

const PAGE: &str = include_str!("../web/index.html");
const STYLE: &str = include_str!("../web/style.css");
const CRYPTO: &str = include_str!("../web/crypto.js");
const SCRIPT: &str = include_str!("../web/remote.js");

pub struct Request {
    pub method: String,
    pub path: String,
    pub body: Vec<u8>,
    close: bool,
}

/// The home network only, whatever the router forwards.
pub fn is_local(a: IpAddr) -> bool {
    matches!(a, IpAddr::V4(a) if a.is_private() || a.is_loopback() || a.is_link_local())
}

/// Checks a request's head. `Host` has to be an address: a name could belong to a website that had itself pointed at the TV.
fn parse(head: &str) -> Result<(Request, usize), u16> {
    let mut lines = head.split("\r\n");
    let mut first = lines.next().unwrap_or("").split(' ');
    let (Some(method), Some(path), Some("HTTP/1.1"), None) = (first.next(), first.next(), first.next(), first.next()) else { return Err(400) };
    let (mut host, mut length, mut json, mut origin, mut close) = (None, None, false, None, false);
    for l in lines.filter(|l| !l.is_empty()) {
        let (k, v) = l.split_once(':').ok_or(400u16)?;
        let v = v.trim();
        match k.to_ascii_lowercase().as_str() {
            "host" if host.is_some() => return Err(400),
            "host" => host = Some(v.to_string()),
            "content-length" if length.is_some() => return Err(400),
            "content-length" => length = Some(v.parse::<usize>().map_err(|_| 400u16)?),
            "transfer-encoding" => return Err(501),
            "content-type" => json = v.starts_with("application/json"),
            "origin" => origin = Some(v.to_string()),
            "connection" => close = v.eq_ignore_ascii_case("close"),
            _ => {}
        }
    }
    let host = host.ok_or(400u16)?;
    if host.parse::<SocketAddr>().is_err() && host.parse::<IpAddr>().is_err() {
        return Err(421);
    }
    let length = length.unwrap_or(0);
    if length > MAX_BODY {
        return Err(413);
    }
    if method == "POST" && (!json || origin.is_some_and(|o| o != format!("http://{host}"))) {
        return Err(403);
    }
    Ok((Request { method: method.into(), path: path.into(), body: vec![], close }, length))
}

pub struct Client {
    stream: TcpStream,
    buffer: Vec<u8>,
}

impl Client {
    pub fn new(stream: TcpStream) -> Self {
        let _ = stream.set_nodelay(true);
        Client { stream, buffer: vec![] }
    }

    async fn more(&mut self) -> Option<()> {
        let mut b = [0; 2048];
        let n = self.stream.read(&mut b).await.ok().filter(|n| *n > 0)?;
        self.buffer.extend_from_slice(&b[..n]);
        Some(())
    }

    async fn request(&mut self) -> Option<Result<Request, u16>> {
        let end = loop {
            if let Some(i) = self.buffer.windows(4).position(|w| w == b"\r\n\r\n") {
                break i;
            }
            if self.buffer.len() > MAX_HEAD {
                return Some(Err(431));
            }
            self.more().await?;
        };
        let head = std::str::from_utf8(&self.buffer[..end]).map_err(|_| 400u16).and_then(parse);
        let (mut r, length) = match head {
            Ok(x) => x,
            Err(e) => return Some(Err(e)),
        };
        while self.buffer.len() < end + 4 + length {
            self.more().await?;
        }
        r.body = self.buffer[end + 4..end + 4 + length].to_vec();
        self.buffer.drain(..end + 4 + length);
        Some(Ok(r))
    }

    async fn send(&mut self, status: u16, kind: &str, body: &str) -> Option<()> {
        let head = format!(
            "HTTP/1.1 {status} {}\r\nContent-Type: {kind}; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\n\
             Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\n\
             X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n\r\n",
            if status == 200 { "OK" } else { "Error" },
            body.len()
        );
        timeout(REQUEST_TIME, self.stream.write_all((head + body).as_bytes())).await.ok()?.ok()
    }

    /// Answers requests until either side has had enough. `f` handles the POSTs.
    pub async fn serve<F: std::future::Future<Output = (u16, Value)>>(mut self, mut f: impl FnMut(String, Value) -> F) -> Option<()> {
        loop {
            if self.buffer.is_empty() {
                timeout(QUIET_TIME, self.more()).await.ok()??;
            }
            let r = match timeout(REQUEST_TIME, self.request()).await.ok()?? {
                Ok(r) => r,
                Err(status) => return self.send(status, "text/plain", "").await,
            };
            match (r.method.as_str(), r.path.as_str()) {
                ("GET", "/") => self.send(200, "text/html", PAGE).await?,
                ("GET", "/style.css") => self.send(200, "text/css", STYLE).await?,
                ("GET", "/crypto.js") => self.send(200, "text/javascript", CRYPTO).await?,
                ("GET", "/remote.js") => self.send(200, "text/javascript", SCRIPT).await?,
                ("POST", path) => {
                    let v = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
                    let (status, answer) = f(path.to_string(), v).await;
                    self.send(status, "application/json", &answer.to_string()).await?;
                }
                _ => self.send(404, "text/plain", "").await?,
            }
            if r.close {
                return None;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn heads() {
        let p = |s: &str| parse(s).map(|(r, n)| (r.path, n));
        assert_eq!(p("GET / HTTP/1.1\r\nHost: 192.168.1.5:8790"), Ok(("/".into(), 0)));
        assert_eq!(p("GET / HTTP/1.1\r\nHost: evil.example"), Err(421));
        assert_eq!(p("GET / HTTP/1.1"), Err(400));
        let post = "POST /do HTTP/1.1\r\nHost: 10.0.0.2:8790\r\nContent-Length: 2\r\n";
        assert_eq!(p(&format!("{post}Content-Type: text/plain")), Err(403));
        assert_eq!(p(&format!("{post}Content-Type: application/json\r\nOrigin: http://evil.example")), Err(403));
        assert_eq!(p(&format!("{post}Content-Type: application/json\r\nOrigin: http://10.0.0.2:8790")), Ok(("/do".into(), 2)));
        assert_eq!(p(&format!("{post}Content-Length: 3")), Err(400));
        assert_eq!(p(&format!("{post}Transfer-Encoding: chunked")), Err(501));
        assert!(is_local("192.168.1.2".parse().unwrap()) && !is_local("8.8.8.8".parse().unwrap()));
    }
}
