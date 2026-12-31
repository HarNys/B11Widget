use std::collections::HashSet;
use std::fmt;
use std::time::Duration;

use jiff::{SignedDuration, Timestamp};
use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::error_log::ErrorLog;

pub const LINE_NAME: &str = "B11";
pub const ROUTE: &str = "Lysaker → Nesoddtangen";
const STOP_PLACE_ID: &str = "NSR:StopPlace:58377"; // Lysaker brygge
const LINE_ID: &str = "RUT:Line:3811"; // B11 Lysaker - Nesoddtangen

const ENDPOINT: &str = "https://api.entur.io/journey-planner/v3/graphql";
const CLIENT_NAME: &str = "b11widget";
const TIMEOUT: Duration = Duration::from_secs(15);
/// Far more than ten departures need.
const MAX_ANSWER_BYTES: u64 = 4 * 1024 * 1024;

const QUERY: &str = "
query($stop: String!, $line: ID!) {
  line(id: $line) {
    situations { ...situation }
  }
  stopPlace(id: $stop) {
    estimatedCalls(numberOfDepartures: 10, timeRange: 86400, whiteListed: { lines: [$line] }) {
      aimedDepartureTime
      expectedDepartureTime
      realtime
      cancellation
      situations { ...situation }
    }
  }
}

fragment situation on PtSituationElement {
  id
  summary { value language }
  description { value language }
  advice { value language }
  validityPeriod { startTime endTime }
}
";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Departure {
    pub aimed: Timestamp,
    pub expected: Timestamp,
    pub realtime: bool,
    pub cancelled: bool,
}

impl Departure {
    pub fn delay_minutes(&self) -> i64 {
        (self.expected.duration_since(self.aimed).as_secs_f64() / 60.0).round() as i64
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Disruption {
    pub id: String,
    pub summary: String,
    /// Full message text, including Ruter's advice when there is any.
    pub details: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Board {
    pub departures: Vec<Departure>,
    pub disruptions: Vec<Disruption>,
    /// Set when something in Entur's answer is missing or unreadable, saying what.
    pub problem: Option<String>,
}

#[derive(Debug)]
pub enum EnturError {
    Unreachable(ureq::Error),
    BadStatus(u16),
    Unreadable(serde_json::Error),
    UnknownStop,
    /// Entur reported errors instead of an answer.
    Failed(Vec<String>),
}

/// What to tell the user. The details are in the `Debug` form, which goes in the log.
impl fmt::Display for EnturError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Self::Unreachable(_) => write!(f, "Couldn't reach Entur"),
            Self::BadStatus(status) => write!(f, "Entur answered with an error (HTTP {status})"),
            Self::Unreadable(_) => write!(f, "Couldn't read Entur's answer"),
            Self::UnknownStop => write!(f, "Entur doesn't know this stop"),
            Self::Failed(_) => write!(f, "Entur couldn't look up the departures"),
        }
    }
}

impl std::error::Error for EnturError {}

/// Fetches the board, logging anything that goes wrong.
pub fn fetch_board(log: &ErrorLog) -> Result<Board, EnturError> {
    let result = fetch_data().and_then(|data| read_board(&data, Timestamp::now()));
    match &result {
        Ok(Board { problem: Some(problem), .. }) => log.write(problem),
        Ok(_) => {}
        Err(error) => log.write(&format!("{error}: {error:?}")),
    }
    result
}

fn fetch_data() -> Result<Vec<u8>, EnturError> {
    let agent: ureq::Agent =
        ureq::Agent::config_builder().timeout_global(Some(TIMEOUT)).http_status_as_error(false).build().into();
    let body = json!({ "query": QUERY, "variables": { "stop": STOP_PLACE_ID, "line": LINE_ID } });
    let mut response = agent
        .post(ENDPOINT)
        .header("Content-Type", "application/json")
        .header("ET-Client-Name", CLIENT_NAME)
        .send(body.to_string())
        .map_err(EnturError::Unreachable)?;
    if response.status() != 200 {
        return Err(EnturError::BadStatus(response.status().as_u16()));
    }
    response.body_mut().with_config().limit(MAX_ANSWER_BYTES).read_to_vec().map_err(EnturError::Unreachable)
}

