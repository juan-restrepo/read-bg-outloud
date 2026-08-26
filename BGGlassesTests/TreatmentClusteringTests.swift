import XCTest
@testable import BGGlasses

final class TreatmentClusteringTests: XCTestCase {
    private func reading(_ amount: Double, minutesAgo: Double, from now: Date) -> TreatmentReading {
        TreatmentReading(amount: amount, date: now.addingTimeInterval(-minutesAgo * 60))
    }

    func testSingleEntryClustersAlone() {
        let now = Date()
        let readings = [reading(45, minutesAgo: 5, from: now)]

        let cluster = TreatmentClustering.recentCluster(from: readings)

        XCTAssertEqual(cluster.count, 1)
        XCTAssertEqual(cluster[0].amount, 45)
    }

    func testEntriesWithinWindowCluster() {
        let now = Date()
        // Most-recent-first, as Nightscout returns them.
        let readings = [
            reading(30, minutesAgo: 5, from: now),
            reading(15, minutesAgo: 10, from: now),
            reading(20, minutesAgo: 15, from: now)
        ]

        let cluster = TreatmentClustering.recentCluster(from: readings)

        XCTAssertEqual(cluster.count, 3)
    }

    func testGapLargerThanWindowStopsTheCluster() {
        let now = Date()
        let readings = [
            reading(30, minutesAgo: 5, from: now),
            reading(15, minutesAgo: 10, from: now),
            reading(20, minutesAgo: 45, from: now) // 35-minute gap from the previous entry
        ]

        let cluster = TreatmentClustering.recentCluster(from: readings)

        XCTAssertEqual(cluster.count, 2)
        XCTAssertEqual(cluster.map(\.amount), [30, 15])
    }

    func testChainedGapsWithinWindowClusterEvenIfEndsAreFarApart() {
        let now = Date()
        // Each consecutive gap is 15 minutes (within the 20-minute window), but the
        // first and last entries are 30 minutes apart overall.
        let readings = [
            reading(10, minutesAgo: 0, from: now),
            reading(10, minutesAgo: 15, from: now),
            reading(10, minutesAgo: 30, from: now)
        ]

        let cluster = TreatmentClustering.recentCluster(from: readings)

        XCTAssertEqual(cluster.count, 3)
    }

    func testEmptyInputReturnsEmptyCluster() {
        XCTAssertEqual(TreatmentClustering.recentCluster(from: []), [])
    }

    func testCustomWindowIsRespected() {
        let now = Date()
        let readings = [
            reading(30, minutesAgo: 5, from: now),
            reading(15, minutesAgo: 15, from: now) // 10-minute gap
        ]

        XCTAssertEqual(TreatmentClustering.recentCluster(from: readings, within: 5 * 60).count, 1)
        XCTAssertEqual(TreatmentClustering.recentCluster(from: readings, within: 20 * 60).count, 2)
    }
}
