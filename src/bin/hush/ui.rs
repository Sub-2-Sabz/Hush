use crate::app::{App, Msg};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, BorderType, Borders, Paragraph};
use ratatui::Frame;
use unicode_width::UnicodeWidthChar;

const ACCENT: Color = Color::Cyan;
const NICK: [Color; 6] = [
    Color::LightGreen,
    Color::LightMagenta,
    Color::LightYellow,
    Color::LightBlue,
    Color::LightRed,
    Color::Rgb(255, 160, 90),
];

fn dim() -> Style {
    Style::default().fg(Color::DarkGray)
}

fn wrap(s: &str, w: usize) -> Vec<String> {
    let w = w.max(4);
    let mut out = Vec::new();
    let mut cur: Vec<char> = Vec::new();
    let mut cw = 0usize;
    let width = |c: &char| UnicodeWidthChar::width(*c).unwrap_or(0);
    for ch in s.chars() {
        let chw = UnicodeWidthChar::width(ch).unwrap_or(0);
        if cw + chw > w {
            if let Some(i) = cur.iter().rposition(|c| *c == ' ') {
                let rest: Vec<char> = cur.split_off(i + 1);
                cur.pop();
                out.push(cur.iter().collect());
                cur = rest;
                cw = cur.iter().map(width).sum();
            } else {
                out.push(cur.iter().collect());
                cur.clear();
                cw = 0;
            }
        }
        cur.push(ch);
        cw += chw;
    }
    out.push(cur.iter().collect());
    out
}

fn hhmm(ts: u64, tz: i32) -> String {
    let t = (ts as i64 + tz as i64 * 60).rem_euclid(86_400);
    format!("{:02}:{:02}", t / 3600, (t % 3600) / 60)
}

fn render(m: &Msg, w: usize, tz: i32) -> Vec<Line<'static>> {
    let time = hhmm(m.ts, tz);
    if m.sys {
        let ind = "  ";
        return wrap(&m.text, w.saturating_sub(4))
            .into_iter()
            .enumerate()
            .map(|(i, t)| {
                let lead = if i == 0 { format!("{time} · ") } else { format!("{ind}{ind}   ") };
                Line::from(vec![
                    Span::styled(lead, dim()),
                    Span::styled(t, dim().add_modifier(Modifier::ITALIC)),
                ])
            })
            .collect();
    }
    let who_w: usize = m.who.chars().filter_map(UnicodeWidthChar::width).sum();
    let pre = 6 + who_w + 2;
    let body_w = w.saturating_sub(pre).max(8);
    let nick = if m.who == "you" { ACCENT } else { NICK[m.col % NICK.len()] };
    wrap(&m.text, body_w)
        .into_iter()
        .enumerate()
        .map(|(i, t)| {
            if i == 0 {
                Line::from(vec![
                    Span::styled(format!("{time} "), dim()),
                    Span::styled(m.who.clone(), Style::default().fg(nick).add_modifier(Modifier::BOLD)),
                    Span::styled(": ", dim()),
                    Span::raw(t),
                ])
            } else {
                Line::from(vec![Span::raw(" ".repeat(pre)), Span::raw(t)])
            }
        })
        .collect()
}

