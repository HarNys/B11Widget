use std::cell::Cell;

use b11::board::{BoardStore, LoadedBoard, Reuse};
use b11::clock_time;
use b11::entur::{Board, Departure, Disruption, EnturError};
use jiff::{SignedDuration, Timestamp};

/// A store in a folder of its own, removed afterwards.
struct Store {
    folder: std::path::PathBuf,
    fetches: Cell<u32>,
}

impl Store {
    fn new(test: &str) -> Self {
        let folder = std::env::temp_dir().join(format!("b11-{test}-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        Store { folder, fetches: Cell::new(0) }
    }

    fn load(&self, minutes: f64, reuse: Reuse, fetch: impl FnOnce() -> Result<Board, EnturError>) -> LoadedBoard {
        BoardStore { file: self.folder.join("board.json") }.load(reuse, minute(minutes), || {
            self.fetches.set(self.fetches.get() + 1);
            fetch()
        })
    }

    fn online(&self, minutes: f64) -> LoadedBoard {
        self.reusing(minutes, Reuse::Never)
    }

    fn reusing(&self, minutes: f64, reuse: Reuse) -> LoadedBoard {
        self.load(minutes, reuse, || Ok(board(&[30.0, 90.0])))
    }

    fn offline(&self, minutes: f64) -> LoadedBoard {
        self.load(minutes, Reuse::Never, || Err(no_network()))
    }
}

impl Drop for Store {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.folder);
    }
}

fn no_network() -> EnturError {
    EnturError::Unreachable(ureq::Error::HostNotFound)
}

fn minute(minutes: f64) -> Timestamp {
    let now: Timestamp = "2026-12-26T19:46:40Z".parse().unwrap();
    now + SignedDuration::from_secs_f64(minutes * 60.0)
}

fn sailing(minutes: f64) -> Departure {
    Departure { aimed: minute(minutes), expected: minute(minutes), realtime: true, cancelled: false }
}

fn board(sailings: &[f64]) -> Board {
    Board { departures: sailings.iter().map(|&minutes| sailing(minutes)).collect(), ..Board::default() }
}

fn fog() -> Disruption {
    Disruption { id: "1".into(), summary: "Fog".into(), details: None }
}

fn failed_lookup() -> Board {
    Board { departures: vec![], disruptions: vec![fog()], problem: Some("Lookup failed".into()) }
}

const UNREACHABLE: Option<&str> = Some("Couldn't reach Entur");

// Fresh

#[test]
fn fetched_board_is_shown_as_is() {
    let loaded = Store::new("fresh").online(0.0);
    assert_eq!(loaded.content(minute(0.0)), (board(&[30.0, 90.0]), None));
    assert_eq!(loaded.next_refresh(minute(0.0)), minute(10.0));
}

#[test]
fn fetched_messages_are_shown() {
    let with_message = Board { disruptions: vec![fog()], ..board(&[30.0]) };
    let loaded = Store::new("messages").load(0.0, Reuse::Never, || Ok(with_message));
    assert_eq!(loaded.content(minute(0.0)).0.disruptions, [fog()]);
}

#[test]
fn partly_readable_board_replaces_the_saved_one() {
    let store = Store::new("partial");
    store.online(0.0);
    let partial = Board { problem: Some("1 unreadable".into()), ..board(&[45.0]) };
    let loaded = store.load(10.0, Reuse::Never, || Ok(partial.clone()));
    assert_eq!(loaded.content(minute(10.0)), (partial, None));
}

#[test]
fn click_reuses_board_without_postponing_the_refresh() {
    let store = Store::new("click");
    store.online(0.0);
    let loaded = store.reusing(8.0, Reuse::AfterClick);
    assert_eq!(store.fetches.get(), 1);
    assert_eq!(loaded.next_refresh(minute(8.0)), minute(10.0));
}

#[test]
fn click_on_overdue_board_refreshes_soon() {
    let store = Store::new("overdue");
    store.online(0.0);
    let loaded = store.reusing(14.0, Reuse::AfterClick);
    assert_eq!(store.fetches.get(), 1);
    assert_eq!(loaded.next_refresh(minute(14.0)), minute(15.0));
}

