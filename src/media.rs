//! Checks and cleans profile media. Std only, so it is easy to test.
//! Rules: known formats only, size and dimension caps, private metadata removed.

pub const MAX_AVATAR: usize = 2 * 1024 * 1024;
pub const MAX_BANNER: usize = 4 * 1024 * 1024;
pub const MAX_EFFECT: usize = 6 * 1024 * 1024;
pub const MAX_WALLPAPER: usize = 6 * 1024 * 1024;
pub const MAX_DECO: usize = 1024 * 1024;
const MAX_SIDE: u32 = 4096;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Fmt {
    Png,
    Jpeg,
    Gif,
    Webp,
    Mp4,
}

pub fn sniff(d: &[u8]) -> Option<Fmt> {
    if d.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some(Fmt::Png)
    } else if d.starts_with(&[0xff, 0xd8, 0xff]) {
        Some(Fmt::Jpeg)
    } else if d.starts_with(b"GIF87a") || d.starts_with(b"GIF89a") {
        Some(Fmt::Gif)
    } else if d.len() > 16 && &d[..4] == b"RIFF" && &d[8..12] == b"WEBP" {
        Some(Fmt::Webp)
    } else if d.len() > 12 && &d[4..8] == b"ftyp" {
        Some(Fmt::Mp4)
    } else {
        None
    }
}

fn be16(d: &[u8], i: usize) -> Option<u32> {
    Some(u16::from_be_bytes(d.get(i..i + 2)?.try_into().ok()?) as u32)
}
fn be32(d: &[u8], i: usize) -> Option<u32> {
    Some(u32::from_be_bytes(d.get(i..i + 4)?.try_into().ok()?))
}
fn le16(d: &[u8], i: usize) -> Option<u32> {
    Some(u16::from_le_bytes(d.get(i..i + 2)?.try_into().ok()?) as u32)
}
fn le24(d: &[u8], i: usize) -> Option<u32> {
    let b = d.get(i..i + 3)?;
    Some(b[0] as u32 | (b[1] as u32) << 8 | (b[2] as u32) << 16)
}
fn le32(d: &[u8], i: usize) -> Option<u32> {
    Some(u32::from_le_bytes(d.get(i..i + 4)?.try_into().ok()?))
}

/// Largest pixel size declared by an image (every GIF frame is checked by `scrub_gif`).
pub fn dims(d: &[u8], f: Fmt) -> Option<(u32, u32)> {
    match f {
        Fmt::Png => Some((be32(d, 16)?, be32(d, 20)?)),
        Fmt::Gif => Some((le16(d, 6)?, le16(d, 8)?)),
        Fmt::Webp => match d.get(12..16)? {
            b"VP8X" => Some((le24(d, 24)? + 1, le24(d, 27)? + 1)),
            b"VP8 " => Some((le16(d, 26)? & 0x3fff, le16(d, 28)? & 0x3fff)),
            b"VP8L" => {
                let v = le32(d, 21)?;
                Some(((v & 0x3fff) + 1, ((v >> 14) & 0x3fff) + 1))
            }
            _ => None,
        },
        Fmt::Jpeg => {
            let mut i = 2;
            while i + 4 <= d.len() {
                if d[i] != 0xff {
                    return None;
                }
                let m = d[i + 1];
                if m == 0xff {
                    i += 1;
                    continue;
                }
                if (0xc0..=0xcf).contains(&m) && m != 0xc4 && m != 0xc8 && m != 0xcc {
                    return Some((be16(d, i + 7)?, be16(d, i + 5)?));
                }
                i += 2 + be16(d, i + 2)? as usize;
            }
            None
        }
        Fmt::Mp4 => None,
    }
}

/// EXIF orientation (1..=8) so photos stay upright after metadata is removed.
fn exif_orientation(seg: &[u8]) -> Option<u8> {
    let t = seg.strip_prefix(b"Exif\0\0")?;
    let le = t.get(..2)? == b"II";
    let r16 = |i: usize| if le { le16(t, i) } else { be16(t, i) };
    let r32 = |i: usize| if le { le32(t, i) } else { be32(t, i) };
    let ifd = r32(4)? as usize;
    let n = r16(ifd)? as usize;
    for k in 0..n {
        let e = ifd.checked_add(2 + k * 12)?;
        if r16(e)? == 0x0112 {
            return u8::try_from(r16(e + 8)?).ok().filter(|v| (1..=8).contains(v));
        }
    }
    None
}

