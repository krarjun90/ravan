import Foundation
import RavanCore

final class DrawerModel: ObservableObject {
    @Published private(set) var waiting: [Question] = []
    @Published private(set) var history = Page<Question>(items: [], index: 0, total: 0)
    @Published var showsHistory = false
    @Published var page = 0
    @Published var expanded: Int?
    @Published var draft = ""
    @Published var notificationsAreOff = false
    @Published var systemIsDark = false
    @Published var arrowX: CGFloat?
    @Published var style: DrawerStyle {
        didSet { defaults.set(style.rawValue, forKey: Self.styleKey) }
    }

    private static let doubleClickGuard: TimeInterval = 0.5
    private static let styleKey = "drawerStyle"
    private let broker: Broker
    private let defaults: UserDefaults
    private let now: () -> Date
    private var advancedAt = Date.distantPast

    init(broker: Broker, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        style = defaults.string(forKey: Self.styleKey).flatMap(DrawerStyle.init) ?? .automatic
        self.broker = broker
        self.now = now
    }

    var current: Page<Question> { showsHistory ? history : Page(of: waiting, index: page) }

    var look: Look { style.look(systemIsDark: systemIsDark) }

    var heading: String { showsHistory ? "History" : waitingSummary }

    var waitingSummary: String {
        switch waiting.count {
        case 0: return "All ten heads are quiet"
        case 1: return "1 question needs you"
        default: return "\(waiting.count) questions need you"
        }
    }

    func reload() {
        waiting = (try? broker.waiting()) ?? []
        history = (try? broker.history(page: showsHistory ? page : 0)) ?? history
        if let open = expanded, !waiting.contains(where: { $0.id == open }) { expand(nil) }
    }

    func open(at id: Int?) {
        showsHistory = false
        reload()
        let target = id.flatMap { id in waiting.firstIndex { $0.id == id } } ?? (waiting.isEmpty ? nil : 0)
        page = (target ?? 0) / Page<Question>.size
        let question = target.map { waiting[$0].id }
        if question != expanded { expand(question) }
    }

    func expand(_ id: Int?) {
        expanded = id
        draft = ""
    }

    func show(history: Bool) {
        showsHistory = history
        go(to: 0)
    }

    func go(to page: Int) {
        self.page = page
        expand(nil)
        reload()
    }

    func answer(_ question: Question, _ text: String) {
        guard now().timeIntervalSince(advancedAt) >= Self.doubleClickGuard,
              let index = waiting.firstIndex(where: { $0.id == question.id }),
              (try? broker.answer(question.id, text)) != nil else { return }
        reload()
        guard !waiting.isEmpty else { return }
        let next = min(index, waiting.count - 1)
        page = next / Page<Question>.size
        expand(waiting[next].id)
        advancedAt = now()
    }
}
