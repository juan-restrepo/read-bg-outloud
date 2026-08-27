import UIKit

/// Read-only list of the most recent wake-phrase attempts (see `DebugLogStore`), so a
/// caregiver can check what the recognizer actually heard right on their phone — no Mac or
/// Xcode console needed. Only ever has content when Settings' Debug Mode switch is on.
final class DebugLogViewController: UITableViewController {
    private let store: DebugLogging
    private static let cellID = "DebugLogCell"

    init(store: DebugLogging) {
        self.store = store
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Debug Log"
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        store.entries.isEmpty ? 1 : store.entries.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellID) ?? UITableViewCell(style: .subtitle, reuseIdentifier: Self.cellID)
        guard !store.entries.isEmpty else {
            cell.textLabel?.text = "No attempts logged yet. Turn on Debug Mode in Settings, then say the wake phrase."
            cell.textLabel?.numberOfLines = 0
            cell.detailTextLabel?.text = nil
            return cell
        }

        let entry = store.entries[indexPath.row]
        cell.textLabel?.text = "Heard: \"\(entry.heardText)\""
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = "\(Self.timeFormatter.string(from: entry.date)) — \(Self.describe(entry.outcome))"
        return cell
    }

    private static func describe(_ outcome: QueryType?) -> String {
        guard let outcome = outcome else { return "No match" }
        switch outcome {
        case .glucose: return "Matched: blood sugar"
        case .carbs: return "Matched: carbs"
        case .insulin: return "Matched: insulin"
        case .iob: return "Matched: insulin on board"
        case .cob: return "Matched: carbs on board"
        case .sensorAge: return "Matched: sensor age"
        case .podAge: return "Matched: pod age"
        case .shortSummary: return "Matched: short summary"
        case .fullSummary: return "Matched: full summary"
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm:ss a"
        return formatter
    }()
}
