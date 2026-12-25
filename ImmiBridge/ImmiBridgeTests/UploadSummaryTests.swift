import Testing
@testable import ImmiBridge

@Test func orderIndependentCounts() {
    for order: [UploadOutcome] in [[.skipped, .uploaded], [.uploaded, .skipped]] {
        var summary = UploadSummary()
        for i in 1...5 { summary.record(String(i), .skipped) }
        for result in order { summary.record("photo", result) }
        #expect(summary[.uploaded] == 1)
        #expect(summary[.skipped] == 5)
        for result: UploadOutcome in [.replaced, .failed, .failed, .uploaded] {
            summary.record("photo", result)
        }
        #expect(summary[.failed] == 1)
        #expect(summary[.replaced] == 0)
        #expect(summary[.uploaded] == 0)
    }
}

@Test func resumeUploadedPhoto() {
    var summary = UploadSummary()
    summary.record("pending", .uploaded)
    summary.record("finished", .skipped)
    let pending = summary.pending(excluding: ["finished"])
    #expect(pending == ["pending": .uploaded])
    var resumed = UploadSummary()
    for (id, outcome) in pending { resumed.record(id, outcome) }
    resumed.record("pending", .skipped)
    #expect(resumed[.uploaded] == 1)
    #expect(resumed[.skipped] == 0)
}
