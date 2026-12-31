//! Fetches B11 departures and decides what the widgets show, so that each platform only has to draw it.

pub mod board;
pub mod entur;
pub mod error_log;
pub mod view;

use jiff::{Timestamp, tz::TimeZone};

/// A time of day as shown to the user.
pub fn clock_time(at: Timestamp) -> String {
    at.to_zoned_datetime(TimeZone::system()).strftime("%H:%M").to_string()
}
