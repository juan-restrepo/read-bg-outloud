import Foundation

struct GlucoseReading {
    let mgdl: Int
    let date: Date
}

struct TreatmentReading: Equatable {
    let amount: Double
    let date: Date
}

struct DeviceStatus {
    let iob: Double?
    let iobDate: Date?
    let cob: Double?
    let cobDate: Date?
    let predictedValues: [Double]?
}

enum NightscoutError: Error, Equatable {
    case network(String)
    case noData
    case invalidResponse
}

protocol NightscoutFetching {
    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void)
    func fetchRecentCarbs(completion: @escaping (Result<[TreatmentReading], NightscoutError>) -> Void)
    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void)
    func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void)
}

private struct GlucoseEntryDTO: Decodable {
    let sgv: Int
    let date: Double
}

private struct TreatmentDTO: Decodable {
    let carbs: Double?
    let insulin: Double?
    let created_at: String
}

private struct DeviceStatusDTO: Decodable {
    let loop: LoopDTO?
}

private struct LoopDTO: Decodable {
    let iob: IOBDTO?
    let cob: COBDTO?
    let predicted: PredictedDTO?
}

private struct IOBDTO: Decodable {
    let iob: Double
    let timestamp: String
}

private struct COBDTO: Decodable {
    let cob: Double
    let timestamp: String
}

private struct PredictedDTO: Decodable {
    let values: [Double]
}

final class NightscoutClient: NightscoutFetching {
    private let baseURLString: String
    private let apiToken: String
    private let session: URLSession
    private let timeout: TimeInterval

    init(baseURL: URL, apiToken: String, session: URLSession = .shared, timeout: TimeInterval = 15) {
        self.baseURLString = Self.normalized(baseURL)
        self.apiToken = apiToken
        self.session = session
        self.timeout = timeout
    }

    func fetchLatestGlucose(completion: @escaping (Result<GlucoseReading, NightscoutError>) -> Void) {
        performRequest(path: "/api/v1/entries.json", query: "count=1&token=\(encodedToken)") { (result: Result<[GlucoseEntryDTO], NightscoutError>) in
            switch result {
            case .success(let entries):
                guard let first = entries.first else {
                    completion(.failure(.noData))
                    return
                }
                completion(.success(GlucoseReading(mgdl: first.sgv, date: Date(timeIntervalSince1970: first.date / 1000))))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    /// Fetches up to the 10 most recent carb-having treatments (most-recent-first, as
    /// Nightscout returns them) so the caller can cluster nearby entries into one meal
    /// rather than only ever seeing the single latest one. A treatment missing a usable
    /// carbs value or an unparseable date is skipped rather than failing the whole
    /// request — one malformed old entry shouldn't take down an otherwise-good response.
    func fetchRecentCarbs(completion: @escaping (Result<[TreatmentReading], NightscoutError>) -> Void) {
        let query = "find[carbs][$exists]=true&count=10&token=\(encodedToken)"
        performRequest(path: "/api/v1/treatments.json", query: query) { (result: Result<[TreatmentDTO], NightscoutError>) in
            switch result {
            case .success(let treatments):
                let readings: [TreatmentReading] = treatments.compactMap { dto in
                    guard let amount = dto.carbs, let date = Self.parseISO8601(dto.created_at) else {
                        return nil
                    }
                    return TreatmentReading(amount: amount, date: date)
                }
                guard !readings.isEmpty else {
                    completion(.failure(.noData))
                    return
                }
                completion(.success(readings))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func fetchLatestInsulin(completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void) {
        fetchTreatment(findField: "insulin", valueKeyPath: \.insulin, completion: completion)
    }

    /// One request serves IOB, COB, and Loop's predicted-BG forecast (eventual/predicted
    /// range) — they all live in the same devicestatus document and represent the same
    /// moment in Loop's cycle, so this is one fetch rather than three.
    func fetchDeviceStatus(completion: @escaping (Result<DeviceStatus, NightscoutError>) -> Void) {
        let query = "count=1&token=\(encodedToken)"
        performRequest(path: "/api/v1/devicestatus.json", query: query) { (result: Result<[DeviceStatusDTO], NightscoutError>) in
            switch result {
            case .success(let statuses):
                guard let loop = statuses.first?.loop else {
                    completion(.failure(.noData))
                    return
                }
                let status = DeviceStatus(
                    iob: loop.iob?.iob,
                    iobDate: loop.iob.flatMap { Self.parseISO8601($0.timestamp) },
                    cob: loop.cob?.cob,
                    cobDate: loop.cob.flatMap { Self.parseISO8601($0.timestamp) },
                    predictedValues: loop.predicted?.values
                )
                completion(.success(status))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private func fetchTreatment(
        findField: String,
        valueKeyPath: KeyPath<TreatmentDTO, Double?>,
        completion: @escaping (Result<TreatmentReading, NightscoutError>) -> Void
    ) {
        let query = "find[\(findField)][$exists]=true&count=1&token=\(encodedToken)"
        performRequest(path: "/api/v1/treatments.json", query: query) { (result: Result<[TreatmentDTO], NightscoutError>) in
            switch result {
            case .success(let treatments):
                guard let first = treatments.first, let amount = first[keyPath: valueKeyPath] else {
                    completion(.failure(.noData))
                    return
                }
                guard let date = Self.parseISO8601(first.created_at) else {
                    completion(.failure(.invalidResponse))
                    return
                }
                completion(.success(TreatmentReading(amount: amount, date: date)))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private static let tokenAllowedCharacters: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+;?")
        return allowed
    }()

    private var encodedToken: String {
        apiToken.addingPercentEncoding(withAllowedCharacters: Self.tokenAllowedCharacters) ?? apiToken
    }

    /// Trailing slashes are easy to end up with when a URL is pasted from a browser
    /// ("https://host/"), and concatenating a path onto that yields "https://host//api/v1/…",
    /// which Nightscout answers with a 404 that surfaces as a generic "couldn't reach the
    /// server." Strip them once, up front.
    private static func normalized(_ baseURL: URL) -> String {
        var string = baseURL.absoluteString
        while string.hasSuffix("/") {
            string.removeLast()
        }
        return string
    }

    private static let isoFormatterWithFractionalSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoFormatterWithoutFractionalSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Nightscout's timestamp formats aren't consistent across endpoints: treatments'
    /// `created_at` includes fractional seconds ("...T09:30:00.000Z"), but devicestatus's
    /// `loop.iob.timestamp`/`loop.cob.timestamp` don't ("...T18:55:00Z") — confirmed against
    /// a real devicestatus sample. Try the stricter format first, then the more lenient one,
    /// rather than picking one and silently failing to parse the other endpoint's dates.
    private static func parseISO8601(_ string: String) -> Date? {
        isoFormatterWithFractionalSeconds.date(from: string) ?? isoFormatterWithoutFractionalSeconds.date(from: string)
    }

    private func performRequest<T: Decodable>(
        path: String,
        query: String,
        completion: @escaping (Result<T, NightscoutError>) -> Void
    ) {
        guard let url = URL(string: baseURLString + path + "?" + query) else {
            completion(.failure(.invalidResponse))
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        session.dataTask(with: request) { data, _, error in
            if let error = error {
                completion(.failure(.network(error.localizedDescription)))
                return
            }
            guard let data = data, let decoded = try? JSONDecoder().decode(T.self, from: data) else {
                completion(.failure(.invalidResponse))
                return
            }
            completion(.success(decoded))
        }.resume()
    }
}