fn scrub_jpeg(d: &[u8]) -> Option<Vec<u8>> {
    let mut body = Vec::with_capacity(d.len());
    let (mut i, mut orient) = (2usize, 1u8);
    loop {
        if *d.get(i)? != 0xff {
            return None;
        }
        let m = *d.get(i + 1)?;
        if m == 0xff {
            i += 1;
            continue;
        }
        if m == 0xd9 {
            body.extend([0xff, 0xd9]);
            break; // anything after the end marker (e.g. motion-photo video) is dropped
        }
        let len = be16(d, i + 2)? as usize;
        if len < 2 {
            return None;
        }
        let seg = d.get(i..i + 2 + len)?;
        match m {
            0xe1 => orient = exif_orientation(&seg[4..]).unwrap_or(orient),
            0xe3..=0xed | 0xef | 0xfe => {}
            _ => body.extend_from_slice(seg),
        }
        i += 2 + len;
        if m == 0xda {
            // copy compressed data up to the next real marker
            let start = i;
            while !(d.get(i) == Some(&0xff) && !matches!(*d.get(i + 1)?, 0x00 | 0xd0..=0xd7 | 0xff)) {
                d.get(i)?;
                i += 1;
            }
            body.extend_from_slice(&d[start..i]);
        }
    }
    let mut out = vec![0xff, 0xd8];
    if orient != 1 {
        out.extend([0xff, 0xe1, 0x00, 0x22]);
        out.extend(b"Exif\0\0MM\0\x2a\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0");
        out.push(orient);
        out.extend([0, 0, 0, 0, 0, 0]);
    }
    out.extend(body);
    Some(out)
}

fn scrub_png(d: &[u8]) -> Option<Vec<u8>> {
    let mut out = d.get(..8)?.to_vec();
    let mut i = 8;
    loop {
        let len = be32(d, i)? as usize;
        let chunk = d.get(i..i.checked_add(len)?.checked_add(12)?)?;
        let kind = &chunk[4..8];
        if !matches!(kind, b"eXIf" | b"tEXt" | b"zTXt" | b"iTXt" | b"tIME") {
            out.extend_from_slice(chunk);
        }
        if kind == b"IEND" {
            return Some(out);
        }
        i += chunk.len();
    }
}

/// Position just after a run of GIF data sub-blocks.
fn gif_blocks(d: &[u8], mut i: usize) -> Option<usize> {
    loop {
        let n = *d.get(i)? as usize;
        i += 1 + n;
        if n == 0 {
            return Some(i);
        }
    }
}

fn scrub_gif(d: &[u8]) -> Option<Vec<u8>> {
    let table = |flags: u8| if flags & 0x80 != 0 { 3usize << ((flags & 7) + 1) } else { 0 };
    let mut i = 13 + table(*d.get(10)?);
    let mut out = d.get(..i)?.to_vec();
    let mut frames = 0;
    loop {
        match *d.get(i)? {
            0x3b => {
                out.push(0x3b);
                return Some(out);
            }
            0x2c => {
                frames += 1;
                if frames > 600 || le16(d, i + 5)? > MAX_SIDE || le16(d, i + 7)? > MAX_SIDE {
                    return None;
                }
                let data = i + 10 + table(*d.get(i + 9)?) + 1;
                let end = gif_blocks(d, data)?;
                out.extend_from_slice(d.get(i..end)?);
                i = end;
            }
            0x21 => {
                let label = *d.get(i + 1)?;
                let end = gif_blocks(d, i + 2)?;
                let ext = d.get(i..end)?;
                let looping = label == 0xff
                    && (ext.get(3..14) == Some(b"NETSCAPE2.0") || ext.get(3..14) == Some(b"ANIMEXTS1.0"));
                if label == 0xf9 || looping {
                    out.extend_from_slice(ext);
                }
                i = end;
            }
            _ => return None,
        }
    }
}

fn scrub_webp(d: &[u8]) -> Option<Vec<u8>> {
    let end = (le32(d, 4)? as usize).checked_add(8)?.min(d.len());
    let mut out = d.get(..12)?.to_vec();
    let mut i = 12;
    while i + 8 <= end {
        let len = le32(d, i + 4)? as usize;
        let full = len.checked_add(8 + (len & 1))?;
        let chunk = d.get(i..i.checked_add(full)?.min(end))?;
        match &chunk[..4] {
            b"EXIF" | b"XMP " => {}
            b"VP8X" => {
                let at = out.len();
                out.extend_from_slice(chunk);
                *out.get_mut(at + 8)? &= !0x0c;
            }
            _ => out.extend_from_slice(chunk),
        }
        i += full;
    }
    let size = (out.len() - 8) as u32;
    out[4..8].copy_from_slice(&size.to_le_bytes());
    Some(out)
}

/// Blank location / tag boxes in place (offsets must not move in MP4).
fn scrub_boxes(d: &mut [u8], depth: u8) -> Option<()> {
    let mut i = 0usize;
    while i + 8 <= d.len() {
        let mut size = be32(d, i)? as u64;
        let mut head = 8usize;
        if size == 1 {
            size = (be32(d, i + 8)? as u64) << 32 | be32(d, i + 12)? as u64;
            head = 16;
        } else if size == 0 {
            size = (d.len() - i) as u64;
        }
        if size < head as u64 || size > (d.len() - i) as u64 {
            return None;
        }
        let size = size as usize;
        let kind: [u8; 4] = d[i + 4..i + 8].try_into().ok()?;
        match &kind {
            b"udta" | b"meta" | b"uuid" => {
                d[i + 4..i + 8].copy_from_slice(b"free");
                d[i + head..i + size].fill(0);
            }
            b"moov" | b"trak" | b"mdia" | b"moof" | b"traf" if depth < 6 => {
                scrub_boxes(&mut d[i + head..i + size], depth + 1)?
            }
            _ => {}
        }
        i += size;
    }
    Some(())
}

