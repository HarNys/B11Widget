import Foundation

/// A small error log in the temporary folder. The oldest lines go first when it reaches its size limit.
enum ErrorLog {
    static let file = FileManager.default.temporaryDirectory.appending(path: "B11Widget-errors.log")
    static let maxBytes = 64 * 1024
    /// Widget sizes refresh at the same time, and each write replaces the whole file.
    private static let lock = NSLock()

    static func write(_ message: String, to file: URL = file, at date: Date = .now) {
        lock.lock()
        defer { lock.unlock() }
        var log = (try? Data(contentsOf: file)) ?? Data()
        log.append(Data("\(date.formatted(.iso8601)) \(message)\n".utf8))
        if log.count > maxBytes {
            // Keep the newest half, starting at a whole line.
            log = Data(log.suffix(maxBytes / 2).drop { $0 != UInt8(ascii: "\n") }.dropFirst())
        }
        try? log.write(to: file, options: .atomic)
    }
}