/// Reads Entur's answer as it applies at `now`. Doesn't touch the network.
pub fn read_board(answer: &[u8], now: Timestamp) -> Result<Board, EnturError> {
    let response: Response = serde_json::from_slice(answer).map_err(EnturError::Unreadable)?;
    let errors: Vec<String> = response.errors.unwrap_or_default().into_iter().map(|error| error.message).collect();
    // Both an unknown stop and a failed lookup give HTTP 200 and no stop place. Only a failure has errors.
    let Some(data) = response.data else { return Err(EnturError::Failed(errors)) };
    let found_stop = data.stop_place.is_some();
    if !found_stop && errors.is_empty() {
        return Err(EnturError::UnknownStop);
    }
    let calls = data.stop_place.map(|stop| stop.estimated_calls).unwrap_or_default();

    let mut departures = Vec::new();
    let mut unreadable = Vec::new();
    for call in &calls {
        match (call.aimed_departure_time.parse(), call.expected_departure_time.parse()) {
            (Ok(aimed), Ok(expected)) => {
                departures.push(Departure { aimed, expected, realtime: call.realtime, cancelled: call.cancellation })
            }
            _ => unreadable.push(format!("{} / {}", call.aimed_departure_time, call.expected_departure_time)),
        }
    }

    let mut problems = Vec::new();
    if !unreadable.is_empty() {
        let count = match unreadable.len() {
            1 => "1 departure".to_string(),
            count => format!("{count} departures"),
        };
        problems.push(format!("Couldn't read the time of {count}: {}", unreadable.join(", ")));
    }
    if !errors.is_empty() {
        let what = if found_stop { "Entur reported an error" } else { "Entur couldn't look up the departures" };
        problems.push(format!("{what}: {}", errors.join(", ")));
    }

    // Line-wide messages plus ones attached to individual sailings, deduplicated.
    let mut seen = HashSet::new();
    let disruptions: Vec<Disruption> = data
        .line
        .and_then(|line| line.situations)
        .into_iter()
        .chain(calls.into_iter().filter_map(|call| call.situations))
        .flatten()
        .filter(|situation| seen.insert(situation.id.clone()))
        .filter_map(|situation| situation.disruption(now))
        .collect();

    // A failed lookup can still come with messages for the line, which are worth showing.
    if !found_stop && disruptions.is_empty() {
        return Err(EnturError::Failed(errors));
    }
    let problem = (!problems.is_empty()).then(|| problems.join("\n"));
    Ok(Board { departures, disruptions, problem })
}

#[derive(Deserialize)]
struct Response {
    data: Option<Data>,
    errors: Option<Vec<ResponseError>>,
}

#[derive(Deserialize)]
struct ResponseError {
    message: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Data {
    line: Option<Line>,
    stop_place: Option<StopPlace>,
}

#[derive(Deserialize)]
struct Line {
    situations: Option<Vec<Situation>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct StopPlace {
    estimated_calls: Vec<Call>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Call {
    aimed_departure_time: String,
    expected_departure_time: String,
    realtime: bool,
    cancellation: bool,
    situations: Option<Vec<Situation>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Situation {
    id: String,
    summary: Option<Vec<Text>>,
    description: Option<Vec<Text>>,
    advice: Option<Vec<Text>>,
    validity_period: Option<Validity>,
}

#[derive(Deserialize)]
struct Text {
    value: String,
    language: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Validity {
    start_time: Option<String>,
    end_time: Option<String>,
}

impl Situation {
    /// The message to show, unless it is over, more than a day away or has no text.
    fn disruption(self, now: Timestamp) -> Option<Disruption> {
        let time = |text: &Option<String>| text.as_ref()?.parse::<Timestamp>().ok();
        if let Some(validity) = &self.validity_period {
            if time(&validity.end_time).is_some_and(|end| end < now) {
                return None;
            }
            if time(&validity.start_time).is_some_and(|start| start > now + SignedDuration::from_hours(24)) {
                return None;
            }
        }
        let details: Vec<String> =
            [preferred_text(self.description), preferred_text(self.advice)].into_iter().flatten().collect();
        Some(Disruption {
            id: self.id,
            summary: preferred_text(self.summary)?,
            details: (!details.is_empty()).then(|| details.join("\n")),
        })
    }
}

/// English if available, otherwise the first language. Entur sends empty strings for missing texts.
fn preferred_text(texts: Option<Vec<Text>>) -> Option<String> {
    let mut filled: Vec<Text> = texts?.into_iter().filter(|text| !text.value.is_empty()).collect();
    let english = filled.iter().position(|text| text.language.as_deref() == Some("en"));
    (!filled.is_empty()).then(|| filled.swap_remove(english.unwrap_or(0)).value)
}
