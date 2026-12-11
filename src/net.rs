//! Secure links: Noise_XX over TCP, mutual auth via Ed25519 identities,
//! allowlist enforced before any application byte, optional Tor transport.
use crate::ident::{verify, Ident};
use crate::util::{pad, unpad};
use anyhow::{anyhow, bail, Result};
use snow::{HandshakeState, StatelessTransportState};
use std::net::IpAddr;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU16, AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::tcp::OwnedReadHalf;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, OwnedSemaphorePermit, Semaphore};
use tokio::time::{interval, timeout};

const PARAMS: &str = "Noise_XX_25519_ChaChaPoly_BLAKE2s";
const BIND: &[u8] = b"hush-bind-v1";
pub const MAX_APP: usize = 60_000;
const IDLE: Duration = Duration::from_secs(90);

#[derive(Clone)]
pub struct Link {
    tx: mpsc::Sender<Vec<u8>>,
}

impl Link {
    /// Wait for queue space (use for bulk transfers).
    pub async fn send(&self, d: Vec<u8>) -> Result<()> {
        if d.len() > MAX_APP {
            bail!("frame too large");
        }
        self.tx.send(d).await.map_err(|_| anyhow!("link closed"))
    }
    /// Never blocks; false if the peer is too slow or gone.
    pub fn try_send(&self, d: Vec<u8>) -> bool {
        d.len() <= MAX_APP && self.tx.try_send(d).is_ok()
    }
}

pub enum Ev {
    Up { id: u64, peer: [u8; 32], link: Link, inbound: bool },
    Frame { id: u64, data: Vec<u8> },
    Down { id: u64 },
    Fail { peer: [u8; 32], why: String },
}

pub type Allow = Arc<dyn Fn(&[u8; 32]) -> bool + Send + Sync>;

#[derive(Clone)]
pub struct Net {
    pub ident: Arc<Ident>,
    pub ev: mpsc::Sender<Ev>,
    pub next: Arc<AtomicU64>,
    /// 0 = no Tor SOCKS port yet.
    pub socks: Arc<AtomicU16>,
    /// When set, never connect outside Tor (except private LAN addresses).
    pub tor_only: Arc<AtomicBool>,
}

impl Net {
    pub fn new(ident: Arc<Ident>, ev: mpsc::Sender<Ev>) -> Self {
        Net {
            ident,
            ev,
            next: Arc::new(AtomicU64::new(1)),
            socks: Arc::new(AtomicU16::new(0)),
            tor_only: Arc::new(AtomicBool::new(false)),
        }
    }
}

pub async fn serve(l: TcpListener, net: Net, allow: Allow) {
    let gate = Arc::new(Semaphore::new(48));
    loop {
        let Ok((s, _)) = l.accept().await else {
            tokio::time::sleep(Duration::from_millis(100)).await;
            continue;
        };
        // Too many half-open handshakes: silently drop the newcomer.
        let Ok(permit) = gate.clone().try_acquire_owned() else {
            continue;
        };
        let _ = s.set_nodelay(true);
        let (n, a) = (net.clone(), allow.clone());
        tokio::spawn(async move {
            let _ = run(s, n, Some(a), None, Some(permit)).await;
        });
    }
}

pub async fn dial(addr: String, net: Net, expect: [u8; 32]) {
    let n2 = net.clone();
    let r = async {
        let s = connect(&addr, &net).await?;
        run(s, net, None, Some(expect), None).await
    }
    .await;
    if let Err(e) = r {
        let _ = n2.ev.send(Ev::Fail { peer: expect, why: e.to_string() }).await;
    }
}

fn is_private(host: &str) -> bool {
    match host.parse::<IpAddr>() {
        Ok(IpAddr::V4(a)) => a.is_private() || a.is_loopback() || a.is_link_local(),
        Ok(IpAddr::V6(a)) => a.is_loopback() || (a.segments()[0] & 0xfe00) == 0xfc00,
        Err(_) => false,
    }
}

async fn connect(addr: &str, net: &Net) -> Result<TcpStream> {
    let (host, port) = addr
        .rsplit_once(':')
        .ok_or_else(|| anyhow!("address must be host:port"))?;
    let port: u16 = port.parse()?;
    let host = host.trim_matches(|c| c == '[' || c == ']');
    let sp = net.socks.load(Ordering::Relaxed);
    let s = if is_private(host) || (sp == 0 && !net.tor_only.load(Ordering::Relaxed)) {
        timeout(Duration::from_secs(15), TcpStream::connect((host, port))).await??
    } else if sp == 0 {
        bail!("Tor is not ready yet");
    } else {
        socks5(sp, host, port).await?
    };
    s.set_nodelay(true)?;
    Ok(s)
}

