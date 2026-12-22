import CoreMedia

/// Maps host-clock capture timestamps onto a recording timeline that leaves out paused time.
/// Samples inside a pause are dropped; later samples move back by the paused time, so there is no gap.
struct RecordingTimeline {
    private struct Pause {
        let start: CMTime
        var end: CMTime?
    }

    let origin: CMTime
    private var pauses: [Pause] = []

    init(origin: CMTime) {
        self.origin = origin
    }

    static func hostNow() -> CMTime {
        CMClockGetTime(CMClockGetHostTimeClock())
    }

    var isPaused: Bool {
        guard let last = pauses.last else { return false }
        return last.end == nil
    }

    mutating func pause(at host: CMTime) {
        guard !isPaused else { return }
        pauses.append(Pause(start: host, end: nil))
    }

    mutating func resume(at host: CMTime) {
        guard isPaused else { return }
        pauses[pauses.count - 1].end = host
    }

    /// The recording time for a host timestamp, or nil when the sample falls inside a pause.
    func recordingTime(for host: CMTime) -> CMTime? {
        var removed = CMTime.zero
        for pause in pauses {
            if let end = pause.end {
                if host >= pause.start && host < end { return nil }
                if end <= host { removed = removed + (end - pause.start) }
            } else if host >= pause.start {
                return nil
            }
        }
        return max(host - origin - removed, .zero)
    }

    /// Recording time elapsed at a host timestamp, excluding paused time. An open pause counts as paused.
    func duration(at host: CMTime) -> CMTime {
        var removed = CMTime.zero
        for pause in pauses where host > pause.start {
            removed = removed + (min(pause.end ?? host, host) - pause.start)
        }
        return max(host - origin - removed, .zero)
    }
}
