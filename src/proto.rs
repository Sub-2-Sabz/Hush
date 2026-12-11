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
    /// Friend request: the sender's text-only profile and the address to reach them.
    Req { prof: Profile, addr: Option<String> },
    Accept,
    /// A friend's new address (after a reinstall or a new device).
    Addr(String),
    /// Sender's profile card (full for friends, text only for everyone else).
    Profile(Profile),
    /// Ask for one profile picture / banner / effect by hash.
    PGet { hash: [u8; 32] },
    PData { hash: [u8; 32], idx: u32, last: bool, data: Vec<u8> },
}

pub const MAX_NAME: usize = 32;
pub const MAX_BIO: usize = 200;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct MediaRef {
    pub hash: [u8; 32],
    pub size: u32,
}

/// What a person shows about themselves. Media travels separately, by hash.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct Profile {
    pub name: String,
    pub bio: String,
    pub color: u32,
    pub font: u8,
    pub fx: u8,
    pub av: Option<MediaRef>,
    pub bn: Option<MediaRef>,
    pub ef: Option<MediaRef>,
    /// Profile wallpaper (image or animation).
    pub wp: Option<MediaRef>,
    /// Custom avatar decoration (transparent image or animation).
    pub dc: Option<MediaRef>,
    /// Built-in avatar decoration, 0 = none.
    pub deco: u8,
    /// Second colour of the profile theme (0 = derive from `color`).
    pub c2: u32,
    /// Built-in profile theme preset, 0 = custom colours.
    pub ptheme: u8,
    /// How the profile card is drawn: 0 solid, 1 glass, 2 outline.
    pub card: u8,
}

impl Profile {
    /// All media slots, in a fixed order.
    pub fn refs(&self) -> [&Option<MediaRef>; 5] {
        [&self.av, &self.bn, &self.ef, &self.wp, &self.dc]
    }

    /// Text-only version: what strangers and pending friends may see.
    pub fn strip_media(&mut self) {
        self.av = None;
        self.bn = None;
        self.ef = None;
        self.wp = None;
        self.dc = None;
    }

    /// Everything from the wire is untrusted: clean text, clamp numbers, drop oversize media.
    pub fn sanitize(&mut self) {
        use crate::util::clean;
        self.name = clean(&self.name).chars().take(MAX_NAME).collect();
        self.bio = clean(&self.bio).chars().take(MAX_BIO).collect();
        if self.color != 0 {
            self.color |= 0xFF00_0000;
        }
        if self.font > 8 {
            self.font = 0;
        }
        if self.fx > 8 {
            self.fx = 0;
        }
        if self.deco > 24 {
            self.deco = 0;
        }
        if self.ptheme > 24 {
            self.ptheme = 0;
        }
        if self.card > 2 {
            self.card = 0;
        }
        if self.c2 != 0 {
            self.c2 |= 0xFF00_0000;
        }
        let ok = |m: &mut Option<MediaRef>, cap: usize| {
            if matches!(m, Some(r) if r.size == 0 || r.size as usize > cap) {
                *m = None;
            }
        };
        ok(&mut self.av, crate::media::MAX_AVATAR);
        ok(&mut self.bn, crate::media::MAX_BANNER);
        ok(&mut self.ef, crate::media::MAX_EFFECT);
        ok(&mut self.wp, crate::media::MAX_WALLPAPER);
        ok(&mut self.dc, crate::media::MAX_DECO);
    }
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