async fn socks5(sp: u16, host: &str, port: u16) -> Result<TcpStream> {
    timeout(Duration::from_secs(90), async {
        let mut s = TcpStream::connect(("127.0.0.1", sp)).await?;
        s.write_all(&[5, 1, 0]).await?;
        let mut r = [0u8; 2];
        s.read_exact(&mut r).await?;
        if r != [5, 0] {
            bail!("socks handshake refused");
        }
        if host.len() > 255 {
            bail!("host too long");
        }
        let mut q = vec![5, 1, 0, 3, host.len() as u8];
        q.extend(host.as_bytes());
        q.extend(port.to_be_bytes());
        s.write_all(&q).await?;
        let mut h = [0u8; 4];
        s.read_exact(&mut h).await?;
        if h[1] != 0 {
            bail!("tor could not reach host (code {})", h[1]);
        }
        let skip = match h[3] {
            1 => 6,
            4 => 18,
            3 => {
                let mut l = [0u8; 1];
                s.read_exact(&mut l).await?;
                l[0] as usize + 2
            }
            _ => bail!("bad socks reply"),
        };
        let mut junk = vec![0u8; skip];
        s.read_exact(&mut junk).await?;
        Ok::<_, anyhow::Error>(s)
    })
    .await?
}

async fn hs_send(s: &mut TcpStream, st: &mut HandshakeState, payload: &[u8]) -> Result<()> {
    let mut b = vec![0u8; 2048];
    let n = st.write_message(payload, &mut b)?;
    let mut f = (n as u16).to_be_bytes().to_vec();
    f.extend(&b[..n]);
    s.write_all(&f).await?;
    Ok(())
}

async fn hs_recv(s: &mut TcpStream, st: &mut HandshakeState) -> Result<Vec<u8>> {
    let mut l = [0u8; 2];
    s.read_exact(&mut l).await?;
    let n = u16::from_be_bytes(l) as usize;
    if n > 2048 {
        bail!("oversized handshake");
    }
    let mut m = vec![0u8; n];
    s.read_exact(&mut m).await?;
    let mut out = vec![0u8; 2048];
    let k = st.read_message(&m, &mut out)?;
    out.truncate(k);
    Ok(out)
}

fn check_bind(hs: &HandshakeState, p: &[u8]) -> Result<[u8; 32]> {
    let rs = hs.get_remote_static().ok_or_else(|| anyhow!("no static key"))?;
    if p.len() != 96 {
        bail!("bad identity proof");
    }
    let pk: [u8; 32] = p[..32].try_into()?;
    if !verify(&pk, &[BIND, rs].concat(), &p[32..]) {
        bail!("identity proof did not verify");
    }
    Ok(pk)
}

async fn handshake(
    s: &mut TcpStream,
    id: &Ident,
    init: bool,
    expect: Option<[u8; 32]>,
    allow: Option<Allow>,
) -> Result<(StatelessTransportState, [u8; 32])> {
    // Fresh Noise static key per connection; the Ed25519 key vouches for it.
    let b = snow::Builder::new(PARAMS.parse()?);
    let kp = b.generate_keypair()?;
    let mut hs = if init {
        b.local_private_key(&kp.private).build_initiator()?
    } else {
        b.local_private_key(&kp.private).build_responder()?
    };
    let mut bind = id.pk.to_vec();
    bind.extend(id.sign(&[BIND, &kp.public[..]].concat()));
    let peer;
    if init {
        hs_send(s, &mut hs, &[]).await?;
        let p = hs_recv(s, &mut hs).await?;
        peer = check_bind(&hs, &p)?;
        if Some(peer) != expect {
            bail!("remote identity is not the one you expected");
        }
        hs_send(s, &mut hs, &bind).await?;
    } else {
        hs_recv(s, &mut hs).await?;
        hs_send(s, &mut hs, &bind).await?;
        let p = hs_recv(s, &mut hs).await?;
        peer = check_bind(&hs, &p)?;
        let ok = allow.map(|f| f(&peer)).unwrap_or(false);
        if !ok {
            bail!("peer not allowed");
        }
    }
    if !hs.is_handshake_finished() {
        bail!("handshake incomplete");
    }
    Ok((hs.into_stateless_transport_mode()?, peer))
}

