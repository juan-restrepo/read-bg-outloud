import Foundation

enum TreatmentClustering {
    /// `readings` must be sorted most-recent-first, as Nightscout returns them.
    ///
    /// Returns the contiguous run starting from the most recent entry, where each entry is
    /// within `window` of the next-most-recent entry already in the cluster — a chain, not
    /// "within window of the newest" — so a meal logged over several bites clusters together
    /// even if the first and last bite are further apart than `window`. Stops at the first
    /// gap larger than `window`; older entries beyond that gap are excluded.
    static func recentCluster(from readings: [TreatmentReading], within window: TimeInterval = 20 * 60) -> [TreatmentReading] {
        guard !readings.isEmpty else { return [] }

        var cluster = [readings[0]]
        for i in 1..<readings.count {
            let gap = readings[i - 1].date.timeIntervalSince(readings[i].date)
            guard gap <= window else { break }
            cluster.append(readings[i])
        }
        return cluster
    }
}
