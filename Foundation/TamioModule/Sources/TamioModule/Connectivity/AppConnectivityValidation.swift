//
//  AppConnectivityValidation.swift
//  TamioModule
//
//  Strict input validation for external connectivity probe targets before they
//  are persisted or passed to a remote POSIX shell command. Only http/https
//  URLs and valid host:port TCP targets are accepted; shell metacharacters,
//  whitespace, control characters and non-http(s) schemes are rejected.
//

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif
import Foundation

public enum AppConnectivityValidationError: Error, Equatable, Sendable {
    case emptyName
    case nameTooLong
    case invalidNameCharacters
    case emptyTarget
    case targetTooLong
    case containsUnsafeCharacters
    case unsupportedScheme
    case userinfoNotAllowed
    case missingHost
    case invalidHost
    case missingPort
    case invalidPort
    case invalidTargetID
}

public struct ValidatedTCPTarget: Equatable, Hashable, Sendable {
    /// Bare host or IP address (no brackets around IPv6).
    public let host: String
    public let port: Int
    public let isIPv6: Bool

    /// Canonical `host:port` (or `[ipv6]:port`) form.
    public var canonicalString: String {
        isIPv6 ? "[\(host)]:\(port)" : "\(host):\(port)"
    }
}

public enum AppConnectivityValidator {
    public static let maxNameLength = 48
    public static let maxURLLength = 512
    public static let maxTCPTargetLength = 264
    public static let maxIDLength = 64

    /// Shell metacharacters and quote/control characters rejected anywhere in a
    /// probe target even though every argument is also single-quoted.
    private static let forbiddenTargetScalars: Set<Unicode.Scalar> = Set(
        ";|&$`\\\"'(){}<>!* \t\r\n".unicodeScalars
    )

