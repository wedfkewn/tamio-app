//
//  FirewallTests.swift
//  TamioModuleTests
//
//  UFW / firewalld / nftables: detection in four states (available, missing,
//  no permission, unknown), rule parsing, validated command building, the
//  anti-lockout check against $SSH_CONNECTION, and the armed rollback.
//

import XCTest
import NSRemoteShell
@testable import TamioModule

final class FirewallTests: XCTestCase {
    private let ufwOutput = """
    Status: active

         To                         Action      From
         --                         ------      ----
    [ 1] 22/tcp                     ALLOW IN    Anywhere
    [ 2] 80/tcp                     ALLOW IN    Anywhere                   # web
    [ 3] 8080                       ALLOW IN    10.0.0.0/8
    [ 4] 443/tcp                    DENY IN     Anywhere
    [ 5] 22/tcp (v6)                ALLOW IN    Anywhere (v6)
    [ 6] 9000:9100/tcp              ALLOW IN    Anywhere
    """

    // MARK: - Detection

    func testAvailabilityHasFourStates() {
        XCTAssertEqual(FirewallParser.parseAvailability("firewall:ufw\n"), .available(.ufw))
        XCTAssertEqual(FirewallParser.parseAvailability("firewall:firewalld\n"), .available(.firewalld))
        XCTAssertEqual(FirewallParser.parseAvailability("firewall:nftables\n"), .available(.nftables))
        XCTAssertEqual(FirewallParser.parseAvailability("firewall:none\n"), .missing)
        XCTAssertEqual(FirewallParser.parseAvailability(""), .unknown)
        XCTAssertEqual(FirewallParser.parseAvailability("bash: ufw: command not found"), .unknown)
        XCTAssertNil(FirewallAvailability.unknown.kind)
        XCTAssertEqual(FirewallAvailability.available(.nftables).kind, .nftables)
    }

    func testPermissionIsNotMissing() {
        XCTAssertTrue(FirewallParser.permissionDenied(in: "ERROR: You need to be root to run this script, please use sudo\n"))
        XCTAssertTrue(FirewallParser.permissionDenied(in: "permission denied"))
        XCTAssertTrue(FirewallParser.permissionDenied(in: "Operation not permitted"))
        XCTAssertTrue(FirewallParser.permissionDenied(in: "sudo: a terminal is required to read the password"))
        XCTAssertFalse(FirewallParser.permissionDenied(in: "Status: active\n"))
        XCTAssertFalse(FirewallParser.permissionDenied(in: ""))
        XCTAssertEqual(FirewallCommands.detect.contains("command -v ufw"), true)
        XCTAssertTrue(FirewallCommands.detect.contains("firewall:none"))
        XCTAssertTrue(FirewallCommands.list(.ufw).contains("ufw status numbered"))
        XCTAssertTrue(FirewallCommands.list(.firewalld).contains("firewall-cmd --list-all"))
        XCTAssertTrue(FirewallCommands.list(.nftables).contains("nft list ruleset"))
    }

    // MARK: - Rules

    func testUFWRules() {
        let rules = FirewallParser.parseUFWRules(ufwOutput)
        XCTAssertEqual(rules.count, 6)
        XCTAssertEqual(rules[0].id, "1")
        XCTAssertEqual(rules[0].port, 22)
        XCTAssertEqual(rules[0].transport, "tcp")
        XCTAssertEqual(rules[0].action, "allow")
        XCTAssertNil(rules[0].source)
        XCTAssertTrue(rules[0].isAllow)

        // The trailing comment is not part of the source.
        XCTAssertEqual(rules[1].port, 80)
        XCTAssertEqual(rules[1].action, "allow")
        XCTAssertNil(rules[1].source)

        // No protocol written: tcp is not assumed.
        XCTAssertEqual(rules[2].port, 8080)
        XCTAssertNil(rules[2].transport)
        XCTAssertEqual(rules[2].source, "10.0.0.0/8")

        XCTAssertEqual(rules[3].action, "deny")
        XCTAssertFalse(rules[3].isAllow)

        // "(v6)" is a column of its own, the rule number is still its id.
        XCTAssertEqual(rules[4].id, "5")
        XCTAssertEqual(rules[4].port, 22)
        XCTAssertNil(rules[4].source, "Anywhere (v6) is everybody, not an address")

        // A port range has no single port to compare against.
        XCTAssertNil(rules[5].port)
        XCTAssertEqual(rules[5].transport, "tcp")

        XCTAssertTrue(FirewallParser.parseUFWRules("Status: inactive\n").isEmpty)
    }

