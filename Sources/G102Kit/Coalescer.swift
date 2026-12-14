import Foundation

/// Rate-limits writes on the main run loop: the first value goes out immediately, later values
/// within `interval` collapse into one trailing send of the latest value.
public final class Coalescer<Value> {
    private let interval: TimeInterval
    private let send: (Value) -> Void
    private var pending: Value?
    private var lastSent = Date.distantPast
    private var timer: Timer?

    public init(interval: TimeInterval, send: @escaping (Value) -> Void) {
        self.interval = interval
        self.send = send
    }

    public func submit(_ value: Value) {
        pending = value
        let wait = interval - Date().timeIntervalSince(lastSent)
        if wait <= 0 && timer == nil {
            flush()
        } else if timer == nil {
            let t = Timer(timeInterval: max(wait, 0.001), repeats: false) { [weak self] _ in
                self?.timer = nil
                self?.flush()
            }
            RunLoop.main.add(t, forMode: .common) // keep firing while a slider is being dragged
            timer = t
        }
    }

    private func flush() {
        guard let v = pending else { return }
        pending = nil
        lastSent = Date()
        send(v)
    }
}
