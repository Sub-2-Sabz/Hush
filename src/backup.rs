//! Backup and restore of a Hush home folder. std only.
//!
//! Everything in a backup is already encrypted by the vault key (vault, history, media),
//! so the file is useless without the email + password (+ key file). The restore side treats
//! the file as untrusted: fixed list of allowed names, size caps, nothing is written until
//! the whole file has been checked, and an existing vault is never overwritten.
use std::fs;
use std::io::{Read, Write};
use std::path::Path;

const MAGIC: &[u8; 4] = b"HBK1";
const MAX_TOTAL: u64 = 512 << 20;
const MAX_FILES: u32 = 20_000;

fn hex64(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// Only these names are ever packed or unpacked.
fn allowed(name: &str) -> bool {
    match name {
        "vault.bin" | "history.bin" | "account.json" => true,
        _ => name.strip_prefix("media/").and_then(|r| r.strip_suffix(".enc")).map(hex64).unwrap_or(false),
    }
}

fn list(home: &Path) -> Vec<String> {
    let mut v: Vec<String> = ["vault.bin", "history.bin", "account.json"].iter().filter(|n| home.join(n).is_file()).map(|s| s.to_string()).collect();
    if let Ok(rd) = fs::read_dir(home.join("media")) {
        for e in rd.flatten() {
            let n = format!("media/{}", e.file_name().to_string_lossy());
            if allowed(&n) && e.path().is_file() {
                v.push(n);
            }
        }
    }
    v
}

/// Write a backup of `home` to `out`. Returns the number of files.
pub fn pack(home: &Path, out: &Path) -> std::io::Result<usize> {
    let names = list(home);
    if !names.iter().any(|n| n == "vault.bin") {
        return Err(std::io::Error::new(std::io::ErrorKind::NotFound, "no vault to back up"));
    }
    let tmp = out.with_extension("part");
    let mut f = fs::File::create(&tmp)?;
    f.write_all(MAGIC)?;
    f.write_all(&(names.len() as u32).to_le_bytes())?;
    for n in &names {
        let d = fs::read(home.join(n))?;
        f.write_all(&(n.len() as u16).to_le_bytes())?;
        f.write_all(n.as_bytes())?;
        f.write_all(&(d.len() as u64).to_le_bytes())?;
        f.write_all(&d)?;
    }
    f.sync_all()?;
    drop(f);
    fs::rename(&tmp, out)?;
    Ok(names.len())
}

fn bad(m: &str) -> std::io::Error {
    std::io::Error::new(std::io::ErrorKind::InvalidData, m.to_string())
}

/// Restore `file` into `home`. `vault_ok` decides whether the vault bytes look right.
pub fn unpack(file: &Path, home: &Path, vault_ok: impl Fn(&[u8]) -> bool) -> std::io::Result<usize> {
    if home.join("vault.bin").exists() {
        return Err(bad("this device already has a vault"));
    }
    let size = fs::metadata(file)?.len();
    let mut f = fs::File::open(file)?;
    let mut m = [0u8; 4];
    f.read_exact(&mut m)?;
    if &m != MAGIC {
        return Err(bad("not a Hush backup"));
    }
    let mut b4 = [0u8; 4];
    f.read_exact(&mut b4)?;
    let count = u32::from_le_bytes(b4);
    if count == 0 || count > MAX_FILES {
        return Err(bad("bad backup"));
    }
    let mut items: Vec<(String, Vec<u8>)> = vec![];
    let (mut total, mut have_vault) = (0u64, false);
    for _ in 0..count {
        let mut b2 = [0u8; 2];
        f.read_exact(&mut b2)?;
        let nl = u16::from_le_bytes(b2) as usize;
        if nl == 0 || nl > 100 {
            return Err(bad("bad backup"));
        }
        let mut nb = vec![0u8; nl];
        f.read_exact(&mut nb)?;
        let name = String::from_utf8(nb).map_err(|_| bad("bad backup"))?;
        if !allowed(&name) || items.iter().any(|(n, _)| *n == name) {
            return Err(bad("unexpected file in backup"));
        }
        let mut b8 = [0u8; 8];
        f.read_exact(&mut b8)?;
        let len = u64::from_le_bytes(b8);
        total = total.saturating_add(len);
        if len > size || total > MAX_TOTAL {
            return Err(bad("backup is too large"));
        }
        let mut d = vec![0u8; len as usize];
        f.read_exact(&mut d)?;
        if name == "vault.bin" {
            if !vault_ok(&d) {
                return Err(bad("the vault in this backup is not valid"));
            }
            have_vault = true;
        }
        items.push((name, d));
    }
    if !have_vault {
        return Err(bad("backup has no vault"));
    }
    fs::create_dir_all(home.join("media"))?;
    // vault last, so a half-finished restore never leaves a vault without its data
    items.sort_by_key(|(n, _)| n == "vault.bin");
    for (n, d) in &items {
        let p = home.join(n);
        let t = p.with_extension("restoring");
        let mut o = fs::OpenOptions::new();
        o.write(true).create(true).truncate(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            o.mode(0o600);
        }
        let mut w = o.open(&t)?;
        w.write_all(d)?;
        w.sync_all()?;
        drop(w);
        fs::rename(&t, &p)?;
    }
    Ok(items.len())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn tmp(n: &str) -> std::path::PathBuf {
        let p = std::env::temp_dir().join(format!("hbk_{}_{}", n, std::process::id()));
        let _ = fs::remove_dir_all(&p);
        fs::create_dir_all(&p).unwrap();
        p
    }
    #[test]
    fn roundtrip_and_rules() {
        let a = tmp("a");
        fs::write(a.join("vault.bin"), b"HUSHvault").unwrap();
        fs::write(a.join("history.bin"), b"hist").unwrap();
        fs::write(a.join("lock.json"), b"secret").unwrap(); // never packed
        fs::create_dir_all(a.join("media")).unwrap();
        let h = "ab".repeat(32);
        fs::write(a.join("media").join(format!("{h}.enc")), b"m").unwrap();
        fs::write(a.join("media").join("evil.txt"), b"x").unwrap(); // never packed
        let out = a.join("b.hbk");
        assert_eq!(pack(&a, &out).unwrap(), 3);
        let b = tmp("b");
        assert_eq!(unpack(&out, &b, |v| v.starts_with(b"HUSH")).unwrap(), 3);
        assert_eq!(fs::read(b.join("vault.bin")).unwrap(), b"HUSHvault");
        assert!(!b.join("lock.json").exists());
        // never over an existing vault
        assert!(unpack(&out, &b, |_| true).is_err());
        // vault check, truncation, bad magic, traversal
        let c = tmp("c");
        assert!(unpack(&out, &c, |_| false).is_err());
        assert!(!c.join("vault.bin").exists());
        let raw = fs::read(&out).unwrap();
        for cut in [0, 3, 8, 20, raw.len() - 1] {
            let t = a.join("t.hbk");
            fs::write(&t, &raw[..cut]).unwrap();
            let d = tmp("d");
            assert!(unpack(&t, &d, |_| true).is_err(), "cut {cut}");
            assert!(!d.join("vault.bin").exists());
        }
        let mut evil = b"HBK1".to_vec();
        evil.extend(1u32.to_le_bytes());
        let name = b"../vault.bin";
        evil.extend((name.len() as u16).to_le_bytes());
        evil.extend(name);
        evil.extend(1u64.to_le_bytes());
        evil.push(0);
        let t = a.join("e.hbk");
        fs::write(&t, &evil).unwrap();
        assert!(unpack(&t, &tmp("e"), |_| true).is_err());
        assert!(allowed("media/".to_string().as_str()) == false && !allowed("media/../x.enc") && !allowed("a/vault.bin"));
    }
}
