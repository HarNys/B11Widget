use std::fs::OpenOptions;
use std::io::{self, Read, Seek, Write};
use std::path::PathBuf;

use jiff::Timestamp;

pub const MAX_BYTES: usize = 64 * 1024;

/// A small error log. The oldest lines go first when it reaches its size limit.
pub struct ErrorLog {
    pub file: PathBuf,
}

impl ErrorLog {
    /// Does nothing if the file can't be written, since there is nowhere to report that.
    pub fn write(&self, message: &str) {
        let _ = self.try_write(message);
    }

    fn try_write(&self, message: &str) -> io::Result<()> {
        let mut file = OpenOptions::new().read(true).write(true).create(true).truncate(false).open(&self.file)?;
        // Several widgets can log at the same time, and each write replaces the whole file.
        file.lock()?;
        let mut log = Vec::new();
        file.read_to_end(&mut log)?;
        log.extend(format!("{:.0} {message}\n", Timestamp::now()).into_bytes());
        if log.len() > MAX_BYTES {
            // Keep the newest half, starting at a whole line.
            let half = &log[log.len() - MAX_BYTES / 2..];
            let start = half.iter().position(|&byte| byte == b'\n').map_or(half.len(), |newline| newline + 1);
            log = half[start..].to_vec();
        }
        file.rewind()?;
        file.set_len(0)?;
        file.write_all(&log)
    }
}
