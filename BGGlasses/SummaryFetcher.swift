import Foundation

struct RawSummaryFetch {
    var glucose: Result<GlucoseReading, NightscoutError>?
    var deviceStatus: Result<DeviceStatus, NightscoutError>?
    var sensorStartDate: Result<Date, NightscoutError>?
    var podStartDate: Result<Date, NightscoutError>?
}

enum SummaryFetcher {
    static func fetchShort(nightscout: NightscoutFetching, completion: @escaping (RawSummaryFetch) -> Void) {
        let sync = DispatchQueue(label: "SummaryFetcher.sync")
        var fetch = RawSummaryFetch()
        let group = DispatchGroup()

        group.enter()
        nightscout.fetchLatestGlucose { result in
            sync.sync { fetch.glucose = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchDeviceStatus { result in
            sync.sync { fetch.deviceStatus = result }
            group.leave()
        }

        group.notify(queue: .main) { completion(fetch) }
    }

    static func fetchFull(nightscout: NightscoutFetching, completion: @escaping (RawSummaryFetch) -> Void) {
        let sync = DispatchQueue(label: "SummaryFetcher.sync")
        var fetch = RawSummaryFetch()
        let group = DispatchGroup()

        group.enter()
        nightscout.fetchLatestGlucose { result in
            sync.sync { fetch.glucose = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchDeviceStatus { result in
            sync.sync { fetch.deviceStatus = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchSensorStartDate { result in
            sync.sync { fetch.sensorStartDate = result }
            group.leave()
        }

        group.enter()
        nightscout.fetchPodStartDate { result in
            sync.sync { fetch.podStartDate = result }
            group.leave()
        }

        group.notify(queue: .main) { completion(fetch) }
    }
}
