import Foundation
import UserNotifications
import VeilHostCore

enum WindowsNotificationAuthorizationStatus: Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case unknown
}

struct WindowsNotificationPresentationRequest: Equatable {
    var identifier: String
    var title: String
    var body: String
    var threadIdentifier: String
    var userInfo: [String: String]
    /// The line under the title. Notifications that come from Windows always carry one that begins with
    /// "Windows"; Veil's own notices have none.
    var subtitle: String?
}

enum WindowsNotificationPresentationResult: Equatable {
    case scheduled(identifier: String)
    case permissionDenied
    case authorizationRequestDeclined
    case invalidNotification
}

protocol WindowsNotificationCenterClient: Sendable {
    func authorizationStatus() async -> WindowsNotificationAuthorizationStatus
    func requestAuthorization() async -> Bool
    func add(_ request: WindowsNotificationPresentationRequest) async throws
    func removeDelivered(identifier: String) async
}

extension WindowsNotificationCenterClient {
    func removeDelivered(identifier: String) async {}
}

struct WindowsNotificationPresenter: Sendable {
    var center: any WindowsNotificationCenterClient

    func present(_ notification: WindowsNotificationReceivedEvent) async -> WindowsNotificationPresentationResult {
        guard let request = Self.presentationRequest(for: notification) else {
            return .invalidNotification
        }
        return await deliver(request)
    }

    /// A notice from Veil itself, such as Windows being paused for disk space.
    @discardableResult
    func presentHostNotice(_ request: WindowsNotificationPresentationRequest) async -> WindowsNotificationPresentationResult {
        await deliver(request)
    }

    func removeDelivered(identifier: String) async {
        await center.removeDelivered(identifier: identifier)
    }

    private func deliver(_ request: WindowsNotificationPresentationRequest) async -> WindowsNotificationPresentationResult {
        let status = await center.authorizationStatus()
        switch status {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined:
            guard await center.requestAuthorization() else {
                return .authorizationRequestDeclined
            }
        case .denied, .unknown:
            return .permissionDenied
        }

        do {
            try await center.add(request)
            return .scheduled(identifier: request.identifier)
        } catch {
            return .permissionDenied
        }
    }

    static func presentationRequest(
        for notification: WindowsNotificationReceivedEvent
    ) -> WindowsNotificationPresentationRequest? {
        let title = singleLine(notification.title, limit: maximumTitleLength)
        guard !notification.notificationId.isEmpty, !title.isEmpty else {
            return nil
        }

        // Everything here is whatever a Windows program chose to say, title included. The subtitle is the
        // one line Veil writes, so a notification that claims to be from macOS or from Veil still reads as
        // coming from Windows.
        let appName = notification.appName.map { singleLine($0, limit: maximumAppNameLength) }
        let subtitle: String
        if let appName, !appName.isEmpty {
            subtitle = "Windows · \(appName)"
        } else {
            subtitle = "Windows"
        }
        let bodyText = String(
            (notification.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumBodyLength)
        )

        var userInfo = [
            "notificationId": notification.notificationId,
            "receivedAt": notification.receivedAt
        ]
        if let appId = notification.appId, !appId.isEmpty {
            userInfo["appId"] = appId
        }
        if let appName, !appName.isEmpty {
            userInfo["appName"] = appName
        }
        if let sourceAumid = notification.sourceAumid, !sourceAumid.isEmpty {
            userInfo["sourceAumid"] = sourceAumid
        }

        return WindowsNotificationPresentationRequest(
            identifier: "veil.windows.\(notification.notificationId)",
            title: title,
            body: bodyText,
            threadIdentifier: notification.appId ?? "windows-notifications",
            userInfo: userInfo,
            subtitle: subtitle
        )
    }

    static let maximumTitleLength = 120
    static let maximumAppNameLength = 60
    static let maximumBodyLength = 600

    /// One trimmed line of at most `limit` characters: line breaks and control characters in a title could
    /// push Veil's own subtitle out of sight or imitate a second notification.
    static func singleLine(_ text: String, limit: Int) -> String {
        let scalars = text.unicodeScalars.map { scalar -> Character in
            CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
                ? " "
                : Character(scalar)
        }
        let collapsed = String(scalars).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return String(collapsed.prefix(limit))
    }
}

struct MacUserNotificationCenter: WindowsNotificationCenterClient {
    func authorizationStatus() async -> WindowsNotificationAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: WindowsNotificationAuthorizationStatus(settings.authorizationStatus))
            }
        }
    }

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    func add(_ request: WindowsNotificationPresentationRequest) async throws {
        let content = UNMutableNotificationContent()
        content.title = request.title
        if let subtitle = request.subtitle {
            content.subtitle = subtitle
        }
        content.body = request.body
        content.threadIdentifier = request.threadIdentifier
        content.userInfo = request.userInfo
        let notificationRequest = UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: nil
        )
        try await UNUserNotificationCenter.current().add(notificationRequest)
    }

    func removeDelivered(identifier: String) async {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}

private extension WindowsNotificationAuthorizationStatus {
    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined:
            self = .notDetermined
        case .denied:
            self = .denied
        case .authorized:
            self = .authorized
        case .provisional:
            self = .provisional
        case .ephemeral:
            self = .ephemeral
        @unknown default:
            self = .unknown
        }
    }
}