    public static func isValidTargetID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= maxIDLength else { return false }
        for scalar in id.unicodeScalars {
            let v = scalar.value
            let ok = (48 ... 57).contains(v) // 0-9
                || (65 ... 90).contains(v) // A-Z
                || (97 ... 122).contains(v) // a-z
                || v == 45 || v == 46 || v == 95 // - . _
            if !ok { return false }
        }
        return true
    }

    /// Validates and trims a human-readable display name.
    public static func validateName(_ raw: String) -> Result<String, AppConnectivityValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyName) }
        guard trimmed.count <= maxNameLength else { return .failure(.nameTooLong) }
        for scalar in trimmed.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return .failure(.invalidNameCharacters)
            }
        }
        return .success(trimmed)
    }

    /// Validates a host name, IPv4 literal, or IPv6 literal (without brackets).
    public static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253 else { return false }
        if IPv4Address.isValid(host) { return true }
        if isValidIPv6(host) { return true }
        return HostnameRules.isValid(host)
    }

    public static func isValidIPv6(_ raw: String) -> Bool {
        guard raw.contains(":"), !raw.contains("%") else { return false }
        var addr = in6_addr()
        return raw.withCString { inet_pton(AF_INET6, $0, &addr) } == 1
    }

    /// Rejects control characters, whitespace, non-ASCII bytes and shell
    /// metacharacters in a target string before parsing.
    private static func containsUnsafeTargetCharacters(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value >= 0x7F {
                return true
            }
            if forbiddenTargetScalars.contains(scalar) {
                return true
            }
        }
        return false
    }

    /// Validates an `http://` or `https://` probe URL and returns its trimmed
    /// normalized form. Explicitly rejects `file://`, `ftp://`, `gopher://`,
    /// credentials in URL, invalid hosts/ports, and shell metacharacters.
    public static func validateHTTPURL(_ raw: String) -> Result<String, AppConnectivityValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyTarget) }
        guard trimmed.count <= maxURLLength else { return .failure(.targetTooLong) }
        if containsUnsafeTargetCharacters(trimmed) {
            return .failure(.containsUnsafeCharacters)
        }
        if hasBracketsOutsideIPv6Host(in: trimmed) {
            return .failure(.containsUnsafeCharacters)
        }

        guard let components = URLComponents(string: trimmed) else {
            return .failure(.unsupportedScheme)
        }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .failure(.unsupportedScheme)
        }
        // Reject embedded credentials (user:pass@host) and bare `@` tricks.
        if components.user != nil || components.password != nil {
            return .failure(.userinfoNotAllowed)
        }
        guard let rawHost = components.host, !rawHost.isEmpty else {
            return .failure(.missingHost)
        }
        // Darwin's URLComponents.host retains brackets around IPv6 literals
        // ("[2606:4700:4700::1111]") while Linux strips them; accept both.
        let host: String
        if rawHost.hasPrefix("["), rawHost.hasSuffix("]"), rawHost.count >= 2 {
            host = String(rawHost.dropFirst().dropLast())
            guard isValidIPv6(host) else { return .failure(.invalidHost) }
        } else {
            host = rawHost
            guard isValidHost(host) else { return .failure(.invalidHost) }
        }
        if let port = components.port {
            guard (1 ... 65535).contains(port) else {
                return .failure(.invalidPort)
            }
        } else if hasExplicitPortDelimiterWithInvalidPort(in: trimmed) {
            return .failure(.invalidPort)
        }

        // Reject fragments (including a bare trailing `#`) and ensure URL round-trips cleanly.
        if components.fragment != nil || trimmed.contains("#") {
            return .failure(.containsUnsafeCharacters)
        }
        guard components.url != nil else {
            return .failure(.invalidHost)
        }
        return .success(trimmed)
    }

    /// Validates a TCP `host:port` (or `[ipv6]:port`) target.
    public static func validateTCPTarget(_ raw: String) -> Result<ValidatedTCPTarget, AppConnectivityValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyTarget) }
        guard trimmed.count <= maxTCPTargetLength else { return .failure(.targetTooLong) }
        if containsUnsafeTargetCharacters(trimmed) {
            return .failure(.containsUnsafeCharacters)
        }
        // Reject scheme prefixes on TCP targets (users should pick HTTPS or bare host:port).
        if trimmed.contains("://") || trimmed.contains("/") {
            return .failure(.invalidHost)
        }

        let host: String
        let portString: String
        let isIPv6: Bool

        if trimmed.hasPrefix("[") {
            guard let closeBracket = trimmed.firstIndex(of: "]") else {
                return .failure(.invalidHost)
            }
            host = String(trimmed[trimmed.index(after: trimmed.startIndex) ..< closeBracket])
            let remainder = trimmed[trimmed.index(after: closeBracket)...]
            guard remainder.hasPrefix(":") else {
                return .failure(.missingPort)
            }
            portString = String(remainder.dropFirst())
            guard isValidIPv6(host) else {
                return .failure(.invalidHost)
            }
            isIPv6 = true
        } else {
            // Bare IPv6 without brackets cannot unambiguously carry `:port`.
            let colons = trimmed.filter { $0 == ":" }.count
            if colons == 0 {
                return .failure(.missingPort)
            }
            if colons > 1 {
                return .failure(.invalidHost)
            }
            let parts = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return .failure(.missingPort) }
            host = String(parts[0])
            portString = String(parts[1])
            guard !host.isEmpty else { return .failure(.missingHost) }
            guard IPv4Address.isValid(host) || HostnameRules.isValid(host) else {
                return .failure(.invalidHost)
            }
            isIPv6 = false
        }

        guard !portString.isEmpty else { return .failure(.missingPort) }
        guard portString.allSatisfy(\.isNumber),
              !(portString.count > 1 && portString.hasPrefix("0")),
              let port = Int(portString),
              (1 ... 65535).contains(port)
        else {
            return .failure(.invalidPort)
        }

        return .success(ValidatedTCPTarget(host: host, port: port, isIPv6: isIPv6))
    }

    /// Validates an entire target record and returns a sanitized copy ready
    /// for storage or remote execution.
    public static func validate(_ target: AppConnectivityTarget) -> Result<AppConnectivityTarget, AppConnectivityValidationError> {
        guard isValidTargetID(target.id) else {
            return .failure(.invalidTargetID)
        }
        let validName: String
        switch validateName(target.name) {
        case let .success(name):
            validName = name
        case let .failure(error):
            return .failure(error)
        }

        let normalizedTarget: String
        switch target.kind {
        case .https:
            switch validateHTTPURL(target.target) {
            case let .success(url):
                normalizedTarget = url
            case let .failure(error):
                return .failure(error)
            }
        case .tcp:
            switch validateTCPTarget(target.target) {
            case let .success(tcp):
                normalizedTarget = tcp.canonicalString
            case let .failure(error):
                return .failure(error)
            }
        }

        var copy = target
        copy.name = validName
        copy.target = normalizedTarget
        return .success(copy)
    }

    /// Allows `[`/`]` only around the authority's IPv6 literal host; rejects
    /// glob brackets anywhere in path, query, fragment, hostname or port.
    private static func hasBracketsOutsideIPv6Host(in urlString: String) -> Bool {
        guard let schemeRange = urlString.range(of: "://") else {
            return urlString.contains("[") || urlString.contains("]")
        }
        let afterScheme = urlString[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = afterScheme[..<authorityEnd]
        let rest = afterScheme[authorityEnd...]
        if rest.contains("[") || rest.contains("]") {
            return true
        }
        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            let inside = authority[authority.index(after: authority.startIndex) ..< close]
            let tail = authority[authority.index(after: close)...]
            return inside.contains("[") || inside.contains("]") || tail.contains("[") || tail.contains("]")
        }
        return authority.contains("[") || authority.contains("]")
    }

    /// Catches URLs like `https://example.com:0/` or `https://example.com:99999/`
    /// where `URLComponents.port` can be nil on some Foundation builds.
    private static func hasExplicitPortDelimiterWithInvalidPort(in urlString: String) -> Bool {
        guard let schemeRange = urlString.range(of: "://") else { return false }
        let afterScheme = urlString[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = afterScheme[..<authorityEnd]
        let hostTail: Substring
        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            hostTail = authority[authority.index(after: close)...]
        } else {
            hostTail = authority
        }
        guard let colon = hostTail.lastIndex(of: ":") else { return false }
        let portPart = hostTail[hostTail.index(after: colon)...]
        if portPart.isEmpty { return true }
        guard portPart.allSatisfy(\.isNumber), let port = Int(portPart), (1 ... 65535).contains(port) else {
            return true
        }
        return false
    }
}
