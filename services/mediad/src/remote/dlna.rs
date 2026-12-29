//! DLNA/UPnP media servers: the ContentDirectory service.
use super::{text, Client, Playback};
use crate::{caps::Caps, db::{Item, Page}};
use anyhow::{bail, Context, Result};
use reqwest::Url;
use roxmltree::{Document, Node};
use serde_json::Value;

const CD: &str = "urn:schemas-upnp-org:service:ContentDirectory:";
pub struct Description { pub name: String, control: Url, service: String }
pub struct Dlna { c: Client, d: Description }

fn child<'a>(n: Node<'a, '_>, name: &str) -> &'a str { n.children().find(|c| c.tag_name().name() == name).and_then(|c| c.text()).unwrap_or("").trim() }

fn parse_description(xml: &str, location: &Url) -> Result<Description> {
    let doc = Document::parse(xml)?;
    let s = doc.descendants().find(|n| n.tag_name().name() == "service" && child(*n, "serviceType").starts_with(CD)).context("not a media server")?;
    let b = doc.descendants().find(|n| n.tag_name().name() == "URLBase").and_then(|n| n.text()).and_then(|u| Url::parse(u.trim()).ok()).unwrap_or_else(|| location.clone());
    let name = doc.descendants().find(|n| n.tag_name().name() == "friendlyName").and_then(|n| n.text()).unwrap_or("Media server").trim().to_string();
    Ok(Description { name, control: b.join(child(s, "controlURL"))?, service: child(s, "serviceType").into() })
}
pub async fn describe(http: &reqwest::Client, location: &str) -> Result<Description> {
    let u = Url::parse(location)?;
    let xml = http.get(u.clone()).timeout(std::time::Duration::from_secs(5)).send().await?.error_for_status()?.text().await?;
    parse_description(&xml, &u)
}

