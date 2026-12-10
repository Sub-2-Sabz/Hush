use anyhow::{anyhow, bail, Result};
use blake2::{Blake2s256, Digest};
use hush::crypto::*;
use hush::ident::*;
use hush::net::{self, Ev, Link, Net};
use hush::media;
use hush::proto::*;
use hush::util::*;
use ratatui::crossterm::event::{KeyCode, KeyEvent, KeyEventKind, KeyModifiers};
use std::collections::{HashMap, HashSet, VecDeque};
use std::io::Write;
use std::path::PathBuf;
use std::sync::{Arc, RwLock};
use tokio::io::AsyncReadExt;
use tokio::sync::mpsc::UnboundedSender;

const MAX_FILE: u64 = 4 * 1024 * 1024 * 1024;

#[derive(Clone, PartialEq, Eq, Hash, Debug)]
pub enum Key {
    Dm([u8; 32]),
    Group([u8; 16]),
    Chan(String, String),
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
pub struct Msg {
    pub ts: u64,
    pub who: String,
    pub col: usize,
    pub text: String,
    pub sys: bool,
}

pub struct Convo {
    pub key: Option<Key>,
    pub title: String,
    pub lines: Vec<Msg>,
    pub unread: u32,
}

pub enum Local {
    Offer { key: Key, path: PathBuf, name: String, size: u64, hash: [u8; 32] },
    Sent { fid: [u8; 16], err: Option<String> },
    ChanKey { server: String, chan: String, key: [u8; 32], pass: String, fresh: bool },
    Tor(std::result::Result<(u16, String), String>),
    Lan { pk: [u8; 32], addr: String },
    Err(String),
    ProfMedia { slot: String, res: std::result::Result<Vec<u8>, String> },
    Served(([u8; 32], [u8; 32])),
}

struct Conn {
    peer: [u8; 32],
    link: Link,
    initiator: [u8; 32],
}

enum InSt {
    Offered,
    Recv { f: std::fs::File, tmp: PathBuf, next: u32, got: u64, h: Blake2s256 },
    Done,
    Failed,
}

struct In {
    from: [u8; 32],
    key: Key,
    offer: Offer,
    st: InSt,
}

struct OutFile {
    path: PathBuf,
    key: Key,
}

enum Mode {
    Dm,
    Group { gid: [u8; 16], key: [u8; 32] },
    Chan { name: String, key: [u8; 32], aad: Vec<u8> },
}

/// Everything needed to push one message to wherever a conversation lives.
struct Out {
    ident: Arc<Ident>,
    links: Vec<Link>,
    mode: Mode,
}

impl Out {
    async fn emit(&self, kind: Kind, keep: bool, wait: bool) -> Result<[u8; 24]> {
        let mut nonce = [0u8; 24];
        let frame = match &self.mode {
            Mode::Dm => match kind {
                Kind::Text(t) => enc(&Peer::Text(t))?,
                Kind::Offer(o) => enc(&Peer::Offer(o))?,
                Kind::Get { fid, .. } => enc(&Peer::Get { fid })?,
                Kind::Chunk(c) => enc(&Peer::Chunk(c))?,
                Kind::Member { .. } => bail!("not applicable"),
            },
            Mode::Group { gid, key } => {
                let blob = mk_sealed(&self.ident, key, &aad_for_group(gid), kind)?;
                nonce.copy_from_slice(&blob[..24]);
                enc(&Peer::Sealed { gid: *gid, blob })?
            }
            Mode::Chan { name, key, aad } => {
                let blob = mk_sealed(&self.ident, key, aad, kind)?;
                nonce.copy_from_slice(&blob[..24]);
                enc(&C2S::Publish { chan: name.clone(), keep, blob })?
            }
        };
        for l in &self.links {
            if wait {
                l.send(frame.clone()).await?;
            } else {
                l.try_send(frame.clone());
            }
        }
        Ok(nonce)
    }
}

pub const HELP: &[&str] = &[
    "/me                          your ID, fingerprint and invite string",
    "/add <name> <id[@host:port]> save a contact (verify the fingerprint out-of-band!)",
    "/contacts                    list contacts",
    "/request <name>             send a friend request to a saved contact",
    "/accept <n> [name]          accept friend request n",
    "/decline <n>                decline friend request n",
    "/dm <name>                   open / connect a direct chat",
    "/group new <name> [star]     create a group (mesh by default, or host-relayed star)",
    "/group invite <contact>      invite a contact into the current group",
    "/gjoin <n>                   accept pending group invite n",
    "/server add <name> <id@host:port>   register your own relay",
    "/join <server> <channel> [passcode]  join a channel (omit passcode to create one)",
    "/passcode                    show this channel's passcode",
    "/send <path>                 EFSSS: offer a file to this chat",
    "/get <n>                     EFSSS: accept incoming file n",
    "/files                       list transfers",
    "/tz <minutes>                set your UTC offset, e.g. /tz 360",
    "/ttl <seconds>               auto-delete messages in this chat after N seconds (0 = keep)",
    "/pset <json>                 set profile text: name, bio, color, font, fx",
    "/pmedia av|bn|ef <path|->    set (or clear with -) profile picture, banner or video effect",
    "Tab / Ctrl-N / Ctrl-P switch chats · PgUp/PgDn scroll · Ctrl-C quit",
];

pub struct App {
    pub ident: Arc<Ident>,
    vault: Vault,
    store: Store,
    net: Net,
    dir: PathBuf,
    loc: UnboundedSender<Local>,
    allowed: Arc<RwLock<HashSet<[u8; 32]>>>,
    pub convos: Vec<Convo>,
    pub cur: usize,
    pub input: Vec<char>,
    pub pos: usize,
    pub scroll: usize,
    pub status: String,
    pub my_addr: Option<String>,
    pub tor: bool,
    pub listening: Option<u16>,
    conns: HashMap<u64, Conn>,
    by_peer: HashMap<[u8; 32], u64>,
    dialing: HashSet<[u8; 32]>,
    pending: HashMap<[u8; 32], Vec<Vec<u8>>>,
    seen: HashSet<[u8; 24]>,
    seen_q: VecDeque<[u8; 24]>,
    invites: Vec<([u8; 32], GroupInv, bool)>,
    incoming: Vec<In>,
    outgoing: HashMap<[u8; 16], OutFile>,
    streaming: HashSet<[u8; 16]>,
    dirty: bool,
    want: HashMap<[u8; 32], Dl>,
    serving: HashSet<([u8; 32], [u8; 32])>,
}

/// A profile picture / banner / effect we are downloading from a contact.
struct Dl {
    from: [u8; 32],
    size: usize,
    cap: usize,
    video: bool,
    next: u32,
    buf: Vec<u8>,
}

fn key_str(k: &Key) -> String {
    match k {
        Key::Dm(p) => format!("dm:{}", hex(p)),
        Key::Group(g) => format!("g:{}", hex(g)),
        Key::Chan(s, c) => format!("c:{s}/{c}"),
    }
}

fn parse_key(s: &str) -> Option<Key> {
    if let Some(h) = s.strip_prefix("dm:") {
        return unhex32(h).ok().map(Key::Dm);
    }
    if let Some(h) = s.strip_prefix("g:") {
        return unhex(h).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).map(Key::Group);
    }
    let (a, b) = s.strip_prefix("c:")?.split_once('/')?;
    Some(Key::Chan(a.to_string(), b.to_string()))
}

fn kdf_pass() -> String {
    const A: &[u8] = b"abcdefghijklmnopqrstuvwxyz234567";
    let r: [u8; 24] = rand_bytes();
    let s: String = r.iter().map(|b| A[(*b as usize) % 32] as char).collect();
    s.as_bytes()
        .chunks(4)
        .map(|c| String::from_utf8_lossy(c).into_owned())
        .collect::<Vec<_>>()
        .join("-")
}

fn col_of(s: &str) -> usize {
    s.bytes().fold(7usize, |a, b| a.wrapping_mul(31).wrapping_add(b as usize)) % 6
}

