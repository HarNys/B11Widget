import XCTest

final class ErrorLogTests: XCTestCase {
    func testStaysSmallAndKeepsTheNewestLines() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: file) }

        let filler = String(repeating: "x", count: 1000)
        for number in 1...100 { ErrorLog.write("\(number) \(filler)", to: file, at: .now) }

        let log = try String(contentsOf: file, encoding: .utf8)
        let lines = log.split(separator: "\n")
        XCTAssertLessThanOrEqual(log.utf8.count, ErrorLog.maxBytes)
        XCTAssertTrue(lines.last!.contains(" 100 x"))
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("20") && $0.hasSuffix(filler) })
    }

    func testConcurrentWritesKeepEveryLine() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: file) }

        DispatchQueue.concurrentPerform(iterations: 50) { ErrorLog.write("line \($0)", to: file) }

        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 50)
    }
}