fn escape(s: &str) -> String { s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;") }
/// "0:01:02.500"
fn duration(s: &str) -> i64 { let mut t = 0.0; for p in s.split(':') { t = t * 60.0 + p.parse::<f64>().unwrap_or(0.0); } (t * 1000.0) as i64 }

struct Entry { item: Item, url: String }
fn didl(xml: &str) -> Result<Vec<Entry>> {
    let doc = Document::parse(xml)?;
    Ok(doc.root_element().children().filter(|n| matches!(n.tag_name().name(), "container" | "item")).map(|n| {
        let class = child(n, "class");
        let res: Vec<Node> = n.children().filter(|c| c.tag_name().name() == "res").collect();
        // The original comes first; converted versions are marked CI=1.
        let best = res.iter().find(|r| !r.attribute("protocolInfo").unwrap_or("").contains("DLNA.ORG_CI=1")).or(res.first());
        let kind = if n.tag_name().name() == "container" { if class.contains("musicAlbum") { "album" } else { "folder" } }
            else if class.contains("audioItem") { "track" } else if class.contains("imageItem") { "photo" } else if class.contains("movie") { "movie" } else { "video" };
        let (artist, album) = (child(n, "artist"), child(n, "album"));
        Entry {
            url: best.and_then(|r| r.text()).unwrap_or("").trim().into(),
            item: Item {
                id: n.attribute("id").unwrap_or("").into(), parent: n.attribute("parentID").filter(|p| !matches!(*p, "0" | "-1")).unwrap_or("").into(), kind: kind.into(), title: child(n, "title").into(),
                subtitle: [artist, album].iter().filter(|s| !s.is_empty()).copied().collect::<Vec<_>>().join(" · "), artist: artist.into(), album: album.into(), poster: child(n, "albumArtURI").into(),
                duration_ms: best.and_then(|r| r.attribute("duration")).map_or(0, duration), children: n.attribute("childCount").and_then(|c| c.parse().ok()),
                height: best.and_then(|r| r.attribute("resolution")).and_then(|r| r.split_once('x')).and_then(|r| r.1.parse().ok()), playable: n.tag_name().name() == "item", ..Default::default()
            },
        }
    }).collect())
}

impl Dlna {
    pub async fn connect(config: &Value, c: &Client) -> Result<Self> { Ok(Self { c: c.clone(), d: describe(&c.http, text(config, "address")).await? }) }
    pub async fn alive(&self) -> bool { self.call("0", "BrowseMetadata", 0, 1).await.is_ok() }
    async fn call(&self, id: &str, flag: &str, offset: u32, limit: u32) -> Result<(Vec<Entry>, usize)> {
        let s = &self.d.service;
        let body = format!("<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:Browse xmlns:u=\"{s}\"><ObjectID>{}</ObjectID><BrowseFlag>{flag}</BrowseFlag><Filter>*</Filter><StartingIndex>{offset}</StartingIndex><RequestedCount>{limit}</RequestedCount><SortCriteria></SortCriteria></u:Browse></s:Body></s:Envelope>", escape(id));
        let r = self.c.http.post(self.d.control.clone()).header("SOAPACTION", format!("\"{s}#Browse\"")).header("Content-Type", "text/xml; charset=\"utf-8\"").body(body).send().await?.error_for_status()?.text().await?;
        let doc = Document::parse(&r)?;
        let get = |n: &str| doc.descendants().find(|x| x.tag_name().name() == n).and_then(|x| x.text()).unwrap_or("");
        let v = didl(get("Result"))?;
        Ok((v, get("TotalMatches").trim().parse().unwrap_or(0)))
    }
    pub async fn browse(&self, id: &str, offset: u32, limit: u32) -> Result<Page> {
        let (v, total) = self.call(if id.is_empty() { "0" } else { id }, "BrowseDirectChildren", offset, limit).await?;
        // Servers may answer 0 when they do not know the total.
        Ok(Page { total: total.max(offset as usize + v.len()), items: v.into_iter().map(|e| e.item).collect() })
    }
    async fn one(&self, id: &str) -> Result<Entry> { self.call(id, "BrowseMetadata", 0, 1).await?.0.into_iter().next().context("not found") }
    pub async fn get(&self, id: &str) -> Result<Item> { Ok(self.one(id).await?.item) }
    pub async fn search(&self, _q: &str, _limit: u32) -> Result<Vec<Item>> { Ok(vec![]) }
    pub async fn resume(&self) -> Result<Vec<Item>> { Ok(vec![]) }
    pub async fn playback(&self, id: &str, _caps: &Caps) -> Result<Playback> {
        let e = self.one(id).await?;
        if !e.url.starts_with("http") { bail!("The server has no file for this item."); }
        Ok(Playback { item: e.item, url: e.url, ..Default::default() })
    }
    pub async fn report(&self, _id: &str, _position: i64, _duration: i64, _state: &str) -> Result<()> { Ok(()) }
    pub fn picture(&self, path: &str, _wide: bool) -> reqwest::RequestBuilder { self.c.http.get(self.d.control.join(path).unwrap_or_else(|_| self.d.control.clone())) }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn description_and_didl() {
        let d = parse_description("<root xmlns='urn:schemas-upnp-org:device-1-0'><device><friendlyName>NAS</friendlyName><serviceList><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType><controlURL>/ctl/CD</controlURL></service></serviceList></device></root>", &Url::parse("http://h:8200/rootDesc.xml").unwrap()).unwrap();
        assert_eq!((d.name.as_str(), d.control.as_str()), ("NAS", "http://h:8200/ctl/CD"));
        let v = didl("<DIDL-Lite xmlns='urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/' xmlns:dc='http://purl.org/dc/elements/1.1/' xmlns:upnp='urn:schemas-upnp-org:metadata-1-0/upnp/'><container id='64' parentID='0' childCount='3'><dc:title>Browse</dc:title><upnp:class>object.container.storageFolder</upnp:class></container><item id='64$1' parentID='64'><dc:title>A &amp; B</dc:title><upnp:class>object.item.videoItem</upnp:class><res duration='0:01:02.500' resolution='1920x1080' protocolInfo='http-get:*:video/mp4:*'>http://h/1.mp4</res></item></DIDL-Lite>").unwrap();
        assert_eq!((v[0].item.kind.as_str(), v[0].item.children, v[0].item.parent.as_str()), ("folder", Some(3), ""));
        assert_eq!((v[1].item.title.as_str(), v[1].item.duration_ms, v[1].item.height, v[1].url.as_str()), ("A & B", 62500, Some(1080), "http://h/1.mp4"));
    }
}
