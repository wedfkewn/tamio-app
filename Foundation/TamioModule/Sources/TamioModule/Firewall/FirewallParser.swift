//
//  FirewallParser.swift
//  TamioModule
//
//  Pure functions over what ufw, firewall-cmd and nft print, plus the
//  address / port validation the command builders rely on.
//

import Foundation

public enum FirewallParser {
    // MARK: - Detection

    /// Reads `firewall:ufw`, `firewall:firewalld`, `firewall:nftables` or
    /// `firewall:none`. Anything else is `unknown`.
    public static func parseAvailability(_ output: String) -> FirewallAvailability {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unknown }
        let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        switch line.trimmingCharacters(in: .whitespaces).lowercased() {
        case "firewall:ufw": return .available(.ufw)
        case "firewall:firewalld": return .available(.firewalld)
        case "firewall:nftables": return .available(.nftables)
        case "firewall:none": return .missing
        default: return .unknown
        }
    }

    /// The engine answered, but refused: EPERM, "you need to be root", sudo.
    public static func permissionDenied(in output: String) -> Bool {
        let lower = output.lowercased()
        let markers = [
            "permission denied", "operation not permitted", "need to be root", "must be root",
            "are you root", "requires root", "root privileges", "run as root", "eperm",
            "a terminal is required to read the password", "no new privileges",
        ]
        return markers.contains { lower.contains($0) }
    }

    // MARK: - Rules

    public static func parseRules(_ kind: FirewallKind, _ output: String) -> [FirewallRule] {
        switch kind {
        case .ufw: return parseUFWRules(output)
        case .firewalld: return parseFirewalldRules(output)
        case .nftables: return parseNFTRules(output)
        }
    }

    /// `ufw status numbered`:
    /// `[ 1] 22/tcp                     ALLOW IN    Anywhere`
    /// `[ 2] 80/tcp                     ALLOW IN    Anywhere                   # web`
    /// `[ 3] 8080                       ALLOW IN    10.0.0.0/8`
    /// `[ 4] 22/tcp (v6)                ALLOW IN    Anywhere (v6)`
    public static func parseUFWRules(_ output: String) -> [FirewallRule] {
        var rules: [FirewallRule] = []
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let number = line[line.index(after: line.startIndex) ..< close].trimmingCharacters(in: .whitespaces)
            guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) else { continue }
            var rest = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if let comment = rest.range(of: " #") { rest = String(rest[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces) }
            var tokens = rest.split(whereSeparator: \.isWhitespace).map(String.init)
            if tokens.count > 1, tokens[1] == "(v6)" { tokens.remove(at: 1) }
            guard tokens.count >= 4 else { continue }
            let action = tokens[1].lowercased()
            guard ["allow", "deny", "reject", "limit"].contains(action) else { continue }
            let (port, proto) = portSpec(tokens[0])
            let from = tokens[3...].joined(separator: " ")
            let source = from.hasPrefix("Anywhere") ? nil : from.replacingOccurrences(of: " (v6)", with: "")
            rules.append(FirewallRule(id: number, action: action == "limit" ? "allow" : action, port: port, transport: proto, source: source, raw: line))
        }
        return rules
    }

    /// "22/tcp" → (22, "tcp"); "8080" → (8080, nil); "8000:8100/tcp" → (nil, "tcp").
    private static func portSpec(_ spec: String) -> (Int?, String?) {
        let parts = spec.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let proto = parts.count == 2 && !parts[1].isEmpty ? parts[1].lowercased() : nil
        if let port = Int(parts[0]), (1 ... 65535).contains(port) { return (port, proto) }
        return (nil, proto)
    }

    /// `firewall-cmd --list-all`:
    /// `  ports: 22/tcp 80/tcp 8080-8090/tcp`
    /// `  rich rules:`
    /// `\trule family="ipv4" source address="10.0.0.0/8" port port="8080" protocol="tcp" accept`
    ///
    /// firewalld prints rich rules one indented line each under `rich rules:`
    /// (and an older build also prints them inline after the colon); both
    /// shapes are read. A rich rule's id is its whole text including the
    /// `rule ` prefix, which is exactly what `--remove-rich-rule` expects.
    public static func parseFirewalldRules(_ output: String) -> [FirewallRule] {
        var rules: [FirewallRule] = []
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("rule ") {
                appendRichRule(line, to: &rules)
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if key == "ports" {
                for token in value.split(whereSeparator: \.isWhitespace).map(String.init) {
                    let pieces = token.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    guard pieces.count == 2 else { continue }
                    let proto = pieces[1].lowercased()
                    let port = pieces[0].contains("-") ? nil : Int(pieces[0]).flatMap { (1 ... 65535).contains($0) ? $0 : nil }
                    rules.append(FirewallRule(id: "port:\(token)", action: "allow", port: port, transport: proto, source: nil, raw: token))
                }
            } else if key == "rich rules", !value.isEmpty {
                // Inline form: one line, possibly several rules.
                for chunk in value.components(separatedBy: "rule ") {
                    let text = chunk.trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { continue }
                    appendRichRule("rule " + text, to: &rules)
                }
            }
        }
        return rules
    }

    private static func appendRichRule(_ text: String, to rules: inout [FirewallRule]) {
        let rule = text.trimmingCharacters(in: .whitespaces)
        guard rule.hasPrefix("rule ") else { return }
        let lower = rule.lowercased()
        let action: String
        if lower.hasSuffix(" accept") || lower.contains(" accept ") { action = "allow" }
        else if lower.hasSuffix(" drop") || lower.contains(" drop ") { action = "deny" }
        else if lower.hasSuffix(" reject") || lower.contains(" reject ") { action = "reject" }
        else { action = "allow" }
        let port = quoted(after: "port=\"", in: rule).flatMap { Int($0) }.flatMap { (1 ... 65535).contains($0) ? $0 : nil }
        let proto = quoted(after: "protocol=\"", in: rule)?.lowercased()
        let source = quoted(after: "source address=\"", in: rule)
        rules.append(FirewallRule(id: "rich:\(rule)", action: action, port: port, transport: proto, source: source, raw: rule))
    }

    private static func quoted(after key: String, in text: String) -> String? {
        guard let range = text.range(of: key) else { return nil }
        let rest = text[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let value = String(rest[..<end])
        return value.isEmpty ? nil : value
    }

    /// `nft -a list ruleset`: the table and chain headers say where the
    /// rules live, each rule carries `# handle N` (with `-a`), e.g.
    /// `table inet filter {`
    /// `\tchain input {`
    /// `\t\ttcp dport 22 accept # handle 5`
    /// `\t\tip saddr 10.0.0.0/8 tcp dport 443 accept comment "web" # handle 6`
    /// The handle is the id to delete by; the `# handle N` note is not part
    /// of the display text. `nftTarget` is nil when the ruleset did not put
    /// the rule inside a named table and chain — then it cannot be changed.
    public static func parseNFTRules(_ output: String) -> [FirewallRule] {
        var rules: [FirewallRule] = []
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        var family: String?
        var table: String?
        var chain: String?
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if tokens.count >= 4, tokens[0] == "table", tokens[3].hasPrefix("{") {
                family = tokens[1]
                table = tokens[2]
                chain = nil
                continue
            }
            if tokens.count >= 3, tokens[0] == "chain", tokens[2].hasPrefix("{") {
                chain = tokens[1]
                continue
            }
            guard let dport = line.range(of: "dport ") else { continue }
            let digits = line[dport.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
            guard let port = Int(digits), (1 ... 65535).contains(port) else { continue }
            let lower = line.lowercased()
            let action: String
            if lower.hasSuffix(" accept") || lower.contains(" accept ") { action = "allow" }
            else if lower.hasSuffix(" drop") || lower.contains(" drop ") { action = "deny" }
            else if lower.hasSuffix(" reject") || lower.contains(" reject ") { action = "reject" }
            else { continue }
            let transport: String? = lower.contains("udp dport") ? "udp" : (lower.contains("tcp dport") ? "tcp" : nil)
            var source: String?
            if let saddr = line.range(of: "saddr ") {
                source = String(line[saddr.upperBound...].prefix(while: { !$0.isWhitespace }))
            }
            var id = "line:\(index + 1)"
            var display = line
            if let handle = line.range(of: "handle ") {
                // A partial range from the match; a ClosedRange<String.Index>
                // subscript traps on some Swift builds.
                let value = line[handle.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
                if !value.isEmpty {
                    id = String(value)
                    if let note = line.range(of: " # handle \(value)") {
                        display = String(line[..<note.lowerBound])
                    }
                }
            }
            let target: NFTTarget? = {
                guard let family, let table, let chain else { return nil }
                return NFTTarget(family: family, table: table, chain: chain)
            }()
            rules.append(FirewallRule(id: id, action: action, port: port, transport: transport, source: source, raw: display, nftTarget: target))
        }
        return rules
    }

    // MARK: - State

    /// What a `list` answer means: rules (possibly none), an inactive
    /// firewall, or something we do not recognise (reported as a failure,
    /// never as an empty rule list).
    public enum RuleState: Equatable, Sendable {
        case rules([FirewallRule])
        case inactive
        case unrecognised(String)
    }

    public static func parseRuleState(_ kind: FirewallKind, _ output: String) -> RuleState {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        switch kind {
        case .ufw:
            if lower.contains("status: inactive") { return .inactive }
            if lower.contains("status: active") { return .rules(parseUFWRules(output)) }
            return .unrecognised(firstLine(trimmed))
        case .firewalld:
            if lower.contains("is not running") || lower.contains("firewalld is not running") { return .inactive }
            if lower.contains("ports:") || lower.contains("rich rules:") || lower.contains("target:") || lower.contains("public (active)") {
                return .rules(parseFirewalldRules(output))
            }
            return .unrecognised(firstLine(trimmed))
        case .nftables:
            // An existing but empty ruleset prints its tables with no rules.
            if lower.contains("table ") { return .rules(parseNFTRules(output)) }
            return .unrecognised(firstLine(trimmed))
        }
    }

    private static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }

    // MARK: - Values

    /// The server-side port this SSH session is connected to, from
    /// `$SSH_CONNECTION` ("client ip, client port, server ip, server port").
    public static func sshPort(fromSSHConnection value: String) -> Int? {
        let parts = value.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count >= 4, let port = Int(parts[3]), (1 ... 65535).contains(port) else { return nil }
        return port
    }

    /// Dotted-quad IPv4, no leading zeros (as inet_pton).
    public static func isValidIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            if part.count > 1, part.hasPrefix("0") { return false }
            guard let value = Int(part), (0 ... 255).contains(value) else { return false }
        }
        return true
    }

    /// An IPv4 address or an IPv4 CIDR ("10.0.0.0/8").
    public static func isValidIPv4OrCIDR(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 { return isValidIPv4(parts[0]) }
        guard parts.count == 2, isValidIPv4(parts[0]), parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
              let bits = Int(parts[1]), (0 ... 32).contains(bits)
        else { return false }
        return true
    }
}

public enum FirewallGuard {
    /// Adding a deny rule for the port this SSH session is on would cut the
    /// connection that is making the change.
    public static func risk(adding action: FirewallAction, port: Int, transport: TransportProtocol, currentSSHPort: Int?) -> FirewallRisk {
        guard let currentSSHPort else { return .unknownCurrentPort }
        if action == .deny, transport == .tcp, port == currentSSHPort { return .closesCurrentSSH(port: port) }
        return .safe
    }

    /// Removing the allow rule of the current SSH port would cut the
    /// connection just the same.
    public static func risk(removing rule: FirewallRule, currentSSHPort: Int?) -> FirewallRisk {
        guard let currentSSHPort else { return .unknownCurrentPort }
        if rule.isAllow, rule.port == currentSSHPort, rule.transport == nil || rule.transport == "tcp" {
            return .closesCurrentSSH(port: currentSSHPort)
        }
        return .safe
    }
}
