use anyhow::{anyhow, bail, Result};
use argon2::{Algorithm, Argon2, Params, Version};
use blake2::{Blake2s256, Digest};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use rand::{rngs::OsRng, RngCore};
use zeroize::Zeroizing;

pub fn rand_bytes<const N: usize>() -> [u8; N] {
    let mut b = [0u8; N];
    OsRng.fill_bytes(&mut b);
    b
}

/// Argon2id with deliberately heavy settings (64 MiB, 3 passes).
pub fn kdf(secret: &[u8], salt: &[u8]) -> Result<Zeroizing<[u8; 32]>> {
    let p = Params::new(65536, 3, 1, Some(32)).map_err(|e| anyhow!("{e}"))?;
    let a = Argon2::new(Algorithm::Argon2id, Version::V0x13, p);
    let mut out = Zeroizing::new([0u8; 32]);
    a.hash_password_into(secret, salt, &mut *out)
        .map_err(|e| anyhow!("{e}"))?;
    Ok(out)
}

/// Channel key from a shared passcode. `scope` ties it to one server.
pub fn chan_key(pass: &str, scope: &[u8], name: &str) -> Result<Zeroizing<[u8; 32]>> {
    let mut h = Blake2s256::new();
    h.update(b"hush-chan-v1");
    h.update(scope);
    h.update(name.as_bytes());
    kdf(pass.trim().as_bytes(), &h.finalize())
}

/// XChaCha20-Poly1305 with a random 192-bit nonce. Output: nonce || ciphertext.
pub fn seal(key: &[u8; 32], aad: &[u8], pt: &[u8]) -> Result<Vec<u8>> {
    let c = XChaCha20Poly1305::new(Key::from_slice(key));
    let n: [u8; 24] = rand_bytes();
    let ct = c
        .encrypt(XNonce::from_slice(&n), Payload { msg: pt, aad })
        .map_err(|_| anyhow!("encrypt failed"))?;
    let mut out = n.to_vec();
    out.extend(ct);
    Ok(out)
}

pub fn open(key: &[u8; 32], aad: &[u8], blob: &[u8]) -> Result<Vec<u8>> {
    if blob.len() < 24 + 16 {
        bail!("short blob");
    }
    let c = XChaCha20Poly1305::new(Key::from_slice(key));
    c.decrypt(
        XNonce::from_slice(&blob[..24]),
        Payload { msg: &blob[24..], aad },
    )
    .map_err(|_| anyhow!("authentication failed"))
}

pub fn aad_for_group(gid: &[u8; 16]) -> Vec<u8> {
    [b"hush-grp-v1".as_slice(), gid].concat()
}

pub fn aad_for_chan(server: &[u8; 32], chan: &str) -> Vec<u8> {
    let mut h = Blake2s256::new();
    h.update(b"hush-ch-v1");
    h.update(server);
    h.update(chan.as_bytes());
    h.finalize().to_vec()
}
