use b11::clock_time;
use b11::entur::{Board, Departure, Disruption};
use b11::view::{NextSailing, Note, Reason, SailingRow, Sailings, View};
use jiff::{SignedDuration, Timestamp};

fn now() -> Timestamp {
    "2026-12-26T19:46:40Z".parse().unwrap()
}

fn minute(minutes: i64) -> Timestamp {
    now() + SignedDuration::from_mins(minutes)
}

fn time(minutes: i64) -> String {
    clock_time(minute(minutes))
}

fn sailing(minutes: i64) -> Departure {
    late(minutes, 0)
}

fn late(minutes: i64, delay: i64) -> Departure {
    Departure { aimed: minute(minutes), expected: minute(minutes + delay), realtime: true, cancelled: false }
}

fn scheduled(minutes: i64) -> Departure {
    Departure { realtime: false, ..sailing(minutes) }
}

fn cancelled(departure: Departure) -> Departure {
    Departure { cancelled: true, ..departure }
}

fn message(summary: &str) -> Disruption {
    Disruption { id: summary.into(), summary: summary.into(), details: None }
}

fn view(departures: Vec<Departure>) -> View {
    View::of(Board { departures, ..Board::default() }, None, now())
}

fn next(view: View) -> NextSailing {
    match view.small {
        Sailings::Next(next) => next,
        other => panic!("{other:?}"),
    }
}

fn rows(sailings: Sailings) -> Vec<SailingRow> {
    match sailings {
        Sailings::List { rows } => rows,
        other => panic!("{other:?}"),
    }
}

/// Checks that every size shows the notice.
fn assert_notice(view: &View, expected: Reason, expected_text: &str) {
    for sailings in [&view.small, &view.medium, &view.large] {
        let Sailings::Notice { reason, text } = sailings else { panic!("{sailings:?}") };
        assert_eq!((*reason, text.as_str()), (expected, expected_text));
    }
}

// Countdown

#[test]
fn countdown_wording() {
    for (seconds, text) in [
        (1, "Now"),
        (59, "Now"),
        (60, "1 min"),
        (119, "1 min"),
        (59 * 60, "59 min"),
        (60 * 60, "1 h"),
        (61 * 60, "1 h 1 min"),
        (120 * 60, "2 h"),
        (135 * 60, "2 h 15 min"),
    ] {
        let at = now() + SignedDuration::from_secs(seconds);
        let view = view(vec![Departure { aimed: at, expected: at, realtime: true, cancelled: false }]);
        let Sailings::List { rows } = &view.medium else { panic!("{view:?}") };
        assert_eq!(rows[0].status, text);
        assert_eq!(next(view).countdown, text);
    }
}

#[test]
fn countdown_follows_the_delay() {
    assert_eq!(next(view(vec![late(10, 5)])).countdown, "15 min");
}

// Status

#[test]
fn small_status() {
    let status = |departure| next(view(vec![departure])).status;
    assert_eq!(status(sailing(10)), format!("{} · live", time(10)));
    assert_eq!(status(scheduled(10)), format!("{} · scheduled", time(10)));
    assert_eq!(status(late(10, 5)), format!("{} · 5 min late", time(15)));
    // Early boats aren't called late.
    assert_eq!(status(late(10, -2)), format!("{} · live", time(8)));
}

#[test]
fn row_status() {
    let rows = rows(view(vec![sailing(10), late(20, 5), scheduled(30), late(40, -2)]).medium);
    let shown: Vec<_> =
        rows.iter().map(|row| (row.time.clone(), row.delay.as_deref(), row.live, row.cancelled)).collect();
    assert_eq!(
        shown,
        [
            (time(10), None, true, false),
            (time(25), Some("+5"), true, false),
            (time(30), None, false, false),
            (time(38), None, true, false),
        ]
    );
}

// Cancelled sailings

#[test]
fn small_skips_cancelled_sailings_and_names_them() {
    let next = next(view(vec![cancelled(late(10, 3)), cancelled(sailing(20)), sailing(30), sailing(40)]));
    assert_eq!(next.countdown, "30 min");
    // Named by the timetable, not the expected time.
    assert_eq!(next.note, Some(Note::Cancelled(format!("{}, {} cancelled", time(10), time(20)))));
}

