//! hush-relay: a blind relay. It authenticates clients against an allowlist of
//! public keys and forwards opaque encrypted blobs between channel members.
//! It never holds a channel key, so it cannot read, forge or alter messages.
#![forbid(unsafe_code)]
use anyhow::{bail, Result};
use hush::ident::load_or_create_key;
use hush::net::{self, Allow, Ev, Link, Net};
use hush::proto::{dec, enc, C2S, S2C};
use hush::util::{data_dir, fp, hex, unhex32};
use std::collections::{HashMap, HashSet, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;
use tokio::net::TcpListener;
use tokio::sync::mpsc;

const HIST_MAX: usize = 200;
const HIST_BYTES: usize = 2 * 1024 * 1024;
const MAX_BLOB: usize = 50_000;

fn lines(p: &Path) -> Vec<String> {
    std::fs::read_to_string(p)
        .unwrap_or_default()
        .lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect()
}

fn allowed(p: &Path, pk: &[u8; 32]) -> bool {
    let h = hex(pk);
    lines(p).iter().any(|l| l.split_whitespace().next() == Some(h.as_str()))
}

fn valid_chan(c: &str) -> bool {
    !c.is_empty() && c.len() <= 32 && c.chars().all(|x| x.is_ascii_alphanumeric() || x == '-' || x == '_')
}

struct Conn {
    link: Link,
    joined: HashSet<String>,
    tokens: f64,
    last: Instant,
}

#[derive(Default)]
struct Chan {
    subs: HashSet<u64>,
    hist: VecDeque<Vec<u8>>,
    bytes: usize,
}

fn usage() {
    println!(
        "hush-relay [--dir DIR] <command>\n  init                    create keys and config\n  id                      print the relay's public ID\n  allow <id> [label]      let a client key connect\n  deny <id>               remove a client key\n  channel add|rm <name>   manage channels\n  list                    show allowlist and channels\n  run [--listen ADDR] [--tor]   start (default 0.0.0.0:7447)"
    );
}

#[tokio::main]
async fn main() -> Result<()> {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let mut dir = None;
    if let Some(i) = args.iter().position(|a| a == "--dir") {
        if i + 1 < args.len() {
            dir = Some(args.remove(i + 1));
        }
        args.remove(i);
    }
    let dir: PathBuf = data_dir(dir, "HUSH_RELAY_HOME", ".hush-relay");
    let (keyf, allowf, chanf) = (dir.join("relay.key"), dir.join("allow.txt"), dir.join("channels.txt"));
    let cmd = args.first().map(String::as_str).unwrap_or("");
    match cmd {
        "init" => {
            std::fs::create_dir_all(&dir)?;
            let id = load_or_create_key(&keyf)?;
            if !allowf.exists() {
                std::fs::write(&allowf, "# one client public ID per line, optional label after it\n")?;
            }
            if !chanf.exists() {
                std::fs::write(&chanf, "general\n")?;
            }
            println!("relay ID : {}\nfingerprint: {}\ndir      : {}", hex(&id.pk), fp(&id.pk), dir.display());
        }
        "id" => {
            let id = load_or_create_key(&keyf)?;
            println!("{}\n{}", hex(&id.pk), fp(&id.pk));
        }
        "allow" => {
            let Some(k) = args.get(1) else { bail!("usage: allow <id> [label]") };
            unhex32(k)?;
            let label = args[2..].join(" ");
            let mut s = std::fs::read_to_string(&allowf).unwrap_or_default();
            if !s.ends_with('\n') && !s.is_empty() {
                s.push('\n');
            }
            s.push_str(&format!("{} {}\n", k.to_lowercase(), label.replace('\n', " ")));
            std::fs::write(&allowf, s)?;
            println!("allowed {}", fp(&unhex32(k)?));
        }
        "deny" => {
            let Some(k) = args.get(1) else { bail!("usage: deny <id>") };
            let k = k.to_lowercase();
            let s: Vec<String> = std::fs::read_to_string(&allowf)?
                .lines()
                .filter(|l| l.split_whitespace().next() != Some(k.as_str()))
                .map(String::from)
                .collect();
            std::fs::write(&allowf, s.join("\n") + "\n")?;
            println!("removed (existing sessions end when they reconnect)");
        }
        "channel" => {
            let (Some(op), Some(n)) = (args.get(1), args.get(2)) else { bail!("usage: channel add|rm <name>") };
            if !valid_chan(n) {
                bail!("channel names: letters, digits, - and _ (max 32)");
            }
            let mut cur = lines(&chanf);
            cur.retain(|c| c != n);
            if op == "add" {
                cur.push(n.clone());
            }
            std::fs::write(&chanf, cur.join("\n") + "\n")?;
            println!("channels: {}", cur.join(", "));
        }
        "list" => {
            println!("allowed:\n  {}\nchannels:\n  {}", lines(&allowf).join("\n  "), lines(&chanf).join("\n  "));
        }
        "run" => {
            let ident = Arc::new(load_or_create_key(&keyf).map_err(|_| anyhow::anyhow!("run `init` first"))?);
            let mut listen = "0.0.0.0:7447".to_string();
            if let Some(i) = args.iter().position(|a| a == "--listen") {
                if let Some(v) = args.get(i + 1) {
                    listen = v.clone();
                }
            }
            let l = TcpListener::bind(&listen).await?;
            let port = l.local_addr()?.port();
            println!("relay {} listening on {listen}", fp(&ident.pk));
            println!("clients add it with:  /server add <name> {}@<host>:{port}", hex(&ident.pk));
            let _tor = if args.iter().any(|a| a == "--tor") {
                let t = net::start_tor(&dir.join("tor"), port, true).await?;
                println!("onion: {}@{}", hex(&ident.pk), t.onion);
                Some(t)
            } else {
                None
            };
            let (tx, rx) = mpsc::channel(1024);
            let netc = Net::new(ident, tx);
            let af = allowf.clone();
            let allow: Allow = Arc::new(move |pk| allowed(&af, pk));
            tokio::spawn(net::serve(l, netc, allow));
            tokio::select! {
                _ = relay_loop(rx, chanf) => {}
                _ = tokio::signal::ctrl_c() => println!("bye"),
            }
        }
        _ => usage(),
    }
    Ok(())
}

async fn relay_loop(mut rx: mpsc::Receiver<Ev>, chanf: PathBuf) {
    let mut conns: HashMap<u64, Conn> = HashMap::new();
    let mut chans: HashMap<String, Chan> = HashMap::new();
    while let Some(ev) = rx.recv().await {
        match ev {
            Ev::Up { id, link, .. } => {
                conns.insert(id, Conn { link, joined: HashSet::new(), tokens: 100.0, last: Instant::now() });
            }
            Ev::Fail { .. } => {}
            Ev::Down { id } => {
                if let Some(c) = conns.remove(&id) {
                    for ch in c.joined {
                        if let Some(x) = chans.get_mut(&ch) {
                            x.subs.remove(&id);
                        }
                    }
                }
            }
            Ev::Frame { id, data } => {
                let Ok(msg) = dec::<C2S>(&data) else {
                    conns.remove(&id);
                    continue;
                };
                let Some(c) = conns.get_mut(&id) else { continue };
                match msg {
                    C2S::Join(name) => {
                        if !valid_chan(&name) || !lines(&chanf).contains(&name) || c.joined.len() >= 64 {
                            reply(c, S2C::Err(format!("no such channel: {name}")));
                            continue;
                        }
                        c.joined.insert(name.clone());
                        let ch = chans.entry(name.clone()).or_default();
                        ch.subs.insert(id);
                        reply(c, S2C::Joined(name.clone()));
                        for b in &ch.hist {
                            reply(c, S2C::Deliver { chan: name.clone(), blob: b.clone() });
                        }
                    }
                    C2S::Publish { chan, keep, blob } => {
                        // token bucket: burst 100, 30 msgs/s sustained
                        let now = Instant::now();
                        c.tokens = (c.tokens + now.duration_since(c.last).as_secs_f64() * 30.0).min(100.0);
                        c.last = now;
                        if c.tokens < 1.0 || blob.len() > MAX_BLOB || !c.joined.contains(&chan) {
                            continue;
                        }
                        c.tokens -= 1.0;
                        let Some(ch) = chans.get_mut(&chan) else { continue };
                        if keep {
                            ch.bytes += blob.len();
                            ch.hist.push_back(blob.clone());
                            while ch.hist.len() > HIST_MAX || ch.bytes > HIST_BYTES {
                                match ch.hist.pop_front() {
                                    Some(o) => ch.bytes -= o.len(),
                                    None => break,
                                }
                            }
                        }
                        let out = enc(&S2C::Deliver { chan: chan.clone(), blob }).unwrap_or_default();
                        let mut dead = vec![];
                        for s in ch.subs.iter().filter(|s| **s != id) {
                            if let Some(t) = conns.get(s) {
                                if !t.link.try_send(out.clone()) {
                                    dead.push(*s);
                                }
                            }
                        }
                        for d in dead {
                            conns.remove(&d); // too slow: cut it loose
                        }
                    }
                }
            }
        }
    }
}

fn reply(c: &Conn, m: S2C) {
    if let Ok(b) = enc(&m) {
        let _ = c.link.try_send(b);
    }
}