async fn read_frame(r: &mut OwnedReadHalf, buf: &mut [u8]) -> Result<usize> {
    let mut l = [0u8; 2];
    r.read_exact(&mut l).await?;
    let n = u16::from_be_bytes(l) as usize;
    if n < 16 {
        bail!("short frame");
    }
    r.read_exact(&mut buf[..n]).await?;
    Ok(n)
}

async fn run(
    mut s: TcpStream,
    net: Net,
    allow: Option<Allow>,
    expect: Option<[u8; 32]>,
    permit: Option<OwnedSemaphorePermit>,
) -> Result<()> {
    let inbound = allow.is_some();
    let (ts, peer) = timeout(
        Duration::from_secs(10),
        handshake(&mut s, &net.ident, !inbound, expect, allow),
    )
    .await
    .map_err(|_| anyhow!("handshake timed out"))??;
    drop(permit);

    let id = net.next.fetch_add(1, Ordering::Relaxed);
    let ts = Arc::new(ts);
    let (tx, mut rx) = mpsc::channel::<Vec<u8>>(256);
    let (mut rd, mut wr) = s.into_split();
    net.ev
        .send(Ev::Up { id, peer, link: Link { tx }, inbound })
        .await?;

    let t2 = ts.clone();
    let mut writer = tokio::spawn(async move {
        let mut n: u64 = 0;
        let mut tick = interval(Duration::from_secs(25));
        tick.tick().await;
        loop {
            let plain = tokio::select! {
                m = rx.recv() => match m {
                    Some(d) => { let mut v = Vec::with_capacity(d.len() + 1); v.push(1u8); v.extend(d); v }
                    None => return,
                },
                _ = tick.tick() => vec![0u8],
            };
            let pt = pad(plain);
            let mut out = vec![0u8; pt.len() + 16];
            let Ok(k) = t2.write_message(n, &pt, &mut out) else {
                return;
            };
            n += 1;
            let mut f = Vec::with_capacity(k + 2);
            f.extend((k as u16).to_be_bytes());
            f.extend(&out[..k]);
            if wr.write_all(&f).await.is_err() {
                return;
            }
        }
    });

    let mut n: u64 = 0;
    let mut buf = vec![0u8; 65535];
    let mut pt = vec![0u8; 65535];
    loop {
        let len = tokio::select! {
            r = timeout(IDLE, read_frame(&mut rd, &mut buf)) => match r {
                Ok(Ok(l)) => l,
                _ => break,
            },
            _ = &mut writer => break,
        };
        let Ok(k) = ts.read_message(n, &buf[..len], &mut pt) else {
            break;
        };
        n += 1;
        let Some(p) = unpad(pt[..k].to_vec()) else {
            break;
        };
        match p.first() {
            Some(0) => {}
            Some(1) => {
                if net.ev.send(Ev::Frame { id, data: p[1..].to_vec() }).await.is_err() {
                    break;
                }
            }
            _ => break,
        }
    }
    writer.abort();
    let _ = net.ev.send(Ev::Down { id }).await;
    Ok(())
}

// ---------------------------------------------------------------- Tor

pub struct Tor {
    pub socks: u16,
    /// Empty when hosting is off (outbound-only).
    pub onion: String,
    _child: tokio::process::Child,
}

fn q(p: &Path) -> String {
    format!("\"{}\"", p.display().to_string().replace('\\', "/"))
}

fn on_path(name: &str) -> Option<std::path::PathBuf> {
    std::env::split_paths(&std::env::var_os("PATH")?)
        .map(|d| d.join(name))
        .find(|p| p.is_file())
}

/// Find the Tor program that ships inside the app package (Arti), falling back to a system `tor`.
fn find_tor_bin() -> Option<std::path::PathBuf> {
    use std::path::PathBuf;
    if let Some(p) = std::env::var_os("HUSH_TOR_BIN").map(PathBuf::from) {
        if p.is_file() {
            return Some(p);
        }
    }
    let ext = if cfg!(windows) { ".exe" } else { "" };
    let mut dirs: Vec<PathBuf> = vec![];
    if let Some(d) = std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.to_path_buf())) {
        dirs.push(d.clone());
        dirs.push(d.join("lib"));
        dirs.push(d.join("..").join("lib"));
    }
    // Android: libarti.so is extracted beside our own libhush_core.so
    if let Ok(maps) = std::fs::read_to_string("/proc/self/maps") {
        for l in maps.lines() {
            if let Some(i) = l.find('/') {
                let p = Path::new(&l[i..]);
                if p.file_name().map(|n| n == "libhush_core.so").unwrap_or(false) {
                    if let Some(d) = p.parent() {
                        dirs.push(d.to_path_buf());
                    }
                    break;
                }
            }
        }
    }
    for d in dirs {
        for n in [format!("arti{ext}"), "libarti.so".to_string(), format!("tor{ext}")] {
            let p = d.join(&n);
            if p.is_file() {
                return Some(p);
            }
        }
    }
    on_path(&format!("arti{ext}")).or_else(|| on_path(&format!("tor{ext}")))
}