    func testFirewalldRules() {
        let output = """
        public (active)
          target: default
          interfaces: eth0
          services: ssh dhcpv6-client
          ports: 22/tcp 80/tcp 8080-8090/tcp
          rich rules: rule family="ipv4" source address="10.0.0.0/8" port port="8080" protocol="tcp" accept rule family="ipv4" port port="9000" protocol="udp" drop
        """
        let rules = FirewallParser.parseFirewalldRules(output)
        XCTAssertEqual(rules.count, 5)
        XCTAssertEqual(rules[0].id, "port:22/tcp")
        XCTAssertEqual(rules[0].port, 22)
        XCTAssertEqual(rules[0].transport, "tcp")
        XCTAssertEqual(rules[0].action, "allow")
        XCTAssertEqual(rules[2].id, "port:8080-8090/tcp")
        XCTAssertNil(rules[2].port, "a range is kept as a rule without a single port")
        XCTAssertEqual(rules[3].action, "allow")
        XCTAssertEqual(rules[3].port, 8080)
        XCTAssertEqual(rules[3].transport, "tcp")
        XCTAssertEqual(rules[3].source, "10.0.0.0/8")
        XCTAssertEqual(rules[4].action, "deny")
        XCTAssertEqual(rules[4].port, 9000)
        XCTAssertEqual(rules[4].transport, "udp")
        XCTAssertNil(rules[4].source)
        XCTAssertTrue(rules[3].id.hasPrefix("rich:"))
    }

    func testNFTablesRules() {
        let output = """
        table inet filter {
        \tchain input {
        \t\ttype filter hook input priority filter; policy accept;
        \t\tiif "lo" accept
        \t\ttcp dport 22 accept
        \t\tip saddr 10.0.0.0/8 tcp dport 443 accept comment "web"
        \t\ttcp dport 8080 accept # handle 5
        \t\tudp dport 53 drop
        \t}
        }
        """
        let rules = FirewallParser.parseNFTRules(output)
        XCTAssertEqual(rules.count, 4)
        XCTAssertEqual(rules[0].port, 22)
        XCTAssertEqual(rules[0].transport, "tcp")
        XCTAssertEqual(rules[0].action, "allow")
        XCTAssertEqual(rules[0].id, "line:5")
        XCTAssertEqual(rules[1].port, 443)
        XCTAssertEqual(rules[1].source, "10.0.0.0/8")
        XCTAssertEqual(rules[2].id, "5", "a handle, when nft printed one, is the id to delete by")
        XCTAssertEqual(rules[2].port, 8080)
        XCTAssertEqual(rules[3].port, 53)
        XCTAssertEqual(rules[3].transport, "udp")
        XCTAssertEqual(rules[3].action, "deny")
        XCTAssertTrue(FirewallParser.parseRules(.ufw, ufwOutput).count == 6)
    }

    // MARK: - SSH port and addresses

    func testSSHPortFromSSHConnection() {
        XCTAssertEqual(FirewallParser.sshPort(fromSSHConnection: "10.0.0.5 54321 10.0.0.1 2222"), 2222)
        XCTAssertEqual(FirewallParser.sshPort(fromSSHConnection: "a b c 22\n"), 22)
        XCTAssertNil(FirewallParser.sshPort(fromSSHConnection: ""))
        XCTAssertNil(FirewallParser.sshPort(fromSSHConnection: "1.2.3.4 22 5.6.7.8 0"))
        XCTAssertNil(FirewallParser.sshPort(fromSSHConnection: "1.2.3.4 22"))
    }

    func testIPv4AndCIDRValidation() {
        XCTAssertTrue(FirewallParser.isValidIPv4("10.0.0.1"))
        XCTAssertTrue(FirewallParser.isValidIPv4("255.255.255.255"))
        XCTAssertFalse(FirewallParser.isValidIPv4("256.0.0.1"))
        XCTAssertFalse(FirewallParser.isValidIPv4("10.0.0"))
        XCTAssertFalse(FirewallParser.isValidIPv4("10.0.0.01"), "leading zeros are rejected, as inet_pton does")
        XCTAssertFalse(FirewallParser.isValidIPv4("10.0.0.1; id"))
        XCTAssertTrue(FirewallParser.isValidIPv4OrCIDR("10.0.0.0/8"))
        XCTAssertTrue(FirewallParser.isValidIPv4OrCIDR("10.0.0.5/32"))
        XCTAssertFalse(FirewallParser.isValidIPv4OrCIDR("10.0.0.0/33"))
        XCTAssertFalse(FirewallParser.isValidIPv4OrCIDR("10.0.0.0/"))
    }