#[test]
fn small_names_the_next_two_that_sail() {
    let next = next(view(vec![sailing(10), cancelled(sailing(20)), late(30, 2), sailing(40), sailing(50)]));
    assert_eq!(next.note, Some(Note::Later(format!("Then {}, {}", time(32), time(40)))));
}

#[test]
fn last_sailing_has_no_note() {
    assert_eq!(next(view(vec![sailing(10)])).note, None);
    assert_eq!(next(view(vec![sailing(10), cancelled(sailing(20))])).note, None);
}

#[test]
fn only_cancelled_sailings() {
    let view = view(vec![cancelled(sailing(10)), cancelled(sailing(20))]);
    assert_eq!(
        view.small,
        Sailings::Notice { reason: Reason::AllCancelled, text: "Upcoming sailings cancelled".into() }
    );
    let rows = rows(view.medium);
    assert_eq!(rows.len(), 2);
    assert!(rows.iter().all(|row| row.cancelled && row.status == "Cancelled"));
}

// Rows

#[test]
fn banner_takes_one_row() {
    let many: Vec<Departure> = (1..=10).map(|number| sailing(number * 10)).collect();
    let counts = |disruptions| {
        let view = View::of(Board { departures: many.clone(), disruptions, problem: None }, None, now());
        (rows(view.medium).len(), rows(view.large).len())
    };
    assert_eq!(counts(vec![]), (4, 8));
    assert_eq!(counts(vec![message("Fog"), message("Ice")]), (3, 7));
}

#[test]
fn banner_counts_the_other_messages() {
    let banner = |disruptions| View::of(Board { disruptions, ..Board::default() }, None, now()).banner;
    assert_eq!(banner(vec![]), None);
    assert_eq!(banner(vec![message("Fog")]).as_deref(), Some("Fog"));
    assert_eq!(banner(vec![message("Fog"), message("Ice")]).as_deref(), Some("Fog (+1 more)"));
}

// Empty and error states

#[test]
fn no_more_sailings() {
    assert_notice(&view(vec![]), Reason::NoMoreToday, "No more sailings today");
}

#[test]
fn error_takes_the_place_of_the_departures() {
    let board = Board { departures: vec![], disruptions: vec![message("Fog")], problem: Some("Unreadable".into()) };
    let view = View::of(board, Some("Offline".into()), now());
    assert_notice(&view, Reason::Error, "Offline");
    assert_eq!(view.banner.as_deref(), Some("Fog"));
    assert_eq!(view.messages, [message("Fog")]);
    assert_eq!(view.problem, None);
}

#[test]
fn problem_without_departures_is_not_no_more_sailings() {
    let view = View::of(Board { problem: Some("Unreadable".into()), ..Board::default() }, None, now());
    assert_notice(&view, Reason::Error, "Unreadable");
    assert_eq!(view.problem, None);
}

#[test]
fn problem_beside_departures() {
    let board = Board { departures: vec![sailing(10)], disruptions: vec![], problem: Some("Unreadable".into()) };
    let view = View::of(board, None, now());
    assert_eq!(view.problem.as_deref(), Some("Unreadable"));
    assert_eq!(rows(view.medium).len(), 1);
}

// What the front ends read

#[test]
fn json_format() {
    let board = Board {
        departures: vec![cancelled(sailing(10)), late(20, 5)],
        disruptions: vec![message("Fog")],
        problem: None,
    };
    let rows = serde_json::json!([
        {"time": time(10), "delay": null, "live": true, "cancelled": true, "status": "Cancelled"},
        {"time": time(25), "delay": "+5", "live": true, "cancelled": false, "status": "25 min"},
    ]);
    assert_eq!(
        serde_json::to_value(View::of(board, None, now())).unwrap(),
        serde_json::json!({
            "line": "B11",
            "route": "Lysaker → Nesoddtangen",
            "banner": "Fog",
            "messages": [{"id": "Fog", "summary": "Fog", "details": null}],
            "problem": null,
            "small": {"kind": "next", "countdown": "25 min", "status": format!("{} · 5 min late", time(25)),
                      "note": {"kind": "cancelled", "text": format!("{} cancelled", time(10))}},
            "medium": {"kind": "list", "rows": rows},
            "large": {"kind": "list", "rows": rows},
        })
    );
    assert_eq!(
        serde_json::to_value(view(vec![]).small).unwrap(),
        serde_json::json!({"kind": "notice", "reason": "noMoreToday", "text": "No more sailings today"})
    );
}