#[test]
fn refresh_without_click_always_fetches() {
    let store = Store::new("always");
    store.online(0.0);
    store.online(0.0);
    store.online(1.0);
    assert_eq!(store.fetches.get(), 3);
}

// Asking every minute

#[test]
fn asking_every_minute_fetches_when_due() {
    let store = Store::new("due");
    for minutes in 0..=20 {
        store.reusing(minutes.into(), Reuse::UntilDue);
    }
    assert_eq!(store.fetches.get(), 3);
}

#[test]
fn asking_every_minute_retries_sooner_after_a_failure() {
    let store = Store::new("retry");
    for minutes in 0..=10 {
        store.load(minutes.into(), Reuse::UntilDue, || Err(no_network()));
    }
    assert_eq!(store.fetches.get(), 3);
}

#[test]
fn a_clock_set_back_does_not_stop_the_refreshes() {
    let store = Store::new("clock");
    store.online(0.0);
    store.reusing(-30.0, Reuse::UntilDue);
    assert_eq!(store.fetches.get(), 2);
}

#[test]
fn unreadable_saved_board_is_fetched_again() {
    let store = Store::new("corrupt");
    std::fs::write(store.folder.join("board.json"), "{").unwrap();
    let loaded = store.reusing(0.0, Reuse::UntilDue);
    assert_eq!(loaded.content(minute(0.0)).0.departures.len(), 2);
}

// Stale

#[test]
fn click_on_stale_board_fetches() {
    let store = Store::new("stale");
    store.online(0.0);
    let loaded = store.reusing(15.0, Reuse::AfterClick);
    assert_eq!(store.fetches.get(), 2);
    assert_eq!(loaded.fetched, minute(15.0));
}

#[test]
fn departed_sailings_are_left_out() {
    let loaded = Store::new("departed").online(0.0);
    assert_eq!(loaded.content(minute(31.0)).0.departures.len(), 1);
}

// Offline

#[test]
fn offline_shows_saved_departures_with_their_time() {
    let store = Store::new("offline");
    store.online(0.0);
    let loaded = store.offline(20.0);
    let (shown, error) = loaded.content(minute(20.0));
    assert_eq!(error, None);
    assert_eq!(shown.departures.iter().map(|sailing| sailing.realtime).collect::<Vec<_>>(), [false, false]);
    let expected = format!("Couldn't reach Entur. Showing departures from {}", clock_time(minute(0.0)));
    assert_eq!(shown.problem, Some(expected));
    assert_eq!(loaded.next_refresh(minute(20.0)), minute(25.0));
}

#[test]
fn offline_keeps_delays_and_cancellations() {
    let sailings = |realtime| {
        vec![
            Departure { expected: minute(35.0), realtime, ..sailing(30.0) },
            Departure { cancelled: true, realtime, ..sailing(60.0) },
        ]
    };
    let store = Store::new("delays");
    store.load(0.0, Reuse::Never, || Ok(Board { departures: sailings(true), ..Board::default() }));
    assert_eq!(store.offline(20.0).content(minute(20.0)).0.departures, sailings(false));
}

#[test]
fn departed_sailings_are_left_out_offline() {
    let store = Store::new("departed-offline");
    store.online(0.0);
    let shown = store.offline(20.0).content(minute(31.0)).0;
    assert_eq!(shown.departures.iter().map(|sailing| sailing.expected).collect::<Vec<_>>(), [minute(90.0)]);
}

#[test]
fn click_while_offline_keeps_the_error() {
    let store = Store::new("click-offline");
    store.online(0.0);
    store.offline(20.0);
    let loaded = store.reusing(21.0, Reuse::AfterClick);
    assert_eq!(store.fetches.get(), 2);
    assert!(loaded.content(minute(21.0)).0.problem.is_some());
}

#[test]
fn repeated_failures_do_not_make_saved_departures_newer() {
    let store = Store::new("repeated");
    store.online(0.0);
    store.offline(30.0);
    let (shown, error) = store.offline(58.0).content(minute(60.0));
    assert_eq!(shown.departures, []);
    assert_eq!(error.as_deref(), UNREACHABLE);
}