    // MARK: - Anti-lockout

    func testGuardAgainstCuttingTheCurrentSSHSession() {
        XCTAssertEqual(FirewallGuard.risk(adding: .deny, port: 22, transport: .tcp, currentSSHPort: 22), .closesCurrentSSH(port: 22))
        XCTAssertEqual(FirewallGuard.risk(adding: .deny, port: 23, transport: .tcp, currentSSHPort: 22), .safe)
        XCTAssertEqual(FirewallGuard.risk(adding: .allow, port: 22, transport: .tcp, currentSSHPort: 22), .safe)
        XCTAssertEqual(FirewallGuard.risk(adding: .deny, port: 22, transport: .udp, currentSSHPort: 22), .safe)
        XCTAssertEqual(FirewallGuard.risk(adding: .deny, port: 22, transport: .tcp, currentSSHPort: nil), .unknownCurrentPort)

        let rules = FirewallParser.parseUFWRules(ufwOutput)
        XCTAssertEqual(FirewallGuard.risk(removing: rules[0], currentSSHPort: 22), .closesCurrentSSH(port: 22))
        XCTAssertEqual(FirewallGuard.risk(removing: rules[1], currentSSHPort: 22), .safe)
        XCTAssertEqual(FirewallGuard.risk(removing: rules[3], currentSSHPort: 22), .safe, "removing a deny rule never locks anyone out")
        XCTAssertEqual(FirewallGuard.risk(removing: rules[0], currentSSHPort: nil), .unknownCurrentPort)
    }

    // MARK: - Commands

    func testRuleCommandsAreValidatedAndQuoted() {
        XCTAssertEqual(FirewallCommands.rule(.ufw, action: .allow, port: 8080), "LC_ALL=C ufw allow 8080/tcp 2>&1")
        XCTAssertEqual(FirewallCommands.rule(.ufw, action: .deny, port: 25, transport: .tcp, source: "10.0.0.0/8"), "LC_ALL=C ufw deny proto tcp from 10.0.0.0/8 to any port 25 2>&1")
        XCTAssertEqual(FirewallCommands.rule(.ufw, action: .allow, port: 53, transport: .udp), "LC_ALL=C ufw allow 53/udp 2>&1")
        XCTAssertNil(FirewallCommands.rule(.ufw, action: .allow, port: 0))
        XCTAssertNil(FirewallCommands.rule(.ufw, action: .allow, port: 70000))
        XCTAssertNil(FirewallCommands.rule(.ufw, action: .allow, port: 22, source: "1.2.3.4; rm -rf /"))
        XCTAssertNil(FirewallCommands.rule(.firewalld, action: .allow, port: 22, source: "not-an-ip"))

        XCTAssertEqual(FirewallCommands.rule(.firewalld, action: .allow, port: 8080, transport: .tcp), "LC_ALL=C firewall-cmd --permanent --add-port=8080/tcp 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1")
        let rich = FirewallCommands.rule(.firewalld, action: .allow, port: 8080, source: "10.0.0.0/8")
        XCTAssertTrue(rich?.contains("--add-rich-rule='rule family=\"ipv4\" source address=\"10.0.0.0/8\" port port=\"8080\" protocol=\"tcp\" accept'") ?? false)
        XCTAssertTrue(FirewallCommands.rule(.firewalld, action: .deny, port: 23)?.contains("drop") ?? false)

        XCTAssertEqual(FirewallCommands.rule(.nftables, action: .allow, port: 22), "LC_ALL=C nft add rule inet filter input tcp dport 22 accept 2>&1")
        XCTAssertEqual(FirewallCommands.rule(.nftables, action: .allow, port: 22, source: "10.0.0.0/8"), "LC_ALL=C nft add rule inet filter input ip saddr 10.0.0.0/8 tcp dport 22 accept 2>&1")
        XCTAssertEqual(FirewallCommands.rule(.nftables, action: .deny, port: 23, transport: .udp), "LC_ALL=C nft add rule inet filter input udp dport 23 drop 2>&1")
    }