/// Can this image have see-through pixels? (Used for avatar decorations, which are drawn over a
/// picture: an opaque one would hide it.) GIFs are accepted since their transparency is per frame.
pub fn may_be_transparent(d: &[u8]) -> bool {
    match sniff(d) {
        Some(Fmt::Png) => {
            if matches!(d.get(25), Some(4) | Some(6)) {
                return true;
            }
            // palette or grey/colour images are transparent only with a tRNS chunk
            let mut i = 8;
            while let (Some(len), Some(kind)) = (be32(d, i), d.get(i + 4..i + 8)) {
                if kind == b"tRNS" {
                    return true;
                }
                if kind == b"IDAT" || kind == b"IEND" {
                    return false;
                }
                i = match i.checked_add(len as usize).and_then(|x| x.checked_add(12)) {
                    Some(n) => n,
                    None => return false,
                };
            }
            false
        }
        Some(Fmt::Gif) => true,
        Some(Fmt::Webp) => match d.get(12..16) {
            Some(b"VP8X") => d.get(20).map_or(false, |f| f & 0x10 != 0),
            Some(b"VP8L") => true,
            _ => false,
        },
        _ => false,
    }
}

/// Validate one profile file. `video`: effect slot (MP4) vs picture slot.
pub fn check(d: &[u8], video: bool, max: usize) -> Result<Fmt, &'static str> {
    if d.len() > max {
        return Err("file is too large");
    }
    let f = sniff(d).ok_or("unsupported file type")?;
    if video != (f == Fmt::Mp4) {
        return Err(if video { "effects must be MP4 video" } else { "use PNG, JPEG, GIF or WebP" });
    }
    if !video {
        let (w, h) = dims(d, f).ok_or("damaged image")?;
        if w == 0 || h == 0 || w > MAX_SIDE || h > MAX_SIDE {
            return Err("image must be at most 4096x4096");
        }
    }
    Ok(f)
}

/// `check`, then strip private metadata.
pub fn prepare(d: Vec<u8>, video: bool, max: usize) -> Result<Vec<u8>, &'static str> {
    let f = check(&d, video, max)?;
    let out = match f {
        Fmt::Png => scrub_png(&d),
        Fmt::Jpeg => scrub_jpeg(&d),
        Fmt::Gif => scrub_gif(&d),
        Fmt::Webp => scrub_webp(&d),
        Fmt::Mp4 => {
            let mut m = d;
            scrub_boxes(&mut m, 0).map(|_| m)
        }
    };
    out.ok_or("damaged file")
}

/// Standard base64 (used to hand decrypted media to the UI).
pub fn b64(d: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut o = String::with_capacity(d.len().div_ceil(3) * 4);
    for c in d.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        o.push(T[(n >> 18) as usize & 63] as char);
        o.push(T[(n >> 12) as usize & 63] as char);
        o.push(if c.len() > 1 { T[(n >> 6) as usize & 63] as char } else { '=' });
        o.push(if c.len() > 2 { T[n as usize & 63] as char } else { '=' });
    }
    o
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_vectors() {
        assert_eq!(b64(b""), "");
        assert_eq!(b64(b"f"), "Zg==");
        assert_eq!(b64(b"fo"), "Zm8=");
        assert_eq!(b64(b"foo"), "Zm9v");
        assert_eq!(b64(b"foobar"), "Zm9vYmFy");
    }

    #[test]
    fn rejects_wrong_kind_and_junk() {
        assert!(check(b"not an image at all....", false, 1000).is_err());
        let png = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x10\0\0\0\x10";
        assert_eq!(check(png, false, 1000), Ok(Fmt::Png));
        assert!(check(png, true, 1000).is_err());
        assert!(check(png, false, 10).is_err());
    }

    #[test]
    fn transparency_detection() {
        let rgba = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x10\0\0\0\x10\x08\x06\0\0\0";
        let rgb = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x10\0\0\0\x10\x08\x02\0\0\0\0\0\0\0\0IDAT";
        assert!(may_be_transparent(rgba));
        assert!(!may_be_transparent(rgb));
        assert!(!may_be_transparent(&[0xff, 0xd8, 0xff, 0xe0, 0, 0]));
        assert!(!may_be_transparent(b"junk"));
        for n in 0..rgb.len() {
            let _ = may_be_transparent(&rgb[..n]);
        }
    }

    #[test]
    fn truncated_files_never_panic() {
        let png = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x10\0\0\0\x10\x08\x06\0\0\0";
        for n in 0..png.len() {
            let _ = prepare(png[..n].to_vec(), false, 1000);
        }
    }
}
