//! Optional LAN discovery: a tiny UDP broadcast beacon. It carries only a
//! rotating 8-byte tag derived from your key, so only people who already hold
//! your public key can recognise it. A forged beacon can only make a client
//! dial an address; the Noise handshake then fails without the right key.
use crate::app::Local;
use blake2::{Blake2s256, Digest};
use hush::util::now;
use std::collections::HashSet;
use std::sync::{Arc, RwLock};
use std::time::Duration;
use tokio::net::UdpSocket;
use tokio::sync::mpsc::UnboundedSender;

const PORT: u16 = 47474;

fn tag(pk: &[u8; 32], hour: u64) -> [u8; 8] {
    let mut h = Blake2s256::new();
    h.update(b"hush-lan-v1");
    h.update(pk);
    h.update(hour.to_le_bytes());
    let mut t = [0u8; 8];
    t.copy_from_slice(&h.finalize()[..8]);
    t
}

pub fn spawn(me: [u8; 32], port: u16, known: Arc<RwLock<HashSet<[u8; 32]>>>, tx: UnboundedSender<Local>) {
    tokio::spawn(async move {
        let sock = match UdpSocket::bind(("0.0.0.0", PORT)).await {
            Ok(s) => s,
            Err(e) => {
                let _ = tx.send(Local::Err(format!("LAN discovery unavailable: {e}")));
                return;
            }
        };
        let _ = sock.set_broadcast(true);
        let mut tick = tokio::time::interval(Duration::from_secs(5));
        let mut buf = [0u8; 64];
        loop {
            tokio::select! {
                _ = tick.tick() => {
                    let mut p = b"HSHB".to_vec();
                    p.extend(tag(&me, now() / 3600));
                    p.extend(port.to_be_bytes());
                    let _ = sock.send_to(&p, ("255.255.255.255", PORT)).await;
                }
                r = sock.recv_from(&mut buf) => {
                    let Ok((n, src)) = r else { continue };
                    if n != 14 || &buf[..4] != b"HSHB" { continue }
                    let t: [u8; 8] = buf[4..12].try_into().unwrap_or([0; 8]);
                    let their_port = u16::from_be_bytes([buf[12], buf[13]]);
                    let hour = now() / 3600;
                    let list: Vec<[u8; 32]> = known.read().map(|s| s.iter().copied().collect()).unwrap_or_default();
                    for pk in list {
                        if (hour.saturating_sub(1)..=hour + 1).any(|h| tag(&pk, h) == t) {
                            let _ = tx.send(Local::Lan { pk, addr: format!("{}:{their_port}", src.ip()) });
                        }
                    }
                }
            }
        }
    });
}
