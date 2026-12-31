use std::fs;
use std::thread;

use b11::error_log::{ErrorLog, MAX_BYTES};

fn log(test: &str) -> ErrorLog {
    let file = std::env::temp_dir().join(format!("b11-{test}-{}.log", std::process::id()));
    let _ = fs::remove_file(&file);
    ErrorLog { file }
}

#[test]
fn stays_small_and_keeps_the_newest_lines() {
    let log = log("small");
    let filler = "x".repeat(1000);
    for number in 1..=100 {
        log.write(&format!("{number} {filler}"));
    }
    let text = fs::read_to_string(&log.file).unwrap();
    fs::remove_file(&log.file).unwrap();
    assert!(text.len() <= MAX_BYTES);
    assert!(text.lines().last().unwrap().contains(" 100 x"));
    assert!(text.lines().all(|line| line.starts_with("20") && line.ends_with(&filler)));
}

#[test]
fn concurrent_writes_keep_every_line() {
    let log = log("concurrent");
    thread::scope(|scope| {
        for number in 0..50 {
            let log = &log;
            scope.spawn(move || log.write(&format!("line {number}")));
        }
    });
    let text = fs::read_to_string(&log.file).unwrap();
    fs::remove_file(&log.file).unwrap();
    assert_eq!(text.lines().count(), 50);
}
