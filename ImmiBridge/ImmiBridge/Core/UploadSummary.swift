public enum UploadOutcome: Int, Sendable {
    case skipped, uploaded, replaced, failed
}

/// One source item may produce a still, motion video and edit, in any order.
struct UploadSummary {
    private var outcomes: [String: UploadOutcome] = [:]
    private(set) var totals: [UploadOutcome: Int] = [:]

    subscript(_ result: UploadOutcome) -> Int { totals[result, default: 0] }

    mutating func record(_ id: String, _ result: UploadOutcome) {
        if let previous = outcomes[id] {
            guard previous.rawValue < result.rawValue else { return }
            totals[previous, default: 0] -= 1
        }
        outcomes[id] = result
        totals[result, default: 0] += 1
    }
}
