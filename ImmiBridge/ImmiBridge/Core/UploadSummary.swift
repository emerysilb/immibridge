public enum UploadOutcome: Int, Codable, Sendable {
    case skipped, uploaded, replaced, failed
}

/// One source item may produce a still, motion video and edit, in any order.
struct UploadSummary {
    private var outcomes: [String: UploadOutcome] = [:]
    private var totals: [UploadOutcome: Int] = [:]

    subscript(_ result: UploadOutcome) -> Int { totals[result, default: 0] }

    /// Successful work on items still awaiting a stack at pause time.
    func pending(excluding processed: Set<String>) -> [String: UploadOutcome] {
        outcomes.filter { !processed.contains($0.key) && $0.value != .failed }
    }

    struct Change { let previous: UploadOutcome? }

    @discardableResult
    mutating func record(_ id: String, _ result: UploadOutcome) -> Change? {
        let previous = outcomes[id]
        if let previous {
            guard previous.rawValue < result.rawValue else { return nil }
            totals[previous, default: 0] -= 1
        }
        outcomes[id] = result
        totals[result, default: 0] += 1
        return Change(previous: previous)
    }
}
