use b11::entur::{Board, EnturError, read_board};
use jiff::{SignedDuration, Timestamp};
use serde_json::{Value, json};

const SAVED_BOARD: &[u8] = include_bytes!("../../B11WidgetTests/Responses/board.json");
const UNKNOWN_STOP: &[u8] = include_bytes!("../../B11WidgetTests/Responses/unknown-stop.json");

fn now() -> Timestamp {
    "2026-12-28T15:00:00+01:00".parse().unwrap()
}

fn read(situations: Value, calls: Value) -> Board {
    let answer = json!({"data": {"line": {"situations": situations}, "stopPlace": {"estimatedCalls": calls}}});
    read_board(answer.to_string().as_bytes(), now()).unwrap()
}

fn call(aimed: &str, situations: Value) -> Value {
    json!({"aimedDepartureTime": aimed, "expectedDepartureTime": "2026-12-28T15:19:00+01:00",
           "realtime": true, "cancellation": false, "situations": situations})
}

fn readable_call(situations: Value) -> Value {
    call("2026-12-28T15:19:00+01:00", situations)
}

fn situation(id: &str) -> Value {
    situation_during(id, None, None)
}

fn situation_during(id: &str, start: Option<&str>, end: Option<&str>) -> Value {
    json!({"id": id, "summary": [{"value": "Message", "language": "en"}],
           "validityPeriod": {"startTime": start, "endTime": end}})
}

fn ids(board: &Board) -> Vec<&str> {
    board.disruptions.iter().map(|disruption| disruption.id.as_str()).collect()
}

fn summaries(board: &Board) -> Vec<&str> {
    board.disruptions.iter().map(|disruption| disruption.summary.as_str()).collect()
}

// Saved responses

#[test]
fn reads_saved_board() {
    let board = read_board(SAVED_BOARD, now()).unwrap();
    assert_eq!(board.departures.len(), 9);
    assert_eq!(board.departures[0].aimed, now() + SignedDuration::from_mins(19));
    assert_eq!(board.problem, None);
    // The same message is on the line and on every sailing.
    assert_eq!(summaries(&board), ["Ruteendring i juleferien"]);
    let details = board.disruptions[0].details.as_deref().unwrap();
    assert!(details.starts_with("I juleferien") && !details.ends_with('\n'), "{details}");
}

#[test]
fn saved_message_is_gone_after_it_expires() {
    let later = now() + SignedDuration::from_hours(7 * 24);
    assert_eq!(read_board(SAVED_BOARD, later).unwrap().disruptions, []);
}

#[test]
fn unknown_stop_is_an_error() {
    let error = read_board(UNKNOWN_STOP, now()).unwrap_err();
    assert!(matches!(error, EnturError::UnknownStop), "{error:?}");
    assert_eq!(error.to_string(), "Entur doesn't know this stop");
}

// Departures

#[test]
fn no_sailings_is_an_empty_board() {
    assert_eq!(read(json!([]), json!([])), Board::default());
}

#[test]
fn unreadable_time_keeps_the_other_departures() {
    let board = read(json!([]), json!([call("soon", json!([])), readable_call(json!([]))]));
    assert_eq!(board.departures.len(), 1);
    assert_eq!(
        board.problem.as_deref(),
        Some("Couldn't read the time of 1 departure: soon / 2026-12-28T15:19:00+01:00")
    );
}

#[test]
fn only_unreadable_times_keeps_the_messages() {
    let board = read(json!([situation("a")]), json!([call("soon", json!([])), call("later", json!([]))]));
    assert_eq!(board.departures, []);
    assert_eq!(ids(&board), ["a"]);
    assert!(board.problem.unwrap().starts_with("Couldn't read the time of 2 departures"));
}

// Errors from Entur

#[test]
fn failed_lookup_is_not_an_unknown_stop() {
    for answer in [
        r#"{"errors": [{"message": "Timeout"}], "data": {"line": null, "stopPlace": null}}"#,
        r#"{"errors": [{"message": "Timeout"}], "data": null}"#,
    ] {
        let error = read_board(answer.as_bytes(), now()).unwrap_err();
        assert!(matches!(&error, EnturError::Failed(errors) if errors == &["Timeout"]), "{error:?}");
        assert_eq!(error.to_string(), "Entur couldn't look up the departures");
        assert!(format!("{error:?}").contains("Timeout"), "The reason should reach the log");
    }
}

#[test]
fn failed_lookup_keeps_the_line_messages() {
    let read = |situation: Value| {
        let answer = json!({"errors": [{"message": "Timeout"}],
                            "data": {"line": {"situations": [situation]}, "stopPlace": null}});
        read_board(answer.to_string().as_bytes(), now())
    };
    let board = read(situation("a")).unwrap();
    assert_eq!(board.departures, []);
    assert_eq!(ids(&board), ["a"]);
    assert_eq!(board.problem.as_deref(), Some("Entur couldn't look up the departures: Timeout"));

    // Nothing worth showing when the message has expired.
    assert!(read(situation_during("a", None, Some("2026-12-28T14:59:00+01:00"))).is_err());
}

#[test]
fn error_alongside_departures_is_a_problem() {
    let answer = r#"{"errors": [{"message": "Timeout"}], "data": {"line": null, "stopPlace": {"estimatedCalls": []}}}"#;
    let board = read_board(answer.as_bytes(), now()).unwrap();
    assert_eq!(board.problem.as_deref(), Some("Entur reported an error: Timeout"));
}

#[test]
fn unreadable_answer_is_an_error() {
    assert_eq!(read_board(b"<html>", now()).unwrap_err().to_string(), "Couldn't read Entur's answer");
}

// Messages

#[test]
fn message_validity() {
    let situations = json!([
        situation_during("expired", Some("2026-12-01T00:00:00+01:00"), Some("2026-12-28T14:59:00+01:00")),
        situation_during("current", Some("2026-12-01T00:00:00+01:00"), Some("2026-12-28T15:01:00+01:00")),
        situation_during("within a day", Some("2026-12-29T14:59:00+01:00"), None),
        situation_during("later", Some("2026-12-29T15:01:00+01:00"), None),
        situation("open-ended"),
    ]);
    assert_eq!(ids(&read(situations, json!([]))), ["current", "within a day", "open-ended"]);
}

#[test]
fn messages_are_deduplicated_across_line_and_sailings() {
    let calls = json!([readable_call(json!([situation("a"), situation("b")])), readable_call(json!([situation("b")]))]);
    assert_eq!(ids(&read(json!([situation("a")]), calls)), ["a", "b"]);
}

#[test]
fn prefers_english_and_skips_empty_texts() {
    let board = read(
        json!([
            {"id": "both", "summary": [{"value": "Norsk", "language": "no"}, {"value": "English", "language": "en"}]},
            {"id": "empty English", "summary": [{"value": "Norsk", "language": "no"}, {"value": "", "language": "en"}]},
            {"id": "no text", "summary": [{"value": "", "language": null}]},
        ]),
        json!([]),
    );
    assert_eq!(summaries(&board), ["English", "Norsk"]);
    assert!(board.disruptions.iter().all(|disruption| disruption.details.is_none()));
}
