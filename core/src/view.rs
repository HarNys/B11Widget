use jiff::Timestamp;
use serde::Serialize;

use crate::board::LoadedBoard;
use crate::clock_time;
use crate::entur::{Board, Departure, Disruption, LINE_NAME, ROUTE};

/// Everything a widget shows at a given minute.
#[derive(Debug, PartialEq, Serialize)]
pub struct View {
    pub line: &'static str,
    pub route: &'static str,
    /// The first message in short. Opens `messages`.
    pub banner: Option<String>,
    pub messages: Vec<Disruption>,
    /// What is missing from the departures or messages, when there is room for it beside the departures.
    pub problem: Option<String>,
    pub small: Sailings,
    pub medium: Sailings,
    pub large: Sailings,
}

#[derive(Debug, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Sailings {
    /// Text in place of the departures.
    Notice {
        reason: Reason,
        text: String,
    },
    /// The small widget counts down to one sailing.
    Next(NextSailing),
    List {
        rows: Vec<SailingRow>,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Reason {
    Error,
    NoMoreToday,
    AllCancelled,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct NextSailing {
    pub countdown: String,
    pub status: String,
    /// Cancelled sailings before this one, or else the ones after it.
    pub note: Option<Note>,
}

#[derive(Debug, PartialEq, Serialize)]
#[serde(tag = "kind", content = "text", rename_all = "camelCase")]
pub enum Note {
    Cancelled(String),
    Later(String),
}

#[derive(Debug, PartialEq, Serialize)]
pub struct SailingRow {
    pub time: String,
    pub delay: Option<String>,
    pub live: bool,
    pub cancelled: bool,
    pub status: String,
}

#[derive(Clone, Copy)]
enum Size {
    Small,
    Medium,
    Large,
}

impl View {
    pub fn new(loaded: &LoadedBoard, at: Timestamp) -> Self {
        let (board, error) = loaded.content(at);
        Self::of(board, error, at)
    }

    /// `error` is why there is nothing to show.
    pub fn of(board: Board, error: Option<String>, at: Timestamp) -> Self {
        let Board { departures, disruptions, mut problem } = board;
        // Without departures, a problem means we can't say there are no more sailings.
        let blocking = error.or_else(|| if departures.is_empty() { problem.take() } else { None });
        if blocking.is_some() {
            problem = None;
        }
        let sailings = |size| sailings(&departures, blocking.as_deref(), !disruptions.is_empty(), size, at);
        View {
            line: LINE_NAME,
            route: ROUTE,
            banner: banner(&disruptions),
            problem,
            small: sailings(Size::Small),
            medium: sailings(Size::Medium),
            large: sailings(Size::Large),
            messages: disruptions,
        }
    }
}

fn banner(disruptions: &[Disruption]) -> Option<String> {
    let first = &disruptions.first()?.summary;
    Some(match disruptions.len() - 1 {
        0 => first.clone(),
        more => format!("{first} (+{more} more)"),
    })
}

fn sailings(departures: &[Departure], error: Option<&str>, has_banner: bool, size: Size, at: Timestamp) -> Sailings {
    let notice = |reason, text: &str| Sailings::Notice { reason, text: text.to_string() };
    if let Some(error) = error {
        return notice(Reason::Error, error);
    }
    if departures.is_empty() {
        return notice(Reason::NoMoreToday, "No more sailings today");
    }
    let rows = match size {
        Size::Small => {
            return next_sailing(departures, at)
                .map_or_else(|| notice(Reason::AllCancelled, "Upcoming sailings cancelled"), Sailings::Next);
        }
        Size::Medium => 4,
        Size::Large => 8,
    };
    // The banner takes the place of one row.
    let rows = rows - usize::from(has_banner);
    Sailings::List { rows: departures.iter().take(rows).map(|departure| row(departure, at)).collect() }
}

/// The next boat that actually sails, mentioning cancelled ones before it.
fn next_sailing(departures: &[Departure], at: Timestamp) -> Option<NextSailing> {
    let index = departures.iter().position(|departure| !departure.cancelled)?;
    let next = &departures[index];
    let skipped: Vec<String> = departures[..index].iter().map(|departure| clock_time(departure.aimed)).collect();
    let later: Vec<String> = departures[index + 1..]
        .iter()
        .filter(|departure| !departure.cancelled)
        .take(2)
        .map(|departure| clock_time(departure.expected))
        .collect();
    let note = if !skipped.is_empty() {
        Some(Note::Cancelled(format!("{} cancelled", skipped.join(", "))))
    } else if !later.is_empty() {
        Some(Note::Later(format!("Then {}", later.join(", "))))
    } else {
        None
    };
    Some(NextSailing { countdown: countdown(next, at), status: status(next), note })
}

fn row(departure: &Departure, at: Timestamp) -> SailingRow {
    let delay = departure.delay_minutes();
    SailingRow {
        time: clock_time(departure.expected),
        delay: (delay > 0).then(|| format!("+{delay}")),
        live: departure.realtime,
        cancelled: departure.cancelled,
        status: if departure.cancelled { "Cancelled".to_string() } else { countdown(departure, at) },
    }
}

fn countdown(departure: &Departure, at: Timestamp) -> String {
    let minutes = departure.expected.duration_since(at).as_mins();
    match (minutes / 60, minutes % 60) {
        _ if minutes < 1 => "Now".to_string(),
        (0, rest) => format!("{rest} min"),
        (hours, 0) => format!("{hours} h"),
        (hours, rest) => format!("{hours} h {rest} min"),
    }
}

fn status(departure: &Departure) -> String {
    let time = clock_time(departure.expected);
    match departure.delay_minutes() {
        delay if delay > 0 => format!("{time} · {delay} min late"),
        _ if departure.realtime => format!("{time} · live"),
        _ => format!("{time} · scheduled"),
    }
}
