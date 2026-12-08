use anyhow::Result;
use bincode::Options;
use serde::{de::DeserializeOwned, Deserialize, Serialize};

fn opts() -> impl Options {
    bincode::DefaultOptions::new().with_limit(65_536)
}

pub fn enc<T: Serialize>(v: &T) -> Result<Vec<u8>> {
    Ok(opts().serialize(v)?)
}

pub fn dec<T: DeserializeOwned>(b: &[u8]) -> Result<T> {
    Ok(opts().deserialize(b)?)
}

pub const CHUNK: usize = 32 * 1024;
pub const MAX_TEXT: usize = 4000;

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Offer {
    pub fid: [u8; 16],
    pub name: String,
    pub size: u64,
    pub hash: [u8; 32],
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Chunk {
    pub fid: [u8; 16],
    pub idx: u32,
    pub last: bool,
    pub data: Vec<u8>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct GroupInv {
    pub gid: [u8; 16],
    pub name: String,
    pub key: [u8; 32],
    pub star_host: Option<[u8; 32]>,
    pub members: Vec<([u8; 32], Option<String>)>,
}

/// Frames exchanged over a direct, Noise-secured peer link.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum Peer {
    Text(String),
    Offer(Offer),
    Get { fid: [u8; 16] },
    Chunk(Chunk),
    Invite(GroupInv),
    Sealed { gid: [u8; 16], blob: Vec<u8> },
}

/// What lives inside a group/channel blob after decryption.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum Kind {
    Text(String),
    Offer(Offer),
    Get { fid: [u8; 16], to: [u8; 32] },
    Chunk(Chunk),
    Member { pk: [u8; 32], addr: Option<String> },
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Inner {
    pub id: [u8; 16],
    pub ts: u64,
    pub from: [u8; 32],
    pub sig: Vec<u8>,
    pub kind: Kind,
}

/// Client -> relay.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum C2S {
    Join(String),
    Publish { chan: String, keep: bool, blob: Vec<u8> },
}

/// Relay -> client.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum S2C {
    Joined(String),
    Deliver { chan: String, blob: Vec<u8> },
    Err(String),
}

fn sig_msg(aad: &[u8], id: &[u8; 16], ts: u64, kind: &Kind) -> Result<Vec<u8>> {
    Ok([b"hush-msg-v1".as_slice(), aad, id, &ts.to_be_bytes(), &enc(kind)?].concat())
}

/// Sign, pad and encrypt one group/channel message.
pub fn mk_sealed(
    id: &crate::ident::Ident,
    key: &[u8; 32],
    aad: &[u8],
    kind: Kind,
) -> Result<Vec<u8>> {
    let mid: [u8; 16] = crate::crypto::rand_bytes();
    let ts = crate::util::now();
    let sig = id.sign(&sig_msg(aad, &mid, ts, &kind)?);
    let inner = Inner { id: mid, ts, from: id.pk, sig, kind };
    crate::crypto::seal(key, aad, &crate::util::pad(enc(&inner)?))
}

/// Decrypt and verify the sender's signature.
pub fn open_sealed(key: &[u8; 32], aad: &[u8], blob: &[u8]) -> Result<Inner> {
    let pt = crate::crypto::open(key, aad, blob)?;
    let pt = crate::util::unpad(pt).ok_or_else(|| anyhow::anyhow!("bad padding"))?;
    let i: Inner = dec(&pt)?;
    let m = sig_msg(aad, &i.id, i.ts, &i.kind)?;
    if !crate::ident::verify(&i.from, &m, &i.sig) {
        anyhow::bail!("bad signature");
    }
    Ok(i)
}
