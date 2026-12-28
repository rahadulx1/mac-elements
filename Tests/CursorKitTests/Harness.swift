// Minimal test harness (no XCTest / swift-testing in Command Line Tools).
nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var currentTest = ""

func expect(_ cond: @autoclosure () -> Bool, _ msg: String = "", line: Int = #line, file: String = #fileID) {
    if !cond() {
        failures += 1
        print("  FAIL \(currentTest) (\(file):\(line)) \(msg)")
    }
}

func expectEqual<T: Equatable>(_ a: T, _ b: T, line: Int = #line, file: String = #fileID) {
    expect(a == b, "\(a) != \(b)", line: line, file: file)
}

func test(_ name: String, _ body: () throws -> Void) {
    currentTest = name
    do { try body() } catch { failures += 1; print("  FAIL \(name): threw \(error)") }
}