pub fn draw(f: &mut Frame, a: &App) {
    let area = f.area();
    let rows = Layout::vertical([
        Constraint::Length(1),
        Constraint::Min(3),
        Constraint::Length(3),
        Constraint::Length(1),
    ])
    .split(area);

    // top bar
    let bar = Line::from(vec![
        Span::styled(
            " ◈ hush ",
            Style::default().fg(Color::Black).bg(ACCENT).add_modifier(Modifier::BOLD),
        ),
        Span::styled(format!("  🔒 e2e · {}", a.header()), dim()),
    ]);
    f.render_widget(Paragraph::new(bar), rows[0]);

    // body: sidebar (hidden on narrow screens) + chat
    let wide = area.width >= 64;
    let cols = if wide {
        Layout::horizontal([Constraint::Length(24), Constraint::Min(20)]).split(rows[1])
    } else {
        Layout::horizontal([Constraint::Min(1)]).split(rows[1])
    };
    if wide {
        draw_side(f, a, cols[0]);
    }
    draw_chat(f, a, cols[cols.len() - 1], !wide);

    // input
    let blk = Block::default()
        .borders(Borders::ALL)
        .border_type(BorderType::Rounded)
        .border_style(Style::default().fg(ACCENT))
        .title(Span::styled(" › ", Style::default().fg(ACCENT).add_modifier(Modifier::BOLD)));
    let inner = blk.inner(rows[2]);
    f.render_widget(blk, rows[2]);
    let w = inner.width.saturating_sub(1) as usize;
    let start = if a.pos >= w { a.pos + 1 - w } else { 0 };
    let shown: String = a.input.iter().skip(start).take(w).collect();
    f.render_widget(Paragraph::new(shown), inner);
    f.set_cursor_position((inner.x + (a.pos - start) as u16, inner.y));

    // footer
    let foot = if a.status.is_empty() {
        Span::styled(" Tab chats · PgUp/PgDn scroll · /help · Ctrl-C quit", dim())
    } else {
        Span::styled(format!(" {}", a.status), Style::default().fg(Color::Yellow))
    };
    f.render_widget(Paragraph::new(Line::from(foot)), rows[3]);
}

fn draw_side(f: &mut Frame, a: &App, r: Rect) {
    let blk = Block::default()
        .borders(Borders::ALL)
        .border_type(BorderType::Rounded)
        .border_style(dim())
        .title(Span::styled(" chats ", Style::default().fg(ACCENT)));
    let inner = blk.inner(r);
    f.render_widget(blk, r);
    let w = inner.width as usize;
    let lines: Vec<Line> = a
        .convos
        .iter()
        .enumerate()
        .map(|(i, c)| {
            let badge = if c.unread > 0 { format!(" {}", c.unread.min(99)) } else { String::new() };
            let mut t: String = c.title.chars().take(w.saturating_sub(badge.chars().count() + 2)).collect();
            t.push_str(&badge);
            if i == a.cur {
                Line::from(Span::styled(
                    format!("▎{t}"),
                    Style::default().fg(Color::Black).bg(ACCENT).add_modifier(Modifier::BOLD),
                ))
            } else if c.unread > 0 {
                Line::from(Span::styled(format!(" {t}"), Style::default().fg(Color::Yellow)))
            } else {
                Line::from(Span::raw(format!(" {t}")))
            }
        })
        .collect();
    f.render_widget(Paragraph::new(lines), inner);
}

fn draw_chat(f: &mut Frame, a: &App, r: Rect, show_hint: bool) {
    let c = &a.convos[a.cur];
    let mut title = format!(" {} ", c.title);
    if show_hint && a.convos.len() > 1 {
        title.push_str(&format!("({}/{}) ", a.cur + 1, a.convos.len()));
    }
    let blk = Block::default()
        .borders(Borders::ALL)
        .border_type(BorderType::Rounded)
        .border_style(dim())
        .title(Span::styled(title, Style::default().fg(Color::White).add_modifier(Modifier::BOLD)));
    let inner = blk.inner(r);
    f.render_widget(blk, r);
    let (w, h) = (inner.width as usize, inner.height as usize);
    if w < 8 || h == 0 {
        return;
    }
    // only wrap the tail we can possibly show
    let mut lines: Vec<Line> = Vec::new();
    let need = h + a.scroll + 2;
    for m in c.lines.iter().rev() {
        let mut l = render(m, w, a.tz());
        l.reverse();
        lines.extend(l);
        if lines.len() >= need {
            break;
        }
    }
    lines.reverse();
    let end = lines.len().saturating_sub(a.scroll.min(lines.len().saturating_sub(1)));
    let begin = end.saturating_sub(h);
    f.render_widget(Paragraph::new(lines[begin..end].to_vec()), inner);
}
