//! Prints what the widget shows right now as JSON. Meant to be run every minute: it only asks Entur when a refresh
//! is due.

use std::error::Error;
use std::fs::{self, File};
use std::path::PathBuf;

use b11::board::{BoardStore, Reuse};
use b11::entur;
use b11::error_log::ErrorLog;
use b11::view::View;
use jiff::Timestamp;

fn main() -> Result<(), Box<dyn Error>> {
    let folder = cache_folder()?;
    fs::create_dir_all(&folder)?;
    // There is a bar on every monitor. The first one fetches while the others wait and reuse its board.
    let lock = File::create(folder.join("lock"))?;
    lock.lock()?;

    let log = ErrorLog { file: folder.join("errors.log") };
    let store = BoardStore { file: folder.join("board.json") };
    let loaded = store.load(Reuse::UntilDue, Timestamp::now(), || entur::fetch_board(&log));
    // Asking Entur can take a while, so count down from the time it is now.
    println!("{}", serde_json::to_string(&View::new(&loaded, Timestamp::now()))?);
    Ok(())
}

fn cache_folder() -> Result<PathBuf, Box<dyn Error>> {
    let folder = |name| std::env::var_os(name).map(PathBuf::from).filter(|path| path.is_absolute());
    let cache = folder("XDG_CACHE_HOME").or_else(|| Some(folder("HOME")?.join(".cache")));
    Ok(cache.ok_or("Neither XDG_CACHE_HOME nor HOME is set")?.join("b11"))
}