#[test]
fn saved_departures_expire_between_refreshes() {
    let store = Store::new("expire");
    store.online(0.0);
    let loaded = store.offline(58.0);
    assert_eq!(loaded.content(minute(59.0)).1, None);
    assert_eq!(loaded.content(minute(60.0)).1.as_deref(), UNREACHABLE);
}

#[test]
fn offline_with_nothing_saved_is_an_error() {
    let loaded = Store::new("nothing").offline(0.0);
    assert_eq!(loaded.content(minute(0.0)).1.as_deref(), UNREACHABLE);
    assert_eq!(loaded.next_refresh(minute(0.0)), minute(5.0));
}

#[test]
fn offline_after_the_last_saved_sailing_is_an_error() {
    let store = Store::new("last");
    store.load(0.0, Reuse::Never, || Ok(board(&[10.0])));
    assert_eq!(store.offline(20.0).content(minute(20.0)).1.as_deref(), UNREACHABLE);
}

#[test]
fn works_again_when_back_online() {
    let store = Store::new("back");
    store.online(0.0);
    store.offline(20.0);
    let loaded = store.online(25.0);
    assert_eq!(loaded.content(minute(25.0)).0.problem, None);
    assert_eq!(loaded.fetched, minute(25.0));
}

// Failed lookup

#[test]
fn failed_lookup_keeps_saved_departures_and_new_messages() {
    let store = Store::new("lookup");
    store.online(0.0);
    let loaded = store.load(10.0, Reuse::Never, || Ok(failed_lookup()));
    let shown = loaded.content(minute(10.0)).0;
    assert_eq!(shown.departures.len(), 2);
    assert_eq!(shown.disruptions, [fog()]);
    assert!(shown.problem.unwrap().starts_with("Lookup failed. Showing departures from"));
    assert_eq!(loaded.next_refresh(minute(10.0)), minute(15.0));
}

#[test]
fn failed_lookup_with_nothing_saved_keeps_its_problem() {
    let loaded = Store::new("lookup-nothing").load(0.0, Reuse::Never, || Ok(failed_lookup()));
    assert_eq!(loaded.content(minute(0.0)).0.problem.as_deref(), Some("Lookup failed"));
    assert_eq!(loaded.next_refresh(minute(0.0)), minute(5.0));
}

#[test]
fn new_messages_outlive_saved_departures() {
    let store = Store::new("outlive");
    store.online(0.0);
    let (shown, error) = store.load(58.0, Reuse::Never, || Ok(failed_lookup())).content(minute(60.0));
    assert_eq!(shown.departures, []);
    assert_eq!(error.as_deref(), Some("Lookup failed"));
    assert_eq!(shown.disruptions, [fog()]);

    let retry = store.offline(63.0);
    let (shown, error) = retry.content(minute(63.0));
    assert_eq!(error.as_deref(), UNREACHABLE);
    assert_eq!(shown.disruptions, [fog()]);
    assert_eq!(retry.content(minute(118.0)).0.disruptions, []);
}

// Several widgets at once

#[test]
fn failure_does_not_replace_board_fetched_meanwhile() {
    let store = Store::new("race");
    store.online(0.0);
    // The other widget starts slightly earlier and finishes first.
    let loaded = store.load(10.0, Reuse::Never, || {
        store.online(9.99);
        Err(no_network())
    });
    assert_eq!(loaded.content(minute(10.0)), (board(&[30.0, 90.0]), None));
    let clicked = store.reusing(11.0, Reuse::AfterClick);
    assert_eq!(clicked.content(minute(11.0)).0.problem, None);
}

#[test]
fn failed_lookup_does_not_replace_board_fetched_meanwhile() {
    let store = Store::new("race-lookup");
    let loaded = store.load(10.0, Reuse::Never, || {
        store.online(9.99);
        Ok(failed_lookup())
    });
    assert_eq!(loaded.content(minute(10.0)).0.problem, None);
}
