import AppKit
import RavanCore
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let broker: Broker
    private let open: (Int) -> Void
    private var waiting: [Int: Question] = [:]
    static let updateId = "update"
    var openUpdate: () -> Void = {}

    init(broker: Broker, open: @escaping (Int) -> Void) {
        self.broker = broker
        self.open = open
    }

    func start(waiting questions: [Question]) {
        waiting = Dictionary(uniqueKeysWithValues: questions.map { ($0.id, $0) })
        center.delegate = self
        registerCategories()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        center.getDeliveredNotifications { delivered in
            let stale = delivered.map(\.request.identifier).filter { id in !questions.contains { Self.identifier($0.id) == id } }
            self.center.removeDeliveredNotifications(withIdentifiers: stale)
        }
    }

    func update(_ question: Question) {
        let identifier = Self.identifier(question.id)
        guard question.status == .waiting else {
            waiting[question.id] = nil
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
            return registerCategories()
        }
        waiting[question.id] = question
        registerCategories()
        let content = UNMutableNotificationContent()
        content.title = question.source
        content.body = question.text
        content.sound = .default
        content.categoryIdentifier = identifier
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    func announce(_ title: String, _ text: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func checkPermission(_ result: @escaping (Bool) -> Void) {
        center.getNotificationSettings { settings in
            DispatchQueue.main.async { result(settings.authorizationStatus != .denied) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        if response.notification.request.identifier == Self.updateId, response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            return DispatchQueue.main.async { self.openUpdate() }
        }
        guard let id = Int(response.notification.request.identifier.dropFirst()) else { return }
        if let reply = response as? UNTextInputNotificationResponse {
            if (try? broker.answer(id, reply.userText)) == nil { DispatchQueue.main.async { self.open(id) } }
        } else if response.actionIdentifier.hasPrefix("choice"), let index = Int(response.actionIdentifier.dropFirst(6)),
                  let choices = try? broker.waiting().first(where: { $0.id == id })?.choices, choices.indices.contains(index) {
            _ = try? broker.answer(id, choices[index])
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            DispatchQueue.main.async { self.open(id) }
        }
    }

    private static func identifier(_ id: Int) -> String { "q\(id)" }

    private func registerCategories() {
        center.setNotificationCategories(Set(waiting.values.map { question in
            var actions = question.choices.enumerated().map { UNNotificationAction(identifier: "choice\($0.offset)", title: $0.element) }
            actions.append(UNTextInputNotificationAction(identifier: "reply", title: "Reply…", textInputButtonTitle: "Send", textInputPlaceholder: "Type your reply"))
            return UNNotificationCategory(identifier: Self.identifier(question.id), actions: actions, intentIdentifiers: [])
        }))
    }
}