fn valid_name(s: &str) -> bool {
    !s.is_empty() && s.len() <= 24 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

fn split_invite(s: &str) -> Result<([u8; 32], Option<String>)> {
    let (id, addr) = match s.split_once('@') {
        Some((a, b)) => (a, Some(b.trim().to_string())),
        None => (s, None),
    };
    Ok((unhex32(id)?, addr.filter(|a| a.contains(':'))))
}

impl App {
    pub fn new(
        ident: Arc<Ident>,
        vault: Vault,
        store: Store,
        net: Net,
        dir: PathBuf,
        loc: UnboundedSender<Local>,
        allowed: Arc<RwLock<HashSet<[u8; 32]>>>,
    ) -> App {
        let mut a = App {
            ident,
            vault,
            store,
            net,
            dir,
            loc,
            allowed,
            convos: vec![Convo { key: None, title: "hush".into(), lines: vec![], unread: 0 }],
            cur: 0,
            input: vec![],
            pos: 0,
            scroll: 0,
            status: String::new(),
            my_addr: None,
            tor: false,
            listening: None,
            conns: HashMap::new(),
            by_peer: HashMap::new(),
            dialing: HashSet::new(),
            pending: HashMap::new(),
            seen: HashSet::new(),
            seen_q: VecDeque::new(),
            invites: vec![],
            incoming: vec![],
            outgoing: HashMap::new(),
            streaming: HashSet::new(),
            dirty: false,
            want: HashMap::new(),
            serving: HashSet::new(),
        };
        let keys: Vec<Key> = a
            .vault
            .contacts
            .iter()
            .filter_map(|c| unhex32(&c.pk).ok().map(Key::Dm))
            .chain(a.vault.groups.iter().filter_map(|g| {
                unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).map(Key::Group)
            }))
            .chain(a.vault.chans.iter().map(|c| Key::Chan(c.server.clone(), c.name.clone())))
            .collect();
        for k in keys {
            a.idx_of(&k);
        }
        a.refresh_allowed();
        a.load_history();
        a.sys("welcome to hush. type /help. nothing is stored on any server; your vault is encrypted.");
        a
    }

    // ------------------------------------------------------------ helpers

    pub fn header(&self) -> String {
        let net = if self.tor { "tor" } else { "direct" };
        let n = self.by_peer.len();
        format!("{} · {} · {} link{}", fp(&self.ident.pk), net, n, if n == 1 { "" } else { "s" })
    }

    pub fn note_start(&mut self, id: &str) {
        self.sys(&format!("your ID: {id}"));
        self.sys("share your invite with /me, add friends with /add <name> <id@host:port>");
    }

    /// Headless entry: run one line exactly as typed in the TUI.
    pub async fn submit(&mut self, line: &str) {
        let line = line.trim();
        if line.is_empty() {
            return;
        }
        if line.starts_with('/') && !line.starts_with("//") {
            if let Err(e) = self.command(line).await {
                self.note(&format!("error: {e}"));
            }
        } else {
            let t = if line.starts_with("//") { line[1..].to_string() } else { line.to_string() };
            self.send_text(t).await;
        }
    }

    pub fn select(&mut self, i: usize) {
        if i < self.convos.len() {
            self.cur = i;
            self.convos[i].unread = 0;
        }
    }

    /// Everything the GUI needs, as JSON (messages only for the open chat).
    pub fn snapshot(&self) -> String {
        use serde_json::json;
        let kind = |k: &Option<Key>| match k {
            None => "home",
            Some(Key::Dm(_)) => "dm",
            Some(Key::Group(_)) => "group",
            Some(Key::Chan(..)) => "chan",
        };
        let convos: Vec<_> = self
            .convos
            .iter()
            .enumerate()
            .map(|(i, c)| {
                let online = matches!(&c.key, Some(Key::Dm(pk)) if self.by_peer.contains_key(pk));
                let last: String = c.lines.last().map(|m| m.text.chars().take(60).collect()).unwrap_or_default();
                json!({"i":i,"title":c.title,"kind":kind(&c.key),"unread":c.unread,"online":online,"last":last,
                    "pk": match &c.key { Some(Key::Dm(pk)) => hex(pk), _ => String::new() },
                    "ttl": self.ttl_of(&c.key)})
            })
            .collect();
        let lines: Vec<_> = self.convos[self.cur]
            .lines
            .iter()
            .rev()
            .take(300)
            .rev()
            .map(|m| json!({"ts":m.ts,"who":m.who,"col":m.col,"text":m.text,"sys":m.sys}))
            .collect();
        let contacts: Vec<_> = self
            .vault
            .contacts
            .iter()
            .map(|c| json!({"name":c.name,"fp":unhex32(&c.pk).map(|p| fp(&p)).unwrap_or_default(),"pk":c.pk,"state":c.state,
                "profile": self.pjson(self.vault.profiles.get(&c.pk))}))
            .collect();
        let addr = self.my_addr.clone().unwrap_or_default();
        json!({
            "cur": self.cur, "header": self.header(), "fp": fp(&self.ident.pk),
            "id": hex(&self.ident.pk), "invite": if addr.is_empty() { hex(&self.ident.pk) } else { format!("{}@{}", hex(&self.ident.pk), addr) },
            "addr": addr, "tor": self.tor, "status": self.status, "tz": self.vault.tz,
            "contacts": contacts, "convos": convos, "lines": lines, "requests": self.requests_json(),
            "me": self.pjson(Some(&self.vault.profile))
        })
        .to_string()
    }

    pub fn tz(&self) -> i32 {
        self.vault.tz
    }

    fn title(&self, k: &Key) -> String {
        match k {
            Key::Dm(pk) => format!("@{}", self.name_of(pk)),
            Key::Group(g) => {
                let id = hex(g);
                let n = self.vault.groups.iter().find(|x| x.gid == id).map(|x| x.name.clone());
                format!("◆ {}", n.unwrap_or_else(|| "group".into()))
            }
            Key::Chan(s, c) => format!("# {c} · {s}"),
        }
    }

    fn name_of(&self, pk: &[u8; 32]) -> String {
        if *pk == self.ident.pk {
            return "you".into();
        }
        let h = hex(pk);
        if let Some(c) = self.vault.contacts.iter().find(|c| c.pk == h) {
            return c.name.clone();
        }
        if let Some(s) = self.vault.servers.iter().find(|c| c.pk == h) {
            return s.name.clone();
        }
        format!("~{}", &fp(pk)[..9])
    }

    fn idx_of(&mut self, k: &Key) -> usize {
        if let Some(i) = self.convos.iter().position(|c| c.key.as_ref() == Some(k)) {
            return i;
        }
        let title = self.title(k);
        self.convos.push(Convo { key: Some(k.clone()), title, lines: vec![], unread: 0 });
        self.convos.len() - 1
    }

    fn put(&mut self, i: usize, who: &str, text: &str, sys: bool) {
        self.put_at(i, now(), who, text, sys, false);
    }

    /// `ts` is the sender's signed timestamp (capped at "now"). `dedupe` drops relay replays.
    fn put_at(&mut self, i: usize, ts: u64, who: &str, text: &str, sys: bool, dedupe: bool) {
        let text: String = clean(text).chars().take(MAX_TEXT * 2).collect();
        let who = clean(who);
        let ts = ts.min(now());
        let unread = i != self.cur;
        let c = &mut self.convos[i];
        if dedupe
            && c.lines.iter().rev().take(300).any(|m| !m.sys && m.who == who && m.text == text && m.ts.abs_diff(ts) <= 5)
        {
            return;
        }
        let pos = c.lines.iter().rposition(|m| m.ts <= ts).map_or(0, |p| p + 1);
        let col = col_of(&who);
        c.lines.insert(pos, Msg { ts, who, col, text, sys });
        if c.lines.len() > 2000 {
            c.lines.drain(..500);
        }
        if unread {
            c.unread += 1;
        }
        self.dirty = true;
    }

    fn push(&mut self, k: &Key, who: &str, text: &str, sys: bool) {
        let i = self.idx_of(k);
        self.put(i, who, text, sys);
    }

    fn push_at(&mut self, k: &Key, ts: u64, who: &str, text: &str) {
        let i = self.idx_of(k);
        self.put_at(i, ts, who, text, false, matches!(k, Key::Chan(..)));
    }

    fn sys(&mut self, text: &str) {
        self.put(0, "", text, true);
    }

    /// Note shown in the chat you're looking at.
    fn note(&mut self, text: &str) {
        let i = self.cur;
        self.put(i, "", text, true);
    }

    fn refresh_allowed(&mut self) {
        let mut s: HashSet<[u8; 32]> = HashSet::new();
        for c in &self.vault.contacts {
            if let Ok(p) = unhex32(&c.pk) {
                s.insert(p);
            }
        }
        for g in &self.vault.groups {
            for m in &g.members {
                if let Ok(p) = unhex32(&m.pk) {
                    s.insert(p);
                }
            }
        }
        s.remove(&self.ident.pk);
        if let Ok(mut w) = self.allowed.write() {
            *w = s;
        }
    }

    fn save(&mut self) {
        self.refresh_allowed();
        if let Err(e) = self.store.save(&self.vault) {
            self.sys(&format!("could not save vault: {e}"));
        }
    }

    fn dup(&mut self, blob: &[u8]) -> bool {
        let Some(n) = blob.get(..24).and_then(|b| <[u8; 24]>::try_from(b).ok()) else {
            return true;
        };
        if !self.seen.insert(n) {
            return true;
        }
        self.seen_q.push_back(n);
        if self.seen_q.len() > 8192 {
            if let Some(o) = self.seen_q.pop_front() {
                self.seen.remove(&o);
            }
        }
        false
    }

    fn mark(&mut self, n: [u8; 24]) {
        if n != [0u8; 24] {
            self.seen.insert(n);
            self.seen_q.push_back(n);
        }
    }

    fn contact_pk(&self, name: &str) -> Option<[u8; 32]> {
        self.vault
            .contacts
            .iter()
            .find(|c| c.name.eq_ignore_ascii_case(name))
            .and_then(|c| unhex32(&c.pk).ok())
    }

    fn dial(&mut self, pk: [u8; 32], addr: String) {
        if self.by_peer.contains_key(&pk) || !self.dialing.insert(pk) {
            return;
        }
        let n = self.net.clone();
        tokio::spawn(net::dial(addr, n, pk));
    }

    fn group(&self, gid: &[u8; 16]) -> Option<GroupRec> {
        let h = hex(gid);
        self.vault.groups.iter().find(|g| g.gid == h).cloned()
    }

    fn out_for(&self, k: &Key) -> Result<Out> {
        let ident = self.ident.clone();
        match k {
            Key::Dm(pk) => {
                let id = self.by_peer.get(pk).ok_or_else(|| anyhow!("not connected"))?;
                Ok(Out { ident, links: vec![self.conns[id].link.clone()], mode: Mode::Dm })
            }
            Key::Group(gid) => {
                let g = self.group(gid).ok_or_else(|| anyhow!("unknown group"))?;
                let key = unhex32(&g.key)?;
                let host = g.star_host.as_deref().and_then(|h| unhex32(h).ok());
                let mut links = vec![];
                for m in &g.members {
                    let Ok(p) = unhex32(&m.pk) else { continue };
                    if p == self.ident.pk {
                        continue;
                    }
                    if let Some(h) = host {
                        if h != self.ident.pk && p != h {
                            continue;
                        }
                    }
                    if let Some(id) = self.by_peer.get(&p) {
                        links.push(self.conns[id].link.clone());
                    }
                }
                Ok(Out { ident, links, mode: Mode::Group { gid: *gid, key } })
            }
            Key::Chan(server, chan) => {
                let s = self.vault.servers.iter().find(|s| &s.name == server).ok_or_else(|| anyhow!("unknown server"))?;
                let spk = unhex32(&s.pk)?;
                let rec = self
                    .vault
                    .chans
                    .iter()
                    .find(|c| &c.server == server && &c.name == chan)
                    .ok_or_else(|| anyhow!("unknown channel"))?;
                let id = self.by_peer.get(&spk).ok_or_else(|| anyhow!("server not connected"))?;
                Ok(Out {
                    ident,
                    links: vec![self.conns[id].link.clone()],
                    mode: Mode::Chan { name: chan.clone(), key: unhex32(&rec.key)?, aad: aad_for_chan(&spk, chan) },
                })
            }
        }
    }

    // ------------------------------------------------------------ network events

    pub async fn on_net(&mut self, e: Ev) {
        match e {
            Ev::Up { id, peer, link, inbound } => self.on_up(id, peer, link, inbound),
            Ev::Frame { id, data } => self.on_frame(id, data).await,
            Ev::Down { id } => {
                if let Some(c) = self.conns.remove(&id) {
                    self.want.retain(|_, d| d.from != c.peer);
                    if self.by_peer.get(&c.peer) == Some(&id) {
                        self.by_peer.remove(&c.peer);
                        let n = self.name_of(&c.peer);
                        self.push(&Key::Dm(c.peer), "", &format!("○ {n} disconnected"), true);
                    }
                }
            }
            Ev::Fail { peer, why } => {
                self.dialing.remove(&peer);
                let n = self.name_of(&peer);
                self.sys(&format!("could not reach {n}: {}", clean(&why)));
            }
        }
    }

    fn on_up(&mut self, id: u64, peer: [u8; 32], link: Link, inbound: bool) {
        self.dialing.remove(&peer);
        let listed = self.is_listed(&peer);
        if !listed && self.conns.values().filter(|c| !self.is_listed(&c.peer)).count() >= 8 {
            return; // too many strangers at once: drop this link
        }
        let initiator = if inbound { peer } else { self.ident.pk };
        if let Some(old) = self.by_peer.get(&peer).copied() {
            let oi = self.conns.get(&old).map(|c| c.initiator);
            if matches!(oi, Some(o) if o < initiator) {
                return; // the other connection wins; this link is dropped
            }
            self.conns.remove(&old);
        }
        self.conns.insert(id, Conn { peer, link: link.clone(), initiator });
        self.by_peer.insert(peer, id);
        let name = self.name_of(&peer);
        if let Some(s) = self.vault.servers.iter().find(|s| s.pk == hex(&peer)).cloned() {
            self.sys(&format!("● connected to server {}", s.name));
            let joins: Vec<String> =
                self.vault.chans.iter().filter(|c| c.server == s.name).map(|c| c.name.clone()).collect();
            for c in joins {
                if let Ok(b) = enc(&C2S::Join(c)) {
                    link.try_send(b);
                }
            }
            return;
        }
        if !listed {
            self.send_profile(peer); // text only: lets them preview us before sending a request
            return;
        }
        self.push(&Key::Dm(peer), "", &format!("● {name} connected (fingerprint {})", fp(&peer)), true);
        match self.state_of(&peer) {
            Some(2) => self.send_req(peer),
            Some(0) => self.send_to(peer, &Peer::Accept),
            _ => {}
        }
        if self.is_contact(&peer) {
            if let Some(a) = self.my_addr.clone() {
                self.send_to(peer, &Peer::Addr(a));
            }
        }
        self.send_profile(peer);
        if let Some(q) = self.pending.remove(&peer) {
            for f in q {
                link.try_send(f);
            }
        }
    }

    async fn on_frame(&mut self, id: u64, data: Vec<u8>) {
        let Some(peer) = self.conns.get(&id).map(|c| c.peer) else {
            return;
        };
        if self.by_peer.get(&peer) != Some(&id) {
            return;
        }
        if self.vault.servers.iter().any(|s| s.pk == hex(&peer)) {
            match dec::<S2C>(&data) {
                Ok(m) => self.on_server(peer, m).await,
                Err(_) => {
                    self.conns.remove(&id);
                }
            }
            return;
        }
        match dec::<Peer>(&data) {
            Ok(p) => self.on_peer(peer, p).await,
            Err(_) => {
                self.conns.remove(&id);
            }
        }
    }

    async fn on_peer(&mut self, peer: [u8; 32], p: Peer) {
        let me = self.ident.pk;
        let k = Key::Dm(peer);
        if !self.trusted(&peer) && !matches!(p, Peer::Req { .. } | Peer::Accept | Peer::Profile(_)) {
            return;
        }
        match p {
            Peer::Req { prof, addr } => self.on_req(peer, prof, addr),
            Peer::Accept => self.on_accept(peer),
            Peer::Addr(a) => {
                let h = hex(&peer);
                if a.len() < 200 && a.contains(':') && !a.contains(char::is_whitespace) {
                    if let Some(c) = self.vault.contacts.iter_mut().find(|c| c.pk == h && c.state == 0) {
                        if c.addr.as_deref() != Some(a.as_str()) {
                            c.addr = Some(a);
                            self.save();
                        }
                    }
                }
            }
            Peer::Text(t) => self.handle(k, peer, Kind::Text(t), now()).await,
            Peer::Offer(o) => self.handle(k, peer, Kind::Offer(o), now()).await,
            Peer::Get { fid } => self.handle(k, peer, Kind::Get { fid, to: me }, now()).await,
            Peer::Chunk(c) => self.handle(k, peer, Kind::Chunk(c), now()).await,
            Peer::Profile(p) => self.on_profile(peer, p),
            Peer::PGet { hash } => self.on_pget(peer, hash),
            Peer::PData { hash, idx, last, data } => self.on_pdata(peer, hash, idx, last, data),
            Peer::Invite(g) => {
                if !self.vault.contacts.iter().any(|c| c.pk == hex(&peer)) {
                    return;
                }
                self.invites.push((peer, g.clone(), false));
                let n = self.invites.len();
                let who = self.name_of(&peer);
                let msg = format!("✉ {who} invites you to group “{}” — /gjoin {n}", clean(&g.name));
                self.push(&k, "", &msg, true);
            }
            Peer::Sealed { gid, blob } => {
                let Some(g) = self.group(&gid) else { return };
                if !g.members.iter().any(|m| m.pk == hex(&peer)) {
                    return;
                }
                if self.dup(&blob) {
                    return;
                }
                let Ok(key) = unhex32(&g.key) else { return };
                let Ok(inner) = open_sealed(&key, &aad_for_group(&gid), &blob) else {
                    return;
                };
                // star host: relay to everyone else (blobs stay encrypted end to end)
                if g.star_host.as_deref() == Some(hex(&me).as_str()) {
                    if let Ok(f) = enc(&Peer::Sealed { gid, blob }) {
                        for m in &g.members {
                            let Ok(p) = unhex32(&m.pk) else { continue };
                            if p == me || p == peer {
                                continue;
                            }
                            if let Some(id) = self.by_peer.get(&p) {
                                self.conns[id].link.try_send(f.clone());
                            }
                        }
                    }
                }
                self.handle(Key::Group(gid), inner.from, inner.kind, inner.ts).await;
            }
        }
    }

    async fn on_server(&mut self, spk: [u8; 32], m: S2C) {
        let Some(srv) = self.vault.servers.iter().find(|s| s.pk == hex(&spk)).cloned() else {
            return;
        };
        match m {
            S2C::Joined(c) => {
                let k = Key::Chan(srv.name.clone(), clean(&c));
                self.push(&k, "", "joined channel (end-to-end encrypted, the server only sees ciphertext)", true);
            }
            S2C::Err(e) => self.sys(&format!("server {}: {}", srv.name, clean(&e))),
            S2C::Deliver { chan, blob } => {
                let Some(rec) = self.vault.chans.iter().find(|c| c.server == srv.name && c.name == chan).cloned()
                else {
                    return;
                };
                if self.dup(&blob) {
                    return;
                }
                let Ok(key) = unhex32(&rec.key) else { return };
                let Ok(inner) = open_sealed(&key, &aad_for_chan(&spk, &chan), &blob) else {
                    return; // wrong passcode or tampered: silently ignored
                };
                self.handle(Key::Chan(srv.name, chan), inner.from, inner.kind, inner.ts).await;
            }
        }
    }

    /// One place that understands decrypted, authenticated content.
    async fn handle(&mut self, key: Key, from: [u8; 32], kind: Kind, ts: u64) {
        let who = self.name_of(&from);
        match kind {
            Kind::Text(t) => {
                if t.chars().count() <= MAX_TEXT {
                    self.push_at(&key, ts, &who, &t);
                }
            }
            Kind::Offer(o) => {
                if from == self.ident.pk || o.size > MAX_FILE {
                    return;
                }
                let nm = safe_name(&o.name);
                let line_size = human(o.size);
                self.incoming.push(In { from, key: key.clone(), offer: o, st: InSt::Offered });
                let n = self.incoming.len();
                self.push(&key, "", &format!("📎 {who} offers “{nm}” ({line_size}) — /get {n}"), true);
            }
            Kind::Get { fid, to } => {
                if to == self.ident.pk && from != self.ident.pk {
                    self.start_stream(&key, fid, &who);
                }
            }
            Kind::Chunk(c) => self.on_chunk(&key, from, c),
            Kind::Member { pk, addr } => {
                let Key::Group(gid) = &key else { return };
                let h = hex(gid);
                if let Some(g) = self.vault.groups.iter_mut().find(|g| g.gid == h) {
                    if !g.members.iter().any(|m| m.pk == hex(&pk)) {
                        g.members.push(Member { pk: hex(&pk), addr: addr.filter(|a| a.len() < 200) });
                        self.save();
                        let n = self.name_of(&pk);
                        self.push(&key, "", &format!("+ {n} joined the group"), true);
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------ history

    fn ttl_of(&self, k: &Option<Key>) -> u32 {
        k.as_ref().and_then(|k| self.vault.ttl.get(&key_str(k)).copied()).unwrap_or(0)
    }

    /// Delete messages older than each chat's timer.
    fn prune(&mut self) -> bool {
        let t = now();
        let mut changed = false;
        for i in 0..self.convos.len() {
            let ttl = self.ttl_of(&self.convos[i].key);
            if ttl == 0 {
                continue;
            }
            let cut = t.saturating_sub(ttl as u64);
            let c = &mut self.convos[i];
            let n = c.lines.len();
            c.lines.retain(|m| m.ts >= cut);
            changed |= c.lines.len() != n;
        }
        if changed {
            self.dirty = true;
        }
        changed
    }

    fn load_history(&mut self) {
        let Ok(raw) = std::fs::read(self.store.aux_path("history.bin")) else { return };
        let Some(blob) = raw.strip_prefix(b"HHS1") else { return };
        let Ok(pt) = self.store.open_aux("history", blob) else { return };
        let Ok(map) = serde_json::from_slice::<HashMap<String, Vec<Msg>>>(&pt) else { return };
        for (k, lines) in map {
            let Some(key) = parse_key(&k) else { continue };
            if let Some(i) = self.convos.iter().position(|c| c.key.as_ref() == Some(&key)) {
                self.convos[i].lines = lines;
            }
        }
        self.prune();
    }

    /// Write chat history (encrypted) if anything changed. Returns true if messages were pruned.
    pub fn flush(&mut self) -> bool {
        let pruned = self.prune();
        if !self.dirty {
            return pruned;
        }
        let mut map: HashMap<String, &[Msg]> = HashMap::new();
        for c in &self.convos {
            if let Some(k) = &c.key {
                let n = c.lines.len();
                map.insert(key_str(k), &c.lines[n.saturating_sub(500)..]);
            }
        }
        let res = serde_json::to_vec(&map)
            .map_err(anyhow::Error::from)
            .and_then(|pt| self.store.seal_aux("history", &pt))
            .and_then(|blob| {
                let mut out = b"HHS1".to_vec();
                out.extend(blob);
                write_private(&self.store.aux_path("history.bin"), &out)
            });
        self.dirty = false;
        if let Err(e) = res {
            self.sys(&format!("could not save history: {e}"));
        }
        pruned
    }

    // ------------------------------------------------------------ profiles

    /// A full friend (request accepted).
    fn is_contact(&self, pk: &[u8; 32]) -> bool {
        self.state_of(pk) == Some(0)
    }

    fn state_of(&self, pk: &[u8; 32]) -> Option<u8> {
        let h = hex(pk);
        self.vault.contacts.iter().find(|c| c.pk == h).map(|c| c.state)
    }

    /// Friends, group members and servers: everybody else is a stranger.
    fn is_listed(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.state_of(pk).is_some()
            || self.vault.servers.iter().any(|s| s.pk == h)
            || self.vault.groups.iter().any(|g| g.members.iter().any(|m| m.pk == h))
    }

    fn trusted(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.is_contact(pk)
            || self.vault.servers.iter().any(|s| s.pk == h)
            || self.vault.groups.iter().any(|g| g.members.iter().any(|m| m.pk == h))
    }

    fn send_to(&self, peer: [u8; 32], p: &Peer) {
        if let (Some(c), Ok(f)) = (self.by_peer.get(&peer).and_then(|id| self.conns.get(id)), enc(p)) {
            c.link.try_send(f);
        }
    }

    fn send_req(&self, peer: [u8; 32]) {
        let mut prof = self.vault.profile.clone();
        prof.av = None;
        prof.bn = None;
        prof.ef = None;
        self.send_to(peer, &Peer::Req { prof, addr: self.my_addr.clone() });
    }

    fn requests_json(&self) -> serde_json::Value {
        let v: Vec<serde_json::Value> = self
            .vault
            .requests
            .iter()
            .enumerate()
            .map(|(i, r)| {
                serde_json::json!({"n": i + 1, "pk": r.pk, "fp": unhex32(&r.pk).map(|p| fp(&p)).unwrap_or_default(), "profile": self.pjson(Some(&r.prof))})
            })
            .collect();
        serde_json::Value::Array(v)
    }

    fn on_req(&mut self, peer: [u8; 32], mut prof: Profile, addr: Option<String>) {
        let h = hex(&peer);
        match self.vault.contacts.iter().position(|c| c.pk == h) {
            Some(i) if self.vault.contacts[i].state == 0 => {
                self.send_to(peer, &Peer::Accept);
                return;
            }
            Some(i) => {
                // we had saved or asked them too: that settles it
                self.vault.contacts[i].state = 0;
                self.save();
                self.send_to(peer, &Peer::Accept);
                self.send_profile(peer);
                let n = self.name_of(&peer);
                self.sys(&format!("{n} is now your friend"));
                return;
            }
            None => {}
        }
        prof.sanitize();
        prof.av = None;
        prof.bn = None;
        prof.ef = None;
        let addr = addr.filter(|a| a.len() < 200 && a.contains(':'));
        self.vault.requests.retain(|r| r.pk != h);
        if self.vault.requests.len() >= 30 {
            return;
        }
        let who = if prof.name.is_empty() { fp(&peer) } else { prof.name.clone() };
        self.vault.requests.push(ReqRec { pk: h, addr, prof });
        self.save();
        self.sys(&format!("friend request from {who}"));
    }

    fn on_accept(&mut self, peer: [u8; 32]) {
        let h = hex(&peer);
        let Some(c) = self.vault.contacts.iter_mut().find(|c| c.pk == h && c.state == 2) else { return };
        c.state = 0;
        self.save();
        self.send_profile(peer);
        let n = self.name_of(&peer);
        self.sys(&format!("{n} accepted your friend request"));
    }

    fn media_path(&self, h: &[u8; 32]) -> PathBuf {
        self.dir.join("media").join(format!("{}.enc", hex(h)))
    }

    fn write_media(&self, h: &[u8; 32], d: &[u8]) -> Result<()> {
        std::fs::create_dir_all(self.dir.join("media"))?;
        let blob = self.store.seal_aux(&format!("media:{}", hex(h)), d)?;
        write_private(&self.media_path(h), &blob)
    }

    fn read_media(&self, h: &[u8; 32]) -> Option<Vec<u8>> {
        let raw = std::fs::read(self.media_path(h)).ok()?;
        self.store.open_aux(&format!("media:{}", hex(h)), &raw).ok()
    }

    fn all_refs(&self) -> Vec<[u8; 32]> {
        let mut v = vec![];
        for p in std::iter::once(&self.vault.profile).chain(self.vault.profiles.values()) {
            for m in [&p.av, &p.bn, &p.ef].into_iter().flatten() {
                v.push(m.hash);
            }
        }
        v
    }

    /// Decrypted media as base64, only for files that belong to a known profile.
    pub fn media_b64(&self, hh: &str) -> Option<String> {
        let h = unhex32(hh).ok()?;
        if !self.all_refs().contains(&h) {
            return None;
        }
        self.read_media(&h).map(|d| media::b64(&d))
    }

    /// Delete media no profile refers to any more.
    fn gc_media(&self) {
        let keep: HashSet<String> = self.all_refs().iter().map(|h| format!("{}.enc", hex(h))).collect();
        if let Ok(rd) = std::fs::read_dir(self.dir.join("media")) {
            for e in rd.flatten() {
                if !keep.contains(&e.file_name().to_string_lossy().to_string()) {
                    let _ = std::fs::remove_file(e.path());
                }
            }
        }
    }

    fn pjson(&self, p: Option<&Profile>) -> serde_json::Value {
        use serde_json::json;
        let Some(p) = p else { return serde_json::Value::Null };
        let h = |m: &Option<MediaRef>| m.as_ref().filter(|r| self.media_path(&r.hash).exists()).map(|r| hex(&r.hash));
        json!({"name":p.name,"bio":p.bio,"color":p.color,"font":p.font,"fx":p.fx,"av":h(&p.av),"bn":h(&p.bn),"ef":h(&p.ef)})
    }

    /// Friends get everything; anyone else only the text part (so a stranger can preview you).
    fn send_profile(&self, peer: [u8; 32]) {
        let mut p = self.vault.profile.clone();
        if !self.is_contact(&peer) {
            p.av = None;
            p.bn = None;
            p.ef = None;
        }
        self.send_to(peer, &Peer::Profile(p));
    }

    fn broadcast_profile(&self) {
        let pks: Vec<[u8; 32]> = self.by_peer.keys().copied().collect();
        for p in pks {
            self.send_profile(p);
        }
    }

    fn on_profile(&mut self, peer: [u8; 32], mut p: Profile) {
        let Some(st) = self.state_of(&peer) else { return };
        p.sanitize();
        if st != 0 {
            p.av = None;
            p.bn = None;
            p.ef = None;
        }
        let k = hex(&peer);
        if self.vault.profiles.get(&k) != Some(&p) {
            self.vault.profiles.insert(k, p.clone());
            self.save();
            self.gc_media();
        }
        let slots = [
            (&p.av, media::MAX_AVATAR, false),
            (&p.bn, media::MAX_BANNER, false),
            (&p.ef, media::MAX_EFFECT, true),
        ];
        let mut asks = vec![];
        for (m, cap, video) in slots {
            let Some(r) = m else { continue };
            if self.media_path(&r.hash).exists() || self.want.contains_key(&r.hash) || self.want.len() >= 6 {
                continue;
            }
            self.want.insert(r.hash, Dl { from: peer, size: r.size as usize, cap, video, next: 0, buf: Vec::new() });
            asks.push(r.hash);
        }
        if let Some(c) = self.by_peer.get(&peer).and_then(|id| self.conns.get(id)) {
            for h in asks {
                if let Ok(f) = enc(&Peer::PGet { hash: h }) {
                    c.link.try_send(f);
                }
            }
        }
    }

    fn on_pget(&mut self, peer: [u8; 32], hash: [u8; 32]) {
        if !self.is_contact(&peer) {
            return;
        }
        let p = &self.vault.profile;
        if ![&p.av, &p.bn, &p.ef].iter().any(|m| matches!(m, Some(r) if r.hash == hash)) {
            return;
        }
        let Some(link) = self.by_peer.get(&peer).and_then(|id| self.conns.get(id)).map(|c| c.link.clone()) else { return };
        if self.serving.len() >= 6 || !self.serving.insert((peer, hash)) {
            return;
        }
        let data = self.read_media(&hash);
        let tx = self.loc.clone();
        tokio::spawn(async move {
            if let Some(d) = data {
                let total = d.len();
                for (i, ch) in d.chunks(CHUNK).enumerate() {
                    let last = (i + 1) * CHUNK >= total;
                    let Ok(f) = enc(&Peer::PData { hash, idx: i as u32, last, data: ch.to_vec() }) else { break };
                    if link.send(f).await.is_err() {
                        break;
                    }
                }
            }
            let _ = tx.send(Local::Served((peer, hash)));
        });
    }

    fn on_pdata(&mut self, peer: [u8; 32], hash: [u8; 32], idx: u32, last: bool, data: Vec<u8>) {
        let Some(d) = self.want.get_mut(&hash) else { return };
        if d.from != peer || idx != d.next || data.len() > CHUNK || d.buf.len() + data.len() > d.size {
            self.want.remove(&hash);
            return;
        }
        d.buf.extend_from_slice(&data);
        d.next += 1;
        if !last {
            return;
        }
        let Some(d) = self.want.remove(&hash) else { return };
        let ok = d.buf.len() == d.size
            && Blake2s256::digest(&d.buf).as_slice() == &hash[..]
            && media::check(&d.buf, d.video, d.cap).is_ok();
        if ok {
            if let Err(e) = self.write_media(&hash, &d.buf) {
                self.sys(&format!("could not save profile media: {e}"));
            }
        }
    }

    // ------------------------------------------------------------ files (EFSSS)

    fn start_stream(&mut self, key: &Key, fid: [u8; 16], who: &str) {
        let Some(o) = self.outgoing.get(&fid) else { return };
        if &o.key != key || self.streaming.contains(&fid) {
            return;
        }
        let Ok(out) = self.out_for(key) else { return };
        let path = o.path.clone();
        self.streaming.insert(fid);
        self.push(key, "", &format!("↑ sending to {who}…"), true);
        let tx = self.loc.clone();
        tokio::spawn(async move {
            let err = stream_file(path, fid, out).await.err().map(|e| e.to_string());
            let _ = tx.send(Local::Sent { fid, err });
        });
    }

    fn on_chunk(&mut self, key: &Key, from: [u8; 32], c: Chunk) {
        let Some(i) = self.incoming.iter().position(|x| x.offer.fid == c.fid && x.from == from && &x.key == key) else {
            return;
        };
        let mut done: Option<std::result::Result<(), String>> = None;
        let mut pct = 0;
        {
            let f = &mut self.incoming[i];
            let size = f.offer.size;
            if let InSt::Recv { f: file, next, got, h, .. } = &mut f.st {
                if c.idx < *next {
                    return; // duplicate from a repeated request
                }
                if c.idx != *next || *got + c.data.len() as u64 > size || c.data.len() > CHUNK {
                    done = Some(Err("out-of-order or oversized data".into()));
                } else if let Err(e) = file.write_all(&c.data) {
                    done = Some(Err(e.to_string()));
                } else {
                    h.update(&c.data);
                    *got += c.data.len() as u64;
                    *next += 1;
                    pct = if size == 0 { 100 } else { (*got * 100 / size) as u32 };
                    if c.last {
                        let ok = *got == size && h.clone().finalize().as_slice() == f.offer.hash;
                        done = Some(if ok { Ok(()) } else { Err("hash mismatch — file discarded".into()) });
                    }
                }
            } else {
                return;
            }
        }
        let name = safe_name(&self.incoming[i].offer.name);
        match done {
            None => self.status = format!("↓ {name} {pct}%"),
            Some(r) => {
                self.status.clear();
                let st = std::mem::replace(&mut self.incoming[i].st, InSt::Failed);
                let InSt::Recv { f, tmp, .. } = st else { return };
                drop(f);
                match r {
                    Ok(()) => {
                        let dest = unique(&self.dir.join("downloads"), &name);
                        match std::fs::rename(&tmp, &dest) {
                            Ok(()) => {
                                self.incoming[i].st = InSt::Done;
                                self.push(key, "", &format!("✔ saved {}", dest.display()), true);
                            }
                            Err(e) => self.push(key, "", &format!("✖ could not save: {e}"), true),
                        }
                    }
                    Err(e) => {
                        let _ = std::fs::remove_file(&tmp);
                        self.push(key, "", &format!("✖ transfer of {name} failed: {e}"), true);
                    }
                }
            }
        }
    }

    async fn cmd_get(&mut self, n: usize) -> Result<()> {
        let f = self.incoming.get_mut(n.wrapping_sub(1)).ok_or_else(|| anyhow!("no such file"))?;
        if !matches!(f.st, InSt::Offered | InSt::Failed) {
            bail!("already handled");
        }
        let dir = self.dir.join("downloads");
        std::fs::create_dir_all(&dir)?;
        let tmp = dir.join(format!(".{}.part", hex(&f.offer.fid[..6])));
        let file = std::fs::File::create(&tmp)?;
        f.st = InSt::Recv { f: file, tmp, next: 0, got: 0, h: Blake2s256::new() };
        let (key, from, fid) = (f.key.clone(), f.from, f.offer.fid);
        let out = self.out_for(&key)?;
        out.emit(Kind::Get { fid, to: from }, false, false).await?;
        self.note("requested — receiving…");
        Ok(())
    }

    // ------------------------------------------------------------ local events

    pub async fn on_local(&mut self, l: Local) {
        match l {
            Local::Err(e) => self.note(&format!("error: {e}")),
            Local::Tor(Ok((socks, onion))) => {
                self.net.socks.store(socks, std::sync::atomic::Ordering::Relaxed);
                if onion.is_empty() {
                    self.sys("tor ready (outbound only — turn on onion hosting in Settings to receive connections)");
                } else {
                    self.sys(&format!("tor ready — your onion address: {onion}"));
                    if self.my_addr.is_none() {
                        self.my_addr = Some(onion);
                    }
                    if let Some(a) = self.my_addr.clone() {
                        let friends: Vec<[u8; 32]> = self.by_peer.keys().copied().filter(|p| self.is_contact(p)).collect();
                        for p in friends {
                            self.send_to(p, &Peer::Addr(a.clone()));
                        }
                    }
                }
            }
            Local::Tor(Err(e)) => self.sys(&format!("tor failed: {e} (staying offline for non-LAN peers)")),
            Local::Lan { pk, addr } => {
                if self.vault.contacts.iter().any(|c| c.pk == hex(&pk)) && !self.by_peer.contains_key(&pk) {
                    let n = self.name_of(&pk);
                    self.sys(&format!("found {n} on your LAN"));
                    self.dial(pk, addr);
                }
            }
            Local::Served(k) => {
                self.serving.remove(&k);
            }
            Local::ProfMedia { slot, res } => match res {
                Err(e) => self.note(&format!("error: {e}")),
                Ok(data) => {
                    let hash: [u8; 32] = Blake2s256::digest(&data).into();
                    let r = MediaRef { hash, size: data.len() as u32 };
                    if let Err(e) = self.write_media(&hash, &data) {
                        self.note(&format!("error: {e}"));
                        return;
                    }
                    let p = &mut self.vault.profile;
                    match slot.as_str() {
                        "av" => p.av = Some(r),
                        "bn" => p.bn = Some(r),
                        "ef" => p.ef = Some(r),
                        _ => return,
                    }
                    self.save();
                    self.gc_media();
                    self.broadcast_profile();
                }
            },
            Local::Sent { fid, err } => {
                self.streaming.remove(&fid);
                if let Some(o) = self.outgoing.get(&fid) {
                    let k = o.key.clone();
                    match err {
                        None => self.push(&k, "", "✔ file sent", true),
                        Some(e) => self.push(&k, "", &format!("✖ send failed: {e}"), true),
                    }
                }
            }
            Local::Offer { key, path, name, size, hash } => {
                let fid: [u8; 16] = rand_bytes();
                let offer = Offer { fid, name: name.clone(), size, hash };
                match self.out_for(&key) {
                    Ok(out) => match out.emit(Kind::Offer(offer), true, false).await {
                        Ok(n) => {
                            self.mark(n);
                            self.outgoing.insert(fid, OutFile { path, key: key.clone() });
                            let m = format!("📎 offered “{name}” ({}) — waiting for someone to /get it", human(size));
                            self.push(&key, "", &m, true);
                        }
                        Err(e) => self.note(&format!("error: {e}")),
                    },
                    Err(e) => self.note(&format!("error: {e}")),
                }
            }
            Local::ChanKey { server, chan, key, pass, fresh } => {
                if !self.vault.chans.iter().any(|c| c.server == server && c.name == chan) {
                    self.vault.chans.push(ChanRec {
                        server: server.clone(),
                        name: chan.clone(),
                        key: hex(&key),
                        pass: pass.clone(),
                    });
                    self.save();
                }
                let k = Key::Chan(server.clone(), chan.clone());
                let i = self.idx_of(&k);
                self.cur = i;
                self.convos[i].unread = 0;
                if fresh {
                    self.put(i, "", &format!("new channel passcode: {pass}  — share it with members over a safe route"), true);
                }
                self.connect_server(&server);
                if let Some(s) = self.vault.servers.iter().find(|s| s.name == server).and_then(|s| unhex32(&s.pk).ok()) {
                    if let Some(id) = self.by_peer.get(&s) {
                        if let Ok(b) = enc(&C2S::Join(chan)) {
                            self.conns[id].link.try_send(b);
                        }
                    }
                }
            }
        }
    }

    fn connect_server(&mut self, name: &str) {
        if let Some(s) = self.vault.servers.iter().find(|s| s.name == name).cloned() {
            if let Ok(pk) = unhex32(&s.pk) {
                self.dial(pk, s.addr);
            }
        }
    }

    pub async fn on_tick(&mut self) {
        // reconnect: servers with joined channels, group peers with known addresses
        let servers: Vec<String> = self.vault.chans.iter().map(|c| c.server.clone()).collect::<HashSet<_>>().into_iter().collect();
        for s in servers {
            self.connect_server(&s);
        }
        let mut todo = vec![];
        for g in &self.vault.groups {
            let host = g.star_host.as_deref().and_then(|h| unhex32(h).ok());
            for m in &g.members {
                let (Ok(p), Some(a)) = (unhex32(&m.pk), m.addr.clone()) else { continue };
                if p == self.ident.pk || host.map(|h| h != self.ident.pk && h != p).unwrap_or(false) {
                    continue;
                }
                todo.push((p, a));
            }
        }
        for c in &self.vault.contacts {
            if let (Ok(p), Some(a)) = (unhex32(&c.pk), c.addr.clone()) {
                todo.push((p, a));
            }
        }
        for (p, a) in todo {
            self.dial(p, a);
        }
    }

    // ------------------------------------------------------------ input

    pub async fn on_key(&mut self, k: KeyEvent) -> bool {
        if k.kind == KeyEventKind::Release {
            return false;
        }
        let ctrl = k.modifiers.contains(KeyModifiers::CONTROL);
        match k.code {
            KeyCode::Char('c') | KeyCode::Char('q') if ctrl => return true,
            KeyCode::Char('n') if ctrl => self.switch(1),
            KeyCode::Char('p') if ctrl => self.switch(-1),
            KeyCode::Char('u') if ctrl => {
                self.input.clear();
                self.pos = 0;
            }
            KeyCode::Tab => self.switch(1),
            KeyCode::BackTab => self.switch(-1),
            KeyCode::Char(c) if !ctrl => {
                self.input.insert(self.pos, c);
                self.pos += 1;
            }
            KeyCode::Backspace if self.pos > 0 => {
                self.pos -= 1;
                self.input.remove(self.pos);
            }
            KeyCode::Delete if self.pos < self.input.len() => {
                self.input.remove(self.pos);
            }
            KeyCode::Left => self.pos = self.pos.saturating_sub(1),
            KeyCode::Right => self.pos = (self.pos + 1).min(self.input.len()),
            KeyCode::Home => self.pos = 0,
            KeyCode::End => self.pos = self.input.len(),
            KeyCode::PageUp => self.scroll += 8,
            KeyCode::PageDown => self.scroll = self.scroll.saturating_sub(8),
            KeyCode::Esc => self.scroll = 0,
            KeyCode::Enter => {
                let line: String = self.input.drain(..).collect();
                self.pos = 0;
                self.scroll = 0;
                let line = line.trim().to_string();
                if line.starts_with('/') && !line.starts_with("//") {
                    if let Err(e) = self.command(&line).await {
                        self.note(&format!("error: {e}"));
                    }
                } else if !line.is_empty() {
                    let t = if line.starts_with("//") { line[1..].to_string() } else { line };
                    self.send_text(t).await;
                }
            }
            _ => {}
        }
        false
    }

    fn switch(&mut self, d: i32) {
        let n = self.convos.len() as i32;
        self.cur = ((self.cur as i32 + d).rem_euclid(n)) as usize;
        self.convos[self.cur].unread = 0;
        self.scroll = 0;
    }

    async fn send_text(&mut self, text: String) {
        let text: String = text.chars().take(MAX_TEXT).collect();
        let Some(key) = self.convos[self.cur].key.clone() else {
            self.note("open a chat first (/help)");
            return;
        };
        match self.out_for(&key) {
            Ok(out) => match out.emit(Kind::Text(text.clone()), true, false).await {
                Ok(n) => {
                    self.mark(n);
                    self.push(&key, "you", &text, false);
                }
                Err(e) => self.note(&format!("error: {e}")),
            },
            Err(e) => {
                if let Key::Dm(pk) = &key {
                    // not connected yet: dial and queue
                    if let (Some(addr), Ok(f)) = (self.addr_of(pk), enc(&Peer::Text(text.clone()))) {
                        self.pending.entry(*pk).or_default().push(f);
                        self.dial(*pk, addr);
                        self.push(&key, "you", &format!("{text}  (queued)"), false);
                        return;
                    }
                }
                self.note(&format!("error: {e}"));
            }
        }
    }

    fn addr_of(&self, pk: &[u8; 32]) -> Option<String> {
        let h = hex(pk);
        self.vault.contacts.iter().find(|c| c.pk == h).and_then(|c| c.addr.clone())
    }

    // ------------------------------------------------------------ commands

    async fn command(&mut self, line: &str) -> Result<()> {
        let a: Vec<&str> = line[1..].split_whitespace().collect();
        let Some(cmd) = a.first() else { return Ok(()) };
        match *cmd {
            "help" => {
                for l in HELP {
                    self.note(l);
                }
            }
            "me" => {
                let addr = self.my_addr.clone().unwrap_or_else(|| "<your-address>:PORT".into());
                self.note(&format!("ID: {}", hex(&self.ident.pk)));
                self.note(&format!("fingerprint: {}", fp(&self.ident.pk)));
                self.note(&format!("share this invite: {}@{}", hex(&self.ident.pk), addr));
                if let Some(p) = self.listening {
                    self.note(&format!("listening on port {p}"));
                }
            }
            "tz" => {
                self.vault.tz = a.get(1).ok_or_else(|| anyhow!("usage: /tz <minutes>"))?.parse()?;
                self.save();
            }
            "contacts" => {
                let l: Vec<String> = self
                    .vault
                    .contacts
                    .iter()
                    .map(|c| format!("{} — {}{}", c.name, unhex32(&c.pk).map(|p| fp(&p)).unwrap_or_default(), c.addr.as_ref().map(|x| format!(" @ {x}")).unwrap_or_default()))
                    .collect();
                for x in l {
                    self.note(&x);
                }
            }
            "add" => {
                let (name, inv) = (a.get(1), a.get(2));
                let (Some(name), Some(inv)) = (name, inv) else { bail!("usage: /add <name> <id[@host:port]>") };
                if !valid_name(name) {
                    bail!("names: letters, digits, - and _ (max 24)");
                }
                let (pk, addr) = split_invite(inv)?;
                if pk == self.ident.pk {
                    bail!("that's you");
                }
                if self.vault.contacts.iter().any(|c| c.name.eq_ignore_ascii_case(name) || c.pk == hex(&pk)) {
                    bail!("contact already exists");
                }
                let dial_to = addr.clone();
                self.vault.contacts.push(Contact { name: name.to_string(), pk: hex(&pk), addr, state: 1 });
                self.save();
                if let Some(ad) = dial_to {
                    self.dial(pk, ad);
                }
                self.note(&format!("added {name}. Verify this fingerprint with them over a trusted channel: {}", fp(&pk)));
                self.idx_of(&Key::Dm(pk));
            }
            "dm" => {
                let pk = self.contact_pk(a.get(1).ok_or_else(|| anyhow!("usage: /dm <name>"))?).ok_or_else(|| anyhow!("no such contact"))?;
                let i = self.idx_of(&Key::Dm(pk));
                self.cur = i;
                self.convos[i].unread = 0;
                match self.addr_of(&pk) {
                    Some(ad) => self.dial(pk, ad),
                    None => self.note("no address saved — they must connect to you (they need your invite from /me)"),
                }
            }
            "group" => match a.get(1).copied() {
                Some("new") => {
                    let name = a.get(2).ok_or_else(|| anyhow!("usage: /group new <name> [star]"))?;
                    let star = a.get(3) == Some(&"star");
                    let gid: [u8; 16] = rand_bytes();
                    let key: [u8; 32] = rand_bytes();
                    self.vault.groups.push(GroupRec {
                        gid: hex(&gid),
                        name: clean(name).chars().take(32).collect(),
                        key: hex(&key),
                        star_host: star.then(|| hex(&self.ident.pk)),
                        members: vec![Member { pk: hex(&self.ident.pk), addr: self.my_addr.clone() }],
                    });
                    self.save();
                    let i = self.idx_of(&Key::Group(gid));
                    self.cur = i;
                    self.note(if star {
                        "star group created: you are the hub (members connect only to you; you still can't read content you don't hold the key for — everyone shares one key)"
                    } else {
                        "mesh group created: everyone links to everyone, no middleman"
                    });
                    self.note("now /group invite <contact>");
                }
                Some("invite") => {
                    let Some(Key::Group(gid)) = self.convos[self.cur].key.clone() else { bail!("open a group first") };
                    let name = a.get(2).ok_or_else(|| anyhow!("usage: /group invite <contact>"))?;
                    let pk = self.contact_pk(name).ok_or_else(|| anyhow!("no such contact"))?;
                    let g = self.group(&gid).ok_or_else(|| anyhow!("unknown group"))?;
                    let caddr = self.addr_of(&pk);
                    let linkid = *self.by_peer.get(&pk).ok_or_else(|| anyhow!("connect to them first (/dm {name})"))?;
                    // tell existing members first so they will accept the newcomer
                    if !g.members.iter().any(|m| m.pk == hex(&pk)) {
                        let out = self.out_for(&Key::Group(gid))?;
                        out.emit(Kind::Member { pk, addr: caddr.clone() }, false, false).await?;
                        if let Some(gr) = self.vault.groups.iter_mut().find(|x| x.gid == g.gid) {
                            gr.members.push(Member { pk: hex(&pk), addr: caddr });
                        }
                        self.save();
                    }
                    let g = self.group(&gid).ok_or_else(|| anyhow!("unknown group"))?;
                    let inv = GroupInv {
                        gid,
                        name: g.name.clone(),
                        key: unhex32(&g.key)?,
                        star_host: g.star_host.as_deref().and_then(|h| unhex32(h).ok()),
                        members: g.members.iter().filter_map(|m| unhex32(&m.pk).ok().map(|p| (p, m.addr.clone()))).collect(),
                    };
                    self.conns[&linkid].link.try_send(enc(&Peer::Invite(inv))?);
                    self.note(&format!("invite sent to {name}"));
                }
                _ => bail!("usage: /group new <name> [star] | /group invite <contact>"),
            },
            "gjoin" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /gjoin <n>"))?.parse()?;
                let (from, inv, used) = self.invites.get_mut(n.wrapping_sub(1)).ok_or_else(|| anyhow!("no such invite"))?;
                if *used {
                    bail!("already accepted");
                }
                *used = true;
                let (from, inv) = (*from, inv.clone());
                if self.group(&inv.gid).is_some() {
                    bail!("you are already in that group");
                }
                let mut members: Vec<Member> =
                    inv.members.iter().map(|(p, ad)| Member { pk: hex(p), addr: ad.clone() }).collect();
                if !members.iter().any(|m| m.pk == hex(&self.ident.pk)) {
                    members.push(Member { pk: hex(&self.ident.pk), addr: self.my_addr.clone() });
                }
                if !members.iter().any(|m| m.pk == hex(&from)) {
                    members.push(Member { pk: hex(&from), addr: None });
                }
                self.vault.groups.push(GroupRec {
                    gid: hex(&inv.gid),
                    name: clean(&inv.name).chars().take(32).collect(),
                    key: hex(&inv.key),
                    star_host: inv.star_host.map(|h| hex(&h)),
                    members,
                });
                self.save();
                let i = self.idx_of(&Key::Group(inv.gid));
                self.cur = i;
                self.convos[i].unread = 0;
                self.note("joined. connecting to members…");
                self.on_tick().await;
            }
            "server" => {
                if a.get(1) != Some(&"add") {
                    bail!("usage: /server add <name> <id@host:port>");
                }
                let (Some(name), Some(inv)) = (a.get(2), a.get(3)) else { bail!("usage: /server add <name> <id@host:port>") };
                let (pk, addr) = split_invite(inv)?;
                let addr = addr.ok_or_else(|| anyhow!("include @host:port"))?;
                if !valid_name(name) || self.vault.servers.iter().any(|s| s.name == *name) {
                    bail!("bad or duplicate server name");
                }
                self.vault.servers.push(Server { name: name.to_string(), pk: hex(&pk), addr });
                self.save();
                self.note(&format!("server {name} saved (fingerprint {}). Now /join {name} <channel>", fp(&pk)));
            }
            "join" => {
                let (Some(server), Some(chan)) = (a.get(1), a.get(2)) else { bail!("usage: /join <server> <channel> [passcode]") };
                let spk = self
                    .vault
                    .servers
                    .iter()
                    .find(|s| s.name == *server)
                    .and_then(|s| unhex32(&s.pk).ok())
                    .ok_or_else(|| anyhow!("unknown server"))?;
                let (server, chan) = (server.to_string(), chan.trim_start_matches('#').to_string());
                if self.vault.chans.iter().any(|c| c.server == server && c.name == chan) {
                    let k = Key::Chan(server.clone(), chan);
                    self.cur = self.idx_of(&k);
                    self.connect_server(&server);
                    return Ok(());
                }
                let (pass, fresh) = match a.get(3) {
                    Some(_) => (a[3..].join(""), false),
                    None => (kdf_pass(), true),
                };
                self.note("deriving channel key (heavy on purpose)…");
                let tx = self.loc.clone();
                let ch = chan.clone();
                tokio::task::spawn_blocking(move || {
                    let r = chan_key(&pass, &spk, &ch);
                    let _ = tx.send(match r {
                        Ok(k) => Local::ChanKey { server, chan: ch, key: *k, pass, fresh },
                        Err(e) => Local::Err(e.to_string()),
                    });
                });
            }
            "passcode" => {
                let Some(Key::Chan(s, c)) = self.convos[self.cur].key.clone() else { bail!("open a channel first") };
                let p = self.vault.chans.iter().find(|x| x.server == s && x.name == c).map(|x| x.pass.clone()).unwrap_or_default();
                self.note(&format!("passcode: {p}"));
            }
            "send" => {
                let path = line[1..].trim_start()[4..].trim().trim_matches('"').to_string();
                if path.is_empty() {
                    bail!("usage: /send <path>");
                }
                let key = self.convos[self.cur].key.clone().ok_or_else(|| anyhow!("open a chat first"))?;
                self.out_for(&key)?;
                let pb = PathBuf::from(&path);
                let md = std::fs::metadata(&pb)?;
                if !md.is_file() || md.len() > MAX_FILE {
                    bail!("not a regular file, or larger than 4 GiB");
                }
                let name = safe_name(&pb.file_name().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
                let tx = self.loc.clone();
                self.note("hashing file…");
                tokio::task::spawn_blocking(move || {
                    let r = (|| -> Result<[u8; 32]> {
                        let mut f = std::fs::File::open(&pb)?;
                        let mut h = Blake2s256::new();
                        let mut b = vec![0u8; 1 << 16];
                        loop {
                            let n = std::io::Read::read(&mut f, &mut b)?;
                            if n == 0 {
                                break;
                            }
                            h.update(&b[..n]);
                        }
                        Ok(h.finalize().into())
                    })();
                    let _ = tx.send(match r {
                        Ok(hash) => Local::Offer { key, path: pb, name, size: md.len(), hash },
                        Err(e) => Local::Err(e.to_string()),
                    });
                });
            }
            "request" => {
                let name = a.get(1).ok_or_else(|| anyhow!("usage: /request <name>"))?;
                let pk = self.contact_pk(name).ok_or_else(|| anyhow!("no such contact"))?;
                let hx = hex(&pk);
                let c = self.vault.contacts.iter_mut().find(|c| c.pk == hx).ok_or_else(|| anyhow!("no such contact"))?;
                if c.state == 0 {
                    bail!("already friends");
                }
                c.state = 2;
                let addr = c.addr.clone();
                self.save();
                if self.by_peer.contains_key(&pk) {
                    self.send_req(pk);
                } else if let Some(ad) = addr {
                    self.dial(pk, ad); // the request goes out as soon as the link is up
                }
                self.note("friend request sent");
            }
            "accept" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /accept <n> [name]"))?.parse()?;
                let r = self.vault.requests.get(n.wrapping_sub(1)).cloned().ok_or_else(|| anyhow!("no such request"))?;
                let pk = unhex32(&r.pk)?;
                let base = a.get(2).map(|s| s.to_string()).unwrap_or_else(|| r.prof.name.clone());
                let mut name: String = base.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-').take(20).collect();
                if name.is_empty() {
                    name = format!("f{}", &r.pk[..6]);
                }
                let mut uniq = name.clone();
                let mut i = 2;
                while self.vault.contacts.iter().any(|c| c.name.eq_ignore_ascii_case(&uniq)) {
                    uniq = format!("{name}{i}");
                    i += 1;
                }
                self.vault.requests.remove(n - 1);
                if let Some(c) = self.vault.contacts.iter_mut().find(|c| c.pk == r.pk) {
                    c.state = 0;
                } else {
                    self.vault.contacts.push(Contact { name: uniq, pk: r.pk.clone(), addr: r.addr.clone(), state: 0 });
                }
                self.vault.profiles.insert(r.pk.clone(), r.prof.clone());
                self.save();
                let i = self.idx_of(&Key::Dm(pk));
                self.cur = i;
                if self.by_peer.contains_key(&pk) {
                    self.send_to(pk, &Peer::Accept);
                    self.send_profile(pk);
                } else if let Some(ad) = r.addr {
                    self.dial(pk, ad); // Accept and profile are sent when the link comes up
                }
            }
            "decline" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /decline <n>"))?.parse()?;
                if n == 0 || n > self.vault.requests.len() {
                    bail!("no such request");
                }
                self.vault.requests.remove(n - 1);
                self.save();
            }
            "ttl" => {
                let secs: u32 = a.get(1).ok_or_else(|| anyhow!("usage: /ttl <seconds>"))?.parse()?;
                let key = self.convos[self.cur].key.clone().ok_or_else(|| anyhow!("open a chat first"))?;
                if secs == 0 {
                    self.vault.ttl.remove(&key_str(&key));
                } else {
                    self.vault.ttl.insert(key_str(&key), secs);
                }
                self.save();
                self.prune();
                self.note(&if secs == 0 { "messages are kept".to_string() } else { format!("messages in this chat now delete after {secs} s") });
            }
            "pset" => {
                let j = line[1..].trim_start()[4..].trim();
                let v: serde_json::Value = serde_json::from_str(j)?;
                let p = &mut self.vault.profile;
                if let Some(s) = v["name"].as_str() {
                    p.name = clean(s).chars().take(MAX_NAME).collect();
                }
                if let Some(s) = v["bio"].as_str() {
                    p.bio = clean(s).chars().take(MAX_BIO).collect();
                }
                if let Some(n) = v["color"].as_u64() {
                    p.color = if n == 0 { 0 } else { (n as u32) | 0xFF00_0000 };
                }
                if let Some(n) = v["font"].as_u64() {
                    p.font = n.min(8) as u8;
                }
                if let Some(n) = v["fx"].as_u64() {
                    p.fx = n.min(8) as u8;
                }
                self.save();
                self.broadcast_profile();
            }
            "pmedia" => {
                let rest = line[1..].trim_start()[6..].trim();
                let (slot, path) = rest.split_once(char::is_whitespace).unwrap_or((rest, ""));
                let path = path.trim().trim_matches('"').to_string();
                let (cap, video) = match slot {
                    "av" => (media::MAX_AVATAR, false),
                    "bn" => (media::MAX_BANNER, false),
                    "ef" => (media::MAX_EFFECT, true),
                    _ => bail!("usage: /pmedia av|bn|ef <path|->"),
                };
                if path.is_empty() {
                    bail!("usage: /pmedia av|bn|ef <path|->");
                }
                if path == "-" {
                    let p = &mut self.vault.profile;
                    match slot {
                        "av" => p.av = None,
                        "bn" => p.bn = None,
                        _ => p.ef = None,
                    }
                    self.save();
                    self.gc_media();
                    self.broadcast_profile();
                    return Ok(());
                }
                let tx = self.loc.clone();
                let slot = slot.to_string();
                tokio::task::spawn_blocking(move || {
                    let r = (|| -> std::result::Result<Vec<u8>, String> {
                        use std::io::Read;
                        let mut f = std::fs::File::open(&path).map_err(|e| e.to_string())?;
                        let mut buf = Vec::new();
                        Read::take(&mut f, cap as u64 + 1).read_to_end(&mut buf).map_err(|e| e.to_string())?;
                        media::prepare(buf, video, cap).map_err(|e| e.to_string())
                    })();
                    let _ = tx.send(Local::ProfMedia { slot, res: r });
                });
            }
            "get" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /get <n>"))?.parse()?;
                self.cmd_get(n).await?;
            }
            "files" => {
                let l: Vec<String> = self
                    .incoming
                    .iter()
                    .enumerate()
                    .map(|(i, f)| {
                        let st = match &f.st {
                            InSt::Offered => "offered".to_string(),
                            InSt::Recv { got, .. } => format!("receiving {}", human(*got)),
                            InSt::Done => "saved".into(),
                            InSt::Failed => "failed (/get to retry)".into(),
                        };
                        format!("{}. {} ({}) from {} — {st}", i + 1, safe_name(&f.offer.name), human(f.offer.size), self.name_of(&f.from))
                    })
                    .collect();
                if l.is_empty() {
                    self.note("no transfers");
                }
                for x in l {
                    self.note(&x);
                }
            }
            _ => bail!("unknown command, try /help"),
        }
        Ok(())
    }
}

fn unique(dir: &std::path::Path, name: &str) -> PathBuf {
    let p = dir.join(name);
    if !p.exists() {
        return p;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() => (s.to_string(), format!(".{e}")),
        _ => (name.to_string(), String::new()),
    };
    (1..)
        .map(|n| dir.join(format!("{stem}-{n}{ext}")))
        .find(|c| !c.exists())
        .unwrap_or(p)
}

async fn stream_file(path: PathBuf, fid: [u8; 16], out: Out) -> Result<()> {
    let mut f = tokio::fs::File::open(&path).await?;
    let size = f.metadata().await?.len();
    let total = if size == 0 { 1 } else { size.div_ceil(CHUNK as u64) };
    let mut buf = vec![0u8; CHUNK];
    for idx in 0..total {
        let n = if idx + 1 == total { (size - idx * CHUNK as u64) as usize } else { CHUNK };
        f.read_exact(&mut buf[..n]).await.map_err(|_| anyhow!("file changed while sending"))?;
        let c = Chunk { fid, idx: idx as u32, last: idx + 1 == total, data: buf[..n].to_vec() };
        out.emit(Kind::Chunk(c), false, true).await?;
    }
    Ok(())
}
