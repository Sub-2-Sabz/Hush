//! hush: serverless, end-to-end encrypted chat. Reusable building blocks:
//! `ident` (keys + encrypted vault), `crypto` (sealing), `proto` (wire types),
//! `net` (Noise links, Tor), `util` (small helpers).
#![forbid(unsafe_code)]

pub mod crypto;
pub mod ident;
pub mod backup;
pub mod media;
pub mod net;
pub mod proto;
pub mod util;

// Reuse the TUI's engine headlessly (the Flutter app drives it over FFI).
extern crate self as hush;
#[path = "bin/hush/app.rs"]
pub mod app;
#[path = "bin/hush/lan.rs"]
pub mod lan;
