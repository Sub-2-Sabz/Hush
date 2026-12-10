#![forbid(unsafe_code)]
mod app;
mod lan;
mod ui;

use anyhow::{bail, Result};
use app::{App, Local};
use hush::ident::Store;
use hush::net::{self, Allow, Ev, Net};
use hush::util::{data_dir, hex};
use ratatui::crossterm::event::{self, Event, KeyEvent};
use std::collections::HashSet;
use std::sync::{Arc, RwLock};
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use tokio::sync::mpsc;

enum UiEv {
    Key(KeyEvent),
    Redraw,
}

const USAGE: &str = "hush — serverless end-to-end encrypted chat\n\n  hush [--port N] [--addr HOST:PORT] [--tor] [--lan] [--no-listen] [--home DIR]\n\n  --port N     TCP port to listen on (default 7440)\n  --addr A     address friends should use to reach you (shown in /me)\n  --tor        route everything through Tor and publish an onion address\n  --lan        find contacts on your local network automatically\n  --no-listen  outgoing connections only\n  --home DIR   data directory (default ~/.hush, or $HUSH_HOME)\n";

fn flag(args: &mut Vec<String>, name: &str) -> bool {
    match args.iter().position(|a| a == name) {
        Some(i) => {
            args.remove(i);
            true
        }
        None => false,
    }
}

fn opt(args: &mut Vec<String>, name: &str) -> Option<String> {
    let i = args.iter().position(|a| a == name)?;
    if i + 1 >= args.len() {
        return None;
    }
    let v = args.remove(i + 1);
    args.remove(i);
    Some(v)
}

#[tokio::main]
async fn main() -> Result<()> {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    if flag(&mut args, "--help") || flag(&mut args, "-h") {
        print!("{USAGE}");
        return Ok(());
    }
    let tor = flag(&mut args, "--tor");
    let lan_on = flag(&mut args, "--lan");
    let no_listen = flag(&mut args, "--no-listen");
    let port: u16 = opt(&mut args, "--port").map(|p| p.parse()).transpose()?.unwrap_or(7440);
    let addr = opt(&mut args, "--addr");
    let dir = data_dir(opt(&mut args, "--home"), "HUSH_HOME", ".hush");
    if !args.is_empty() {
        eprint!("unknown arguments: {}\n\n{USAGE}", args.join(" "));
        std::process::exit(2);
    }

    // unlock (or create) the encrypted vault
    let vf = dir.join("vault.bin");
    let pass = if Store::exists(&vf) {
        rpassword::prompt_password("vault passphrase: ")?
    } else {
        eprintln!("First run: choose a passphrase that protects your identity and contacts.");
        eprintln!("Use a long one — it is the only thing between a stolen phone and your keys.");
        let p1 = rpassword::prompt_password("new passphrase (min 10 chars): ")?;
        if p1.chars().count() < 10 {
            bail!("passphrase too short");
        }
        if p1 != rpassword::prompt_password("repeat passphrase: ")? {
            bail!("passphrases differ");
        }
        p1
    };
    eprintln!("unlocking…");
    let (store, vault) = tokio::task::spawn_blocking(move || Store::open(&vf, &pass)).await??;
    let ident = Arc::new(vault.ident()?);

    let (net_tx, mut net_rx) = mpsc::channel::<Ev>(1024);
    let (loc_tx, mut loc_rx) = mpsc::unbounded_channel::<Local>();
    let (ui_tx, mut ui_rx) = mpsc::unbounded_channel::<UiEv>();
    let netc = Net::new(ident.clone(), net_tx);
    if tor {
        netc.tor_only.store(true, std::sync::atomic::Ordering::Relaxed);
    }
    let allowed: Arc<RwLock<HashSet<[u8; 32]>>> = Arc::new(RwLock::new(HashSet::new()));
    let mut app = App::new(ident.clone(), vault, store, netc.clone(), dir.clone(), loc_tx.clone(), allowed.clone());
    app.tor = tor;
    app.my_addr = addr;

    if !no_listen {
        let bind = if tor && !lan_on { "127.0.0.1" } else { "0.0.0.0" };
        match TcpListener::bind((bind, port)).await {
            Ok(l) => {
                app.listening = Some(port);
                let a2 = allowed.clone();
                // anyone with your address may connect; the app lets strangers send a friend request and nothing else
        let allow: Allow = Arc::new(move |_pk| { let _ = &a2; true });
                tokio::spawn(net::serve(l, netc.clone(), allow));
            }
            Err(e) => eprintln!("warning: cannot listen on port {port}: {e}"),
        }
    }
    if tor {
        let (d, tx) = (dir.join("tor"), loc_tx.clone());
        tokio::spawn(async move {
            // keep the Tor process alive for the whole session
            match net::start_tor(&d, port, true).await {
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
    if lan_on {
        lan::spawn(ident.pk, port, allowed.clone(), loc_tx.clone());
    }
    app.note_start(&hex(&ident.pk));

    std::thread::spawn(move || loop {
        match event::read() {
            Ok(Event::Key(k)) => {
                if ui_tx.send(UiEv::Key(k)).is_err() {
                    break;
                }
            }
            Ok(Event::Resize(..)) => {
                if ui_tx.send(UiEv::Redraw).is_err() {
                    break;
                }
            }
            Ok(_) => {}
            Err(_) => break,
        }
    });

    let mut term = ratatui::init();
    let res = run(&mut term, &mut app, &mut ui_rx, &mut net_rx, &mut loc_rx).await;
    app.flush();
    ratatui::restore();
    res
}

async fn run(
    term: &mut ratatui::DefaultTerminal,
    app: &mut App,
    ui_rx: &mut mpsc::UnboundedReceiver<UiEv>,
    net_rx: &mut mpsc::Receiver<Ev>,
    loc_rx: &mut mpsc::UnboundedReceiver<Local>,
) -> Result<()> {
    let mut tick = tokio::time::interval(Duration::from_millis(100));
    let (mut n, mut dirty, mut last) = (0u32, true, Instant::now() - Duration::from_secs(1));
    loop {
        if dirty && last.elapsed() >= Duration::from_millis(40) {
            term.draw(|f| ui::draw(f, app))?;
            dirty = false;
            last = Instant::now();
        }
        tokio::select! {
            Some(u) = ui_rx.recv() => {
                match u {
                    UiEv::Key(k) => if app.on_key(k).await { return Ok(()); },
                    UiEv::Redraw => {}
                }
                dirty = true;
                last = Instant::now() - Duration::from_secs(1); // draw typing immediately
            }
            Some(e) = net_rx.recv() => { app.on_net(e).await; dirty = true; }
            Some(l) = loc_rx.recv() => { app.on_local(l).await; dirty = true; }
            _ = tick.tick() => {
                n += 1;
                if n % 50 == 0 { app.flush(); }
                if n % 200 == 0 { app.on_tick().await; dirty = true; }
            }
            else => return Ok(()),
        }
    }
}