fn find_onion(text: &str) -> Option<String> {
    text.split_whitespace()
        .map(|w| w.trim_matches(|c: char| !(c.is_ascii_alphanumeric() || c == '.')))
        .find(|w| w.ends_with(".onion") && w.len() == 62)
        .map(|w| w.to_string())
}

fn strip_ansi(t: &str) -> String {
    let mut o = String::new();
    let mut it = t.chars().peekable();
    while let Some(c) = it.next() {
        if c == '\x1b' {
            for d in it.by_ref() {
                if d.is_ascii_alphabetic() {
                    break;
                }
            }
        } else {
            o.push(c);
        }
    }
    o
}

/// The last few lines Tor wrote, so a failure can say why instead of just "did not start".
fn log_tail(p: &Path) -> String {
    let t = strip_ansi(&std::fs::read_to_string(p).unwrap_or_default());
    let l: Vec<&str> = t.lines().map(str::trim).filter(|l| !l.is_empty()).collect();
    let tail = l[l.len().saturating_sub(4)..].join(" | ");
    let n = tail.chars().count();
    tail.chars().skip(n.saturating_sub(320)).collect()
}

/// Wait until Tor listens, but give up early (with its own log) if the program already quit.
async fn wait_up(child: &mut tokio::process::Child, port: u16, secs: u64, log: &Path) -> Result<()> {
    for _ in 0..secs * 2 {
        if let Some(st) = child.try_wait()? {
            bail!("Tor stopped right after starting ({st}): {}", log_tail(log));
        }
        if TcpStream::connect(("127.0.0.1", port)).await.is_ok() {
            return Ok(());
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    bail!("Tor did not start listening in time: {}", log_tail(log))
}

/// Arti looks up its folders from HOME / XDG_*. Android apps have no HOME, which made Arti quit with
/// "unable to determine HOME directory". Give it folders inside Hush's own private data directory.
fn tor_env(cmd: &mut tokio::process::Command, dir: &Path) {
    let h = dir.join("home");
    for sub in ["", "data", "config", "cache", "state", "run"] {
        let _ = std::fs::create_dir_all(h.join(sub));
    }
    cmd.env("HOME", &h)
        .env("XDG_DATA_HOME", h.join("data"))
        .env("XDG_CONFIG_HOME", h.join("config"))
        .env("XDG_CACHE_HOME", h.join("cache"))
        .env("XDG_STATE_HOME", h.join("state"))
        .env("XDG_RUNTIME_DIR", h.join("run"));
}

/// Ask Arti for the onion address of our service. Returns the address, or why not.
async fn arti_onion(bin: &Path, cfgp: &Path, generate: bool, secs: u64) -> std::result::Result<String, String> {
    let mut why = String::new();
    let subs: [&str; 2] = ["onion-address", "onion-name"];
    for sub in subs {
        let mut c = tokio::process::Command::new(bin);
        c.arg("-c").arg(cfgp).args(["hss", "--nickname", "hush", sub]);
        if generate {
            c.arg("--generate=if-needed");
        }
        c.stdin(std::process::Stdio::null()).kill_on_drop(true);
        if let Some(d) = cfgp.parent() {
            tor_env(&mut c, d);
        }
        match timeout(Duration::from_secs(secs), c.output()).await {
            Ok(Ok(o)) => {
                let t = strip_ansi(&format!("{}{}", String::from_utf8_lossy(&o.stdout), String::from_utf8_lossy(&o.stderr)));
                if let Some(h) = find_onion(&t) {
                    return Ok(h);
                }
                why = t.lines().rev().map(str::trim).find(|l| !l.is_empty()).unwrap_or("").chars().take(200).collect();
            }
            Ok(Err(e)) => why = e.to_string(),
            Err(_) => why = "timed out".into(),
        }
    }
    Err(why)
}

/// Start the bundled Tor. `host`: also publish `port` as an onion service (experimental in Arti).
pub async fn start_tor(dir: &Path, port: u16, host: bool) -> Result<Tor> {
    tokio::fs::create_dir_all(dir).await?;
    let bin = find_tor_bin().ok_or_else(|| anyhow!("bundled Tor (arti) not found next to the app"))?;
    let is_arti = bin.file_name().map(|n| n.to_string_lossy().to_lowercase().contains("arti")).unwrap_or(false);
    let socks = {
        let l = std::net::TcpListener::bind("127.0.0.1:0")?;
        l.local_addr()?.port()
    };
    let quiet = std::process::Stdio::null;
    let logp = dir.join("tor.log");
    crate::util::write_private(&logp, b"")?;
    let to_log = || -> Result<std::process::Stdio> { Ok(std::fs::OpenOptions::new().append(true).open(&logp)?.into()) };
    if is_arti {
        let mut cfg = format!(
            "[proxy]\nsocks_listen = {socks}\n\n[storage]\ncache_dir = {}\nstate_dir = {}\n\n[logging]\nconsole = \"warn\"\n",
            q(&dir.join("cache")),
            q(&dir.join("state"))
        );
        // Android keeps app folders inside system folders that Arti's strict permission check rejects,
        // so Tor quit at once. The app folder is already private to Hush by the OS, so skip that check there.
        if cfg!(target_os = "android") {
            cfg.push_str("\n[storage.permissions]\ndangerously_trust_everyone = true\n");
        }
        if host {
            cfg.push_str(&format!("\n[onion_services.\"hush\"]\nproxy_ports = [[\"{port}\", \"127.0.0.1:{port}\"]]\n"));
        }
        let cfgp = dir.join("arti.toml");
        crate::util::write_private(&cfgp, cfg.as_bytes())?;
        // The onion address only depends on a key stored on disk, so make it now: the invite is
        // usable at once instead of after Tor has finished connecting.
        let mut early: Option<String> = None;
        let mut last_err = String::new();
        if host {
            match arti_onion(&bin, &cfgp, true, 60).await {
                Ok(h) => early = Some(format!("{h}:{port}")),
                Err(e) => last_err = e,
            }
        }
        let mut cmd = tokio::process::Command::new(&bin);
        cmd.args(["proxy", "-c"]).arg(&cfgp);
        tor_env(&mut cmd, dir);
        let mut child = cmd
            .stdin(quiet())
            .stdout(to_log()?)
            .stderr(to_log()?)
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| anyhow!("cannot start bundled Tor: {e}"))?;
        wait_up(&mut child, socks, 90, &logp).await?;
        if !host {
            return Ok(Tor { socks, onion: String::new(), _child: child });
        }
        if let Some(a) = early {
            return Ok(Tor { socks, onion: a, _child: child });
        }
        for _ in 0..40 {
            if let Some(st) = child.try_wait()? {
                bail!("Tor stopped ({st}): {}", log_tail(&logp));
            }
            match arti_onion(&bin, &cfgp, true, 15).await {
                Ok(h) => return Ok(Tor { socks, onion: format!("{h}:{port}"), _child: child }),
                Err(e) => last_err = e,
            }
            tokio::time::sleep(Duration::from_secs(3)).await;
        }
        bail!("Tor is running but no onion address could be made ({last_err}) {}", log_tail(&logp))
    }

    // classic C tor
    let hs = dir.join("onion");
    let mut rc = format!("DataDirectory {}\nSocksPort 127.0.0.1:{socks}\nSafeSocks 1\nAvoidDiskWrites 1\n", q(&dir.join("data")));
    if host {
        rc.push_str(&format!("HiddenServiceDir {}\nHiddenServicePort {port} 127.0.0.1:{port}\n", q(&hs)));
    }
    let rcp = dir.join("torrc");
    crate::util::write_private(&rcp, rc.as_bytes())?;
    let mut child = tokio::process::Command::new(&bin)
        .arg("-f")
        .arg(&rcp)
        .stdin(quiet())
        .stdout(to_log()?)
        .stderr(to_log()?)
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| anyhow!("cannot start tor: {e}"))?;
    if !host {
        wait_up(&mut child, socks, 90, &logp).await?;
        return Ok(Tor { socks, onion: String::new(), _child: child });
    }
    for _ in 0..240 {
        if let Ok(h) = tokio::fs::read_to_string(hs.join("hostname")).await {
            let h = h.trim().to_string();
            if h.ends_with(".onion") {
                return Ok(Tor { socks, onion: format!("{h}:{port}"), _child: child });
            }
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    bail!("tor did not produce an onion address in time")
}