    func testRemoveCommandsOnlyAcceptRuleIDSTheyBuilt() {
        let ufwRules = FirewallParser.parseUFWRules(ufwOutput)
        XCTAssertEqual(FirewallCommands.removeRule(.ufw, rule: ufwRules[0]), "LC_ALL=C ufw --force delete 1 2>&1")
        XCTAssertNil(FirewallCommands.removeRule(.ufw, rule: FirewallRule(id: "1; rm -rf /", action: "allow")))

        XCTAssertEqual(
            FirewallCommands.removeRule(.firewalld, rule: FirewallRule(id: "port:22/tcp", action: "allow")),
            "LC_ALL=C firewall-cmd --permanent --remove-port=22/tcp 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
        )
        XCTAssertNil(FirewallCommands.removeRule(.firewalld, rule: FirewallRule(id: "port:22/tcp; id", action: "allow")))
        XCTAssertTrue(FirewallCommands.removeRule(.firewalld, rule: FirewallRule(id: "rich:rule family=\"ipv4\" port port=\"9000\" protocol=\"udp\" drop", action: "deny"))?.contains("--remove-rich-rule=") ?? false)

        let nftRules = FirewallParser.parseNFTRules("tcp dport 8080 accept # handle 5\n")
        XCTAssertEqual(FirewallCommands.removeRule(.nftables, rule: nftRules[0]), "LC_ALL=C nft delete rule inet filter input handle 5 2>&1")
        XCTAssertNil(FirewallCommands.removeRule(.nftables, rule: FirewallRule(id: "line:3", action: "allow")), "a line number is not an nft handle")
        XCTAssertNil(FirewallCommands.removeRule(.nftables, rule: FirewallRule(id: "5; id", action: "allow")))
    }

    // MARK: - Rollback

    func testArmedChangeSchedulesADetachedRollback() {
        let undo = "LC_ALL=C ufw --force delete allow 8080/tcp 2>&1"
        let armed = FirewallCommands.armed("LC_ALL=C ufw allow 8080/tcp 2>&1", undo: undo, token: "abc12345", seconds: 60)
        XCTAssertNotNil(armed)
        XCTAssertTrue(armed?.contains("sleep 60") ?? false)
        XCTAssertTrue(armed?.contains("setsid sh -c ") ?? false, "the timer is detached from this SSH channel")
        XCTAssertTrue(armed?.contains("/tmp/tamio-fw-abc12345.sh") ?? false)
        XCTAssertTrue(armed?.contains("[ -f \"$0\" ]") ?? false, "the undo only runs while the script is still there")
        XCTAssertTrue(armed?.hasSuffix("LC_ALL=C ufw allow 8080/tcp 2>&1") ?? false, "the change itself runs last")
        // The undo text is quoted, so its own command cannot leak into this shell.
        XCTAssertTrue(armed?.contains("'LC_ALL=C ufw --force delete allow 8080/tcp 2>&1'") ?? false)

        XCTAssertNil(FirewallCommands.armed("x", undo: "y", token: "short", seconds: 60), "a token must be long enough to be ours")
        XCTAssertNil(FirewallCommands.armed("x", undo: "y", token: "abc12345", seconds: 1), "too short a window")
        XCTAssertNil(FirewallCommands.armed("x", undo: "y\nz", token: "abc12345"), "a newline in the undo would run two commands")

        XCTAssertEqual(FirewallCommands.confirm("abc12345"), "rm -f /tmp/tamio-fw-abc12345.sh /tmp/tamio-fw-abc12345.snap 2>&1")
        XCTAssertNil(FirewallCommands.confirm("bad token"))
        XCTAssertTrue(FirewallCommands.snapshot(.ufw, token: "abc12345")?.contains("/tmp/tamio-fw-abc12345.snap") ?? false)
        XCTAssertNil(FirewallCommands.snapshot(.ufw, token: "x"))
    }

    // MARK: - Controller

    func testAnUnconnectedShellAnswersUnknown() {
        let controller = FirewallController(shell: NSRemoteShell())
        XCTAssertEqual(controller.availability(), .unknown)
        XCTAssertEqual(controller.rules(.ufw), .failed("not connected"))
        XCTAssertNil(controller.sshPort())
        XCTAssertNil(controller.apply(apply: "x", undo: "y", token: "abc12345"))
        XCTAssertNil(controller.confirm(token: "abc12345"))
        XCTAssertNil(controller.snapshot(.ufw, token: "abc12345"))
    }
}
