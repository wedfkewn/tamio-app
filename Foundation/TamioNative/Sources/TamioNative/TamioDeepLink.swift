//
//  TamioDeepLink.swift
//  TamioNative
//
//  Every URL the app listens to, shared by widgets, Live Activities,
//  Spotlight and App Intents. One parser, one builder, so a link a widget
//  makes is always a link the app understands.
//

import Foundation

public enum TamioDeepLink: Equatable, Sendable {
    /// `tamio://server/<uuid>/detail` — the server's detail page.
    case serverDetail(UUID)
    /// `tamio://server/<uuid>` (also `/terminal`) — open a terminal.
    case serverTerminal(UUID)
    /// `tamio://server/<uuid>/files?path=...` — the SFTP browser, optionally at a path.
    case serverFiles(UUID, path: String?)
    /// `tamio://session/<uuid>` — bring an open terminal session forward.
    case terminalSession(UUID)
    /// `tamio://assistant/<uuid>` — select an assistant conversation.
    case assistantConversation(UUID)

    public static let scheme = "tamio"

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let host = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }

        let parts = components.path.split(separator: "/").map(String.init)
        switch host {
        case "server":
            guard let first = parts.first, let id = UUID(uuidString: first) else { return nil }
            guard parts.count > 1 else {
                self = .serverTerminal(id)
                return
            }
            switch parts[1].lowercased() {
            case "detail":
                self = .serverDetail(id)
            case "terminal":
                self = .serverTerminal(id)
            case "files":
                let raw = components.queryItems?.first(where: { $0.name == "path" })?.value
                let path = raw?.isEmpty == true ? nil : raw
                self = .serverFiles(id, path: path)
            default:
                return nil
            }
        case "session":
            guard let first = parts.first, let id = UUID(uuidString: first) else { return nil }
            self = .terminalSession(id)
        case "assistant":
            guard let first = parts.first, let id = UUID(uuidString: first) else { return nil }
            self = .assistantConversation(id)
        default:
            return nil
        }
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .serverDetail(let id):
            components.host = "server"
            components.path = "/\(id.uuidString)/detail"
        case .serverTerminal(let id):
            components.host = "server"
            components.path = "/\(id.uuidString)"
        case .serverFiles(let id, let path):
            components.host = "server"
            components.path = "/\(id.uuidString)/files"
            if let path, !path.isEmpty {
                components.queryItems = [URLQueryItem(name: "path", value: path)]
            }
        case .terminalSession(let id):
            components.host = "session"
            components.path = "/\(id.uuidString)"
        case .assistantConversation(let id):
            components.host = "assistant"
            components.path = "/\(id.uuidString)"
        }
        return components.url
    }
}
