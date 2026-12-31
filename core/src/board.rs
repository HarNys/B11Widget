use std::fs;
use std::io;
use std::path::PathBuf;

use jiff::{SignedDuration, Timestamp};
use serde::{Deserialize, Serialize};

use crate::clock_time;
use crate::entur::{Board, Departure, EnturError};

/// How long saved departures and messages can stand in for ones that couldn't be fetched.
const MAX_AGE: SignedDuration = SignedDuration::from_mins(60);
/// How long a click can reuse the last board. Longer than the refresh interval, since macOS can refresh late.
const MAX_REUSE_AGE: SignedDuration = SignedDuration::from_mins(15);
const REFRESH_INTERVAL: SignedDuration = SignedDuration::from_mins(10);
const RETRY_INTERVAL: SignedDuration = SignedDuration::from_mins(5);

/// When the last board will do, without asking Entur.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Reuse {
    Never,
    /// After a click, which shouldn't wait for the network.
    AfterClick,
    /// Until the next refresh is due, for widgets that ask every minute.
    UntilDue,
}

/// Fetches the board and remembers it. The only place that decides how old a board may be.
pub struct BoardStore {
    pub file: PathBuf,
}

impl BoardStore {
    /// The board to show at `now`.
    pub fn load(&self, reuse: Reuse, now: Timestamp, fetch: impl FnOnce() -> Result<Board, EnturError>) -> LoadedBoard {
        let last = self.saved(now);
        let before = last.as_ref().map(|last| last.fetched);
        if let Some(last) = last {
            let max_age = match reuse {
                Reuse::Never => SignedDuration::ZERO,
                Reuse::AfterClick => MAX_REUSE_AGE,
                Reuse::UntilDue => last.refresh_interval(),
            };
            if age(last.attempted, now) < max_age {
                return last;
            }
        }

        let fetched = fetch();
        // Read again, because another widget can have fetched meanwhile.
        let last = self.saved(now);
        let result = match (fetched, last) {
            (Ok(Board { departures, disruptions, problem: Some(problem) }), Some(last))
                if departures.is_empty() && last.has_departures(now) =>
            {
                if last.is_newer(before) {
                    return last;
                }
                // Only the messages arrived, so keep the last departures.
                LoadedBoard {
                    board: Board { departures: last.board.departures, disruptions, problem: None },
                    fetched: last.fetched,
                    messages_fetched: now,
                    attempted: now,
                    failure: Some(problem),
                }
            }
            (Ok(board), _) => LoadedBoard { board, fetched: now, messages_fetched: now, attempted: now, failure: None },
            (Err(_), Some(last)) if last.is_newer(before) => return last,
            (Err(error), Some(last)) => LoadedBoard { attempted: now, failure: Some(error.to_string()), ..last },
            (Err(error), None) => LoadedBoard {
                board: Board::default(),
                fetched: now,
                messages_fetched: now,
                attempted: now,
                failure: Some(error.to_string()),
            },
        };
        if let Err(error) = self.save(&result) {
            eprintln!("Couldn't save the board to {}: {error}", self.file.display());
        }
        result
    }

    /// The last board, if any of it is still recent enough to show.
    fn saved(&self, now: Timestamp) -> Option<LoadedBoard> {
        let last: LoadedBoard = serde_json::from_slice(&fs::read(&self.file).ok()?).ok()?;
        (age(last.messages_fetched, now) < MAX_AGE).then_some(last)
    }

    /// Replaces the file in one go, so that nobody reads half a board.
    fn save(&self, board: &LoadedBoard) -> io::Result<()> {
        let new = self.file.with_extension(format!("{}.new", std::process::id()));
        fs::write(&new, serde_json::to_vec(board)?)?;
        fs::rename(&new, &self.file)
    }
}

/// Never negative, so a changed clock can't make a board look new forever.
fn age(of: Timestamp, now: Timestamp) -> SignedDuration {
    now.duration_since(of).abs()
}

/// A board and how it was obtained.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LoadedBoard {
    pub board: Board,
    /// When the departures came from Entur.
    pub fetched: Timestamp,
    /// When the messages came from Entur. Later than `fetched` if the departures were missing that time.
    pub messages_fetched: Timestamp,
    /// When we last asked Entur, whether or not it worked.
    pub attempted: Timestamp,
    /// Why the departures are older than the last attempt.
    pub failure: Option<String>,
}

impl LoadedBoard {
    /// Whether another widget fetched this since `before`.
    fn is_newer(&self, before: Option<Timestamp>) -> bool {
        self.failure.is_none() && Some(self.fetched) != before
    }

    /// Whether there are departures ahead that are recent enough to show in place of missing ones.
    fn has_departures(&self, at: Timestamp) -> bool {
        age(self.fetched, at) < MAX_AGE && self.board.departures.iter().any(|departure| departure.expected > at)
    }

    fn refresh_interval(&self) -> SignedDuration {
        let failed = self.failure.is_some() || (self.board.departures.is_empty() && self.board.problem.is_some());
        if failed { RETRY_INTERVAL } else { REFRESH_INTERVAL }
    }

    /// When to ask Entur again. Counted from the last attempt, so that clicks don't postpone it.
    pub fn next_refresh(&self, now: Timestamp) -> Timestamp {
        // Not at once, because a refresh right after a click reuses the same board.
        (self.attempted + self.refresh_interval()).max(now + SignedDuration::from_mins(1))
    }

    /// What to show at `at`: the departures still ahead, or an error in place of them.
    pub fn content(&self, at: Timestamp) -> (Board, Option<String>) {
        let ahead = self.board.departures.iter().filter(|departure| departure.expected > at).cloned();
        let Some(failure) = &self.failure else {
            return (Board { departures: ahead.collect(), ..self.board.clone() }, None);
        };
        let recent_messages = age(self.messages_fetched, at) < MAX_AGE;
        let disruptions = if recent_messages { self.board.disruptions.clone() } else { Vec::new() };
        if !self.has_departures(at) {
            return (Board { departures: Vec::new(), disruptions, problem: None }, Some(failure.clone()));
        }
        // Saved times are no longer live.
        let departures = ahead.map(|departure| Departure { realtime: false, ..departure }).collect();
        let mut problem = format!("{failure}. Showing departures from {}", clock_time(self.fetched));
        if let Some(other) = &self.board.problem {
            problem = format!("{problem}\n{other}");
        }
        (Board { departures, disruptions, problem: Some(problem) }, None)
    }
}
