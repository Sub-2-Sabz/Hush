//! C interface for the Hush GUI. Every call is cheap or runs on the caller's
//! thread; the network engine lives on its own tokio runtime.
use anyhow::{anyhow, bail, Result};
use blake2::{Blake2s256, Digest};
use hush::app::{App, Local};
use hush::crypto::{kdf, open, rand_bytes, seal};
use hush::ident::Store;
use hush::net::{self, Allow, Ev, Net};
use hush::util::{hex, now, unhex, write_private};
use serde_json::{json, Value};
use std::collections::HashSet;
use std::ffi::{c_char, CStr, CString};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::sync::{mpsc, Mutex as AMutex};

struct Core {
    rt: tokio::runtime::Runtime,
    app: Arc<AMutex<App>>,
}

static CORE: Mutex<Option<Arc<Core>>> = Mutex::new(None);
static VER: AtomicU64 = AtomicU64::new(1);
const MAX_PIN_TRIES: u64 = 10;

fn arg(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    // SAFETY: callers pass NUL-terminated strings (Dart's toNativeUtf8).
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

fn ret(s: String) -> *mut c_char {
    CString::new(s.replace('\0', "")).unwrap_or_default().into_raw()
}

fn reply(r: Result<Value>) -> *mut c_char {
    ret(match r {
        Ok(v) => v,
        Err(e) => json!({"ok": false, "error": e.to_string()}),
    }
    .to_string())
}

fn core() -> Option<Arc<Core>> {
    CORE.lock().ok().and_then(|g| g.clone())
}

#[no_mangle]
pub extern "C" fn hush_free(p: *mut c_char) {
    if !p.is_null() {
        // SAFETY: p came from `ret` above.
        drop(unsafe { CString::from_raw(p) });
    }
}

/// Email + password (+ optional key file) -> vault passphrase material.
#[no_mangle]
pub extern "C" fn hush_derive(email: *const c_char, password: *const c_char, keyfile: *const c_char) -> *mut c_char {
    reply((|| {
        let mut h = Blake2s256::new();
        h.update(b"hush-acct-v1");
        for part in [arg(email).trim().to_lowercase(), arg(password)] {
            h.update((part.len() as u32).to_le_bytes());
            h.update(part.as_bytes());
        }
        let kf = arg(keyfile);
        if !kf.is_empty() {
            let b = std::fs::read(&kf).map_err(|_| anyhow!("cannot read key file"))?;
            h.update([1u8]);
            h.update(Blake2s256::digest(&b));
        }
        Ok(json!({"ok": true, "pass": hex(&h.finalize())}))
    })())
}

/// tor: 0 off, 1 bundled Tor outbound-only, 2 bundled Tor + onion hosting, >=1024 external SOCKS port.
#[no_mangle]
pub extern "C" fn hush_open(home: *const c_char, pass: *const c_char, port: u16, tor: i32, lan: i32, addr: *const c_char) -> *mut c_char {
    reply(open_core(arg(home), arg(pass), port, tor, lan != 0, arg(addr)))
}

fn open_core(home: String, pass: String, port: u16, tor: i32, lan: bool, addr: String) -> Result<Value> {
    close_core();
    let dir = PathBuf::from(home);
    std::fs::create_dir_all(&dir)?;
    let (store, vault) = Store::open(&dir.join("vault.bin"), &pass)?;
    let ident = Arc::new(vault.ident()?);
    let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build()?;

    let (net_tx, mut net_rx) = mpsc::channel::<Ev>(1024);
    let (loc_tx, mut loc_rx) = mpsc::unbounded_channel::<Local>();
    let netc = Net::new(ident.clone(), net_tx);
    let allowed: Arc<RwLock<HashSet<[u8; 32]>>> = Arc::new(RwLock::new(HashSet::new()));
    let mut app = App::new(ident.clone(), vault, store, netc.clone(), dir.clone(), loc_tx.clone(), allowed.clone());
    if !addr.is_empty() {
        app.my_addr = Some(addr);
    }
    if tor != 0 {
        app.tor = true;
        netc.tor_only.store(true, Ordering::Relaxed);
    }
    if tor >= 1024 {
        netc.socks.store(tor as u16, Ordering::Relaxed);
    }

    let bind = if (tor == 1 || tor == 2) && !lan { "127.0.0.1" } else { "0.0.0.0" };
    if let Ok(l) = rt.block_on(TcpListener::bind((bind, port))) {
        app.listening = Some(port);
        let a2 = allowed.clone();
        // anyone with your address may connect; the app lets strangers send a friend request and nothing else
        let allow: Allow = Arc::new(move |_pk| { let _ = &a2; true });
        rt.spawn(net::serve(l, netc.clone(), allow));
    }
    if tor == 1 || tor == 2 {
        let (d, tx) = (dir.join("tor"), loc_tx.clone());
        rt.spawn(async move {
            match net::start_tor(&d, port, tor == 2).await {
                Ok(t) => {
                    let _ = tx.send(Local::Tor(Ok((t.socks, t.onion.clone()))));
                    std::future::pending::<()>().await;
                    drop(t);
                }
                Err(e) => {
                    let _ = tx.send(Local::Tor(Err(e.to_string())));
                }
            }
        });
    }
    if lan {
        let (pk, al, tx) = (ident.pk, allowed.clone(), loc_tx.clone());
        rt.spawn(async move { hush::lan::spawn(pk, port, al, tx) });
    }

    let id = hex(&ident.pk);
    let fp = hush::util::fp(&ident.pk);
    let app = Arc::new(AMutex::new(app));
    let a2 = app.clone();
    rt.spawn(async move {
        let mut tick = tokio::time::interval(Duration::from_secs(1));
        let mut n = 0u32;
        loop {
            tokio::select! {
                Some(e) = net_rx.recv() => { a2.lock().await.on_net(e).await; }
                Some(l) = loc_rx.recv() => { a2.lock().await.on_local(l).await; }
                _ = tick.tick() => {
                    n += 1;
                    if n % 5 == 0 && a2.lock().await.flush() { VER.fetch_add(1, Ordering::Relaxed); }
                    if n % 20 == 1 { a2.lock().await.on_tick().await; } else { continue; }
                }
            }
            VER.fetch_add(1, Ordering::Relaxed);
        }
    });
    if let Ok(mut g) = CORE.lock() {
        *g = Some(Arc::new(Core { rt, app }));
    }
    VER.fetch_add(1, Ordering::Relaxed);
    Ok(json!({"ok": true, "id": id, "fp": fp}))
}

fn close_core() {
    let old = CORE.lock().ok().and_then(|mut g| g.take());
    if let Some(c) = old {
        // save chat history before the engine goes away
        c.rt.block_on(async { c.app.lock().await.flush() });
        if let Ok(c) = Arc::try_unwrap(c) {
            c.rt.shutdown_background();
        }
    }
}

#[no_mangle]
pub extern "C" fn hush_close() {
    close_core();
}

/// Changes whenever anything visible changed; poll this, then call snapshot.
#[no_mangle]
pub extern "C" fn hush_version() -> u64 {
    VER.load(Ordering::Relaxed)
}

#[no_mangle]
pub extern "C" fn hush_snapshot() -> *mut c_char {
    match core() {
        Some(c) => ret(c.rt.block_on(async { c.app.lock().await.snapshot() })),
        None => ret("{}".into()),
    }
}

#[no_mangle]
pub extern "C" fn hush_submit(line: *const c_char) {
    if let Some(c) = core() {
        let l = arg(line);
        c.rt.block_on(async { c.app.lock().await.submit(&l).await });
        VER.fetch_add(1, Ordering::Relaxed);
    }
}

#[no_mangle]
pub extern "C" fn hush_select(i: u32) {
    if let Some(c) = core() {
        c.rt.block_on(async { c.app.lock().await.select(i as usize) });
        VER.fetch_add(1, Ordering::Relaxed);
    }
}

/// Decrypted profile picture / banner / effect (base64), only for known profiles.
#[no_mangle]
pub extern "C" fn hush_media(hash: *const c_char) -> *mut c_char {
    let h = arg(hash);
    let found = core().and_then(|c| c.rt.block_on(async { c.app.lock().await.media_b64(&h) }));
    ret(match found {
        Some(b) => json!({"ok": true, "b64": b}).to_string(),
        None => json!({"ok": false}).to_string(),
    })
}

// ------------------------------------------------------------ app lock

const MAX_LOCK_TRIES: u64 = 10;

/// Write an encrypted-at-rest backup of the vault folder to `out`.
#[no_mangle]
pub extern "C" fn hush_backup(home: *const c_char, out: *const c_char) -> *mut c_char {
    reply((|| {
        let n = hush::backup::pack(&PathBuf::from(arg(home)), &PathBuf::from(arg(out)))?;
        Ok(json!({"ok": true, "files": n}))
    })())
}

/// Restore a backup into an empty home folder (never over an existing vault).
#[no_mangle]
pub extern "C" fn hush_restore(file: *const c_char, home: *const c_char) -> *mut c_char {
    reply((|| {
        let dir = PathBuf::from(arg(home));
        std::fs::create_dir_all(&dir)?;
        let n = hush::backup::unpack(&PathBuf::from(arg(file)), &dir, |v| v.starts_with(hush::ident::MAGIC))?;
        Ok(json!({"ok": true, "files": n}))
    })())
}

/// Set the app-lock password (a screen lock for the running session; the vault key is not derived from it).
#[no_mangle]
pub extern "C" fn hush_lock_set(home: *const c_char, pw: *const c_char) -> *mut c_char {
    reply((|| {
        let (dir, pw) = (PathBuf::from(arg(home)), arg(pw));
        if pw.chars().count() < 6 {
            bail!("lock password must be at least 6 characters");
        }
        let salt: [u8; 16] = rand_bytes();
        let k = kdf(pw.as_bytes(), &salt)?;
        let j = json!({"salt": hex(&salt), "check": hex(&Blake2s256::digest(&k[..])), "fails": 0, "until": 0});
        write_private(&dir.join("lock.json"), j.to_string().as_bytes())?;
        Ok(json!({"ok": true}))
    })())
}

/// Check the lock password. Wrong guesses are slowed down; after 10 the app asks for a full sign-in.
#[no_mangle]
pub extern "C" fn hush_lock_check(home: *const c_char, pw: *const c_char) -> *mut c_char {
    reply(lock_check(PathBuf::from(arg(home)), arg(pw)))
}

fn lock_check(dir: PathBuf, pw: String) -> Result<Value> {
    let p = dir.join("lock.json");
    let mut v: Value = serde_json::from_slice(&std::fs::read(&p).map_err(|_| anyhow!("app lock is not set up"))?)?;
    let (t, until) = (now(), v["until"].as_u64().unwrap_or(0));
    if t < until {
        bail!("too many tries, wait {} s", until - t);
    }
    let salt = unhex(v["salt"].as_str().unwrap_or(""))?;
    let k = kdf(pw.as_bytes(), &salt)?;
    if hex(&Blake2s256::digest(&k[..])) == v["check"].as_str().unwrap_or("x") {
        v["fails"] = json!(0);
        v["until"] = json!(0);
        write_private(&p, v.to_string().as_bytes())?;
        return Ok(json!({"ok": true}));
    }
    let fails = v["fails"].as_u64().unwrap_or(0) + 1;
    v["fails"] = json!(fails);
    v["until"] = json!(t + (1u64 << fails.min(8)).min(300));
    write_private(&p, v.to_string().as_bytes())?;
    if fails >= MAX_LOCK_TRIES {
        return Ok(json!({"ok": false, "error": "too many wrong passwords", "wipe": true}));
    }
    bail!("wrong password")
}

// ------------------------------------------------------------ PIN + duress

/// Wrap the vault passphrase under a PIN. The PIN dies after 10 wrong tries.
#[no_mangle]
pub extern "C" fn hush_pin_set(home: *const c_char, pin: *const c_char, pass: *const c_char) -> *mut c_char {
    reply((|| {
        let dir = PathBuf::from(arg(home));
        let (pin, pass) = (arg(pin), arg(pass));
        if pin.chars().count() < 6 {
            bail!("PIN must be at least 6 characters");
        }
        let salt: [u8; 16] = rand_bytes();
        let key = kdf(pin.as_bytes(), &salt)?;
        let blob = seal(&key, b"hush-pin", pass.as_bytes())?;
        let j = json!({"salt": hex(&salt), "blob": hex(&blob), "tries": 0});
        write_private(&dir.join("pin.json"), j.to_string().as_bytes())?;
        Ok(json!({"ok": true}))
    })())
}

/// A second code that opens an empty decoy vault instead of the real one.
#[no_mangle]
pub extern "C" fn hush_duress_set(home: *const c_char, code: *const c_char) -> *mut c_char {
    reply((|| {
        let dir = PathBuf::from(arg(home));
        let code = arg(code);
        if code.chars().count() < 6 {
            bail!("code must be at least 6 characters");
        }
        let salt: [u8; 16] = rand_bytes();
        let k = kdf(code.as_bytes(), &salt)?;
        let check = hex(&Blake2s256::digest(&k[..]));
        write_private(&dir.join("duress.json"), json!({"salt": hex(&salt), "check": check}).to_string().as_bytes())?;
        Ok(json!({"ok": true}))
    })())
}

#[no_mangle]
pub extern "C" fn hush_pin_unlock(home: *const c_char, code: *const c_char) -> *mut c_char {
    reply(pin_unlock(PathBuf::from(arg(home)), arg(code)))
}

fn pin_unlock(dir: PathBuf, code: String) -> Result<Value> {
    let dj = dir.join("duress.json");
    if let Ok(raw) = std::fs::read(&dj) {
        let v: Value = serde_json::from_slice(&raw)?;
        let salt = unhex(v["salt"].as_str().unwrap_or(""))?;
        let k = kdf(code.as_bytes(), &salt)?;
        if hex(&Blake2s256::digest(&k[..])) == v["check"].as_str().unwrap_or("x") {
            let decoy = dir.join("decoy");
            return Ok(json!({"ok": true, "kind": "decoy", "home": decoy.to_string_lossy(), "pass": hex(&k[..])}));
        }
    }
    let pj = dir.join("pin.json");
    let raw = std::fs::read(&pj).map_err(|_| anyhow!("PIN is not set up"))?;
    let mut v: Value = serde_json::from_slice(&raw)?;
    let tries = v["tries"].as_u64().unwrap_or(0);
    if tries >= MAX_PIN_TRIES {
        let _ = std::fs::remove_file(&pj);
        bail!("PIN locked — sign in with your password");
    }
    let salt = unhex(v["salt"].as_str().unwrap_or(""))?;
    let blob = unhex(v["blob"].as_str().unwrap_or(""))?;
    let key = kdf(code.as_bytes(), &salt)?;
    match open(&key, b"hush-pin", &blob) {
        Ok(p) => {
            v["tries"] = json!(0);
            write_private(&pj, v.to_string().as_bytes())?;
            Ok(json!({"ok": true, "kind": "real", "pass": String::from_utf8_lossy(&p)}))
        }
        Err(_) => {
            v["tries"] = json!(tries + 1);
            write_private(&pj, v.to_string().as_bytes())?;
            bail!("wrong PIN ({} tries left)", MAX_PIN_TRIES - tries - 1)
        }
    }
}
