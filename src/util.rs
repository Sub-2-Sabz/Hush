use anyhow::{anyhow, bail, Result};
use blake2::{Blake2s256, Digest};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

pub fn unhex(s: &str) -> Result<Vec<u8>> {
    let s = s.trim();
    if s.len() % 2 != 0 || !s.is_ascii() {
        bail!("bad hex");
    }
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).map_err(|_| anyhow!("bad hex")))
        .collect()
}

pub fn unhex32(s: &str) -> Result<[u8; 32]> {
    unhex(s)?
        .try_into()
        .map_err(|_| anyhow!("expected 64 hex characters"))
}

pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Strip control and bidi-override characters from anything that came off the
/// wire before it touches the terminal (blocks escape-sequence injection).
pub fn clean(s: &str) -> String {
    s.chars()
        .filter(|c| {
            !c.is_control()
                && !matches!(*c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}' | '\u{200e}' | '\u{200f}')
        })
        .collect()
}

/// Short human-checkable fingerprint of a public key.
pub fn fp(pk: &[u8; 32]) -> String {
    let h = Blake2s256::digest(pk);
    hex(&h[..10])
        .as_bytes()
        .chunks(4)
        .map(|c| String::from_utf8_lossy(c).into_owned())
        .collect::<Vec<_>>()
        .join("-")
}

const BLOCK: usize = 256;

/// Pad to a multiple of 256 bytes so lengths leak less.
pub fn pad(mut v: Vec<u8>) -> Vec<u8> {
    v.push(0x80);
    while v.len() % BLOCK != 0 {
        v.push(0);
    }
    v
}

pub fn unpad(mut v: Vec<u8>) -> Option<Vec<u8>> {
    while v.last() == Some(&0) {
        v.pop();
    }
    if v.pop() == Some(0x80) {
        Some(v)
    } else {
        None
    }
}

pub fn data_dir(arg: Option<String>, env_name: &str, leaf: &str) -> PathBuf {
    if let Some(a) = arg {
        return a.into();
    }
    if let Ok(h) = std::env::var(env_name) {
        return h.into();
    }
    std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .map(PathBuf::from)
        .unwrap_or_else(|| ".".into())
        .join(leaf)
}

/// Write a file readable only by the owner, atomically.
pub fn write_private(path: &Path, data: &[u8]) -> Result<()> {
    use std::io::Write;
    let tmp = path.with_extension("tmp");
    let mut o = std::fs::OpenOptions::new();
    o.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        o.mode(0o600);
    }
    let mut f = o.open(&tmp)?;
    f.write_all(data)?;
    f.sync_all()?;
    drop(f);
    std::fs::rename(&tmp, path)?;
    Ok(())
}

/// Turn a remote-supplied file name into a safe local one.
pub fn safe_name(n: &str) -> String {
    let base = n.rsplit(['/', '\\']).next().unwrap_or("");
    let mut s: String = base
        .chars()
        .filter(|c| c.is_alphanumeric() || matches!(*c, '.' | '-' | '_' | ' '))
        .take(100)
        .collect();
    s = s.trim().trim_start_matches('.').to_string();
    if s.is_empty() {
        s = "file".into();
    }
    let stem = s.split('.').next().unwrap_or("").to_ascii_uppercase();
    let reserved = ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "LPT1", "LPT2", "LPT3"];
    if reserved.contains(&stem.as_str()) {
        s.insert(0, '_');
    }
    s
}

pub fn human(n: u64) -> String {
    let u = ["B", "KB", "MB", "GB", "TB"];
    let (mut v, mut i) = (n as f64, 0);
    while v >= 1024.0 && i < u.len() - 1 {
        v /= 1024.0;
        i += 1;
    }
    if i == 0 {
        format!("{n} B")
    } else {
        format!("{v:.1} {}", u[i])
    }
}
