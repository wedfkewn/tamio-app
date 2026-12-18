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
        XCTAssertTrue(FirewallCommands.list(.nftables).contains("LC_ALL=C nft -a list ruleset"), "handles only come with -a")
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

    func testFirewalldRulesFromRealMultilineOutput() {
        // `firewall-cmd --list-all` prints rich rules one indented line each
        // under `rich rules:` — that is the shape a real host returns.
        let output = """
        public (active)
          target: default
          icmp-block-inversion: no
          interfaces: eth0
          sources:
          services: ssh dhcpv6-client
          ports: 22/tcp 80/tcp 8080-8090/tcp
          protocols:
          forward: yes
          masquerade: no
          forward-ports:
          source-ports:
          icmp-blocks:
          rich rules:
        	rule family="ipv4" source address="10.0.0.0/8" port port="8080" protocol="tcp" accept
        	rule family="ipv4" port port="9000" protocol="udp" drop
        """
        let rules = FirewallParser.parseFirewalldRules(output)
        XCTAssertEqual(rules.count, 5)
        XCTAssertEqual(rules[0].id, "port:22/tcp")
        XCTAssertEqual(rules[0].port, 22)
        XCTAssertEqual(rules[0].transport, "tcp")
        XCTAssertEqual(rules[0].action, "allow")
        XCTAssertEqual(rules[2].id, "port:8080-8090/tcp")
        XCTAssertNil(rules[2].port, "a range is kept as a rule without a single port")

        let allow = rules[3]
        XCTAssertEqual(allow.action, "allow")
        XCTAssertEqual(allow.port, 8080)
        XCTAssertEqual(allow.transport, "tcp")
        XCTAssertEqual(allow.source, "10.0.0.0/8")
        // The id keeps the whole `rule ...` text: that is what --remove-rich-rule wants.
        XCTAssertEqual(allow.id, "rich:rule family=\"ipv4\" source address=\"10.0.0.0/8\" port port=\"8080\" protocol=\"tcp\" accept")
        XCTAssertEqual(allow.raw, "rule family=\"ipv4\" source address=\"10.0.0.0/8\" port port=\"8080\" protocol=\"tcp\" accept")

        let deny = rules[4]
        XCTAssertEqual(deny.action, "deny")
        XCTAssertEqual(deny.port, 9000)
        XCTAssertEqual(deny.transport, "udp")
        XCTAssertNil(deny.source)
        XCTAssertEqual(deny.id, "rich:rule family=\"ipv4\" port port=\"9000\" protocol=\"udp\" drop")
    }

    func testFirewalldRulesInlineFormAlsoReads() {
        // An older firewalld prints the rules after the colon on one line.
        let inline = "public (active)\n  ports: 22/tcp\n  rich rules: rule family=\"ipv4\" port port=\"3306\" protocol=\"tcp\" accept\n"
        let rules = FirewallParser.parseFirewalldRules(inline)
        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(rules[1].id, "rich:rule family=\"ipv4\" port port=\"3306\" protocol=\"tcp\" accept")
        XCTAssertEqual(rules[1].port, 3306)
        XCTAssertEqual(rules[1].action, "allow")
        // An empty `rich rules:` line followed by a non-rule line adds nothing.
        XCTAssertEqual(FirewallParser.parseFirewalldRules("public (active)\n  rich rules:\n  ports: 22/tcp\n").count, 1)
    }

    func testNFTablesRulesFromAnnotatedOutput() {
        // `nft -a list ruleset`: handles come with `-a`, the table / chain
        // headers say where each rule lives.
        let output = """
        table inet filter { # handle 1
        	chain input { # handle 2
        		type filter hook input priority filter; policy accept;
        		iif "lo" accept
        		tcp dport 22 accept # handle 5
        		ip saddr 10.0.0.0/8 tcp dport 443 accept comment "web" # handle 6
        		tcp dport 8080 accept # handle 7
        		udp dport 53 drop # handle 8
        	}
        }
        table ip nat {
        	chain prerouting {
        		tcp dport 2222 accept # handle 12
        	}
        }
        """
        let rules = FirewallParser.parseNFTRules(output)
        XCTAssertEqual(rules.count, 5)
        XCTAssertEqual(rules[0].id, "5", "the handle is the id to delete by")
        XCTAssertEqual(rules[0].port, 22)
        XCTAssertEqual(rules[0].transport, "tcp")
        XCTAssertEqual(rules[0].action, "allow")
        XCTAssertEqual(rules[0].raw, "tcp dport 22 accept", "the `# handle N` note is not display text")
        XCTAssertEqual(rules[0].nftTarget, NFTTarget(family: "inet", table: "filter", chain: "input"))
        XCTAssertEqual(rules[1].port, 443)
        XCTAssertEqual(rules[1].source, "10.0.0.0/8")
        XCTAssertEqual(rules[2].port, 8080)
        XCTAssertEqual(rules[3].port, 53)
        XCTAssertEqual(rules[3].transport, "udp")
        XCTAssertEqual(rules[3].action, "deny")
        XCTAssertEqual(rules[4].nftTarget, NFTTarget(family: "ip", table: "nat", chain: "prerouting"), "the table / chain is tracked per ruleset")
        XCTAssertEqual(rules[4].id, "12")

        // A rule outside any named table/chain has no target: it can be
        // shown but not changed.
        let loose = FirewallParser.parseNFTRules("tcp dport 8080 accept # handle 5\n")
        XCTAssertEqual(loose.count, 1)
        XCTAssertNil(loose[0].nftTarget)
        XCTAssertEqual(loose[0].id, "5")
    }

    func testRuleStateDistinguishesInactiveAndUnknown() {
        XCTAssertEqual(FirewallParser.parseRuleState(.ufw, "Status: inactive\n"), .inactive)
        if case let .rules(rules) = FirewallParser.parseRuleState(.ufw, ufwOutput) {
            XCTAssertEqual(rules.count, 6)
        } else {
            XCTFail("an active ufw answer is a rule list")
        }
        XCTAssertEqual(FirewallParser.parseRuleState(.ufw, "garbage"), .unrecognised("garbage"))
        XCTAssertEqual(FirewallParser.parseRuleState(.firewalld, "FirewallD is not running\n"), .inactive)
        // An existing but empty nft ruleset is a rule list with no rules, not a failure.
        XCTAssertEqual(FirewallParser.parseRuleState(.nftables, "table inet filter {\n\tchain input {\n\t}\n}\n"), .rules([]))
        XCTAssertEqual(FirewallParser.parseRuleState(.nftables, "nft: command not found"), .unrecognised("nft: command not found"))
    }

    func testEmptyNFTListingIsAnEmptyRuleset() {
        // A host with no nft tables prints nothing at all for `nft -a list ruleset`.
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .nftables, output: ""), .rules([]))
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .nftables, output: "  \n"), .rules([]))
        // ufw and firewalld always print a status line: empty there is a failure.
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .ufw, output: ""), .failed("no answer"))
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .firewalld, output: ""), .failed("no answer"))
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .ufw, output: "Status: inactive\n"), .inactive)
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .ufw, output: "ERROR: You need to be root to run this script, please use sudo\n"), .noPermission)
        XCTAssertEqual(FirewallController.parseRulesRead(kind: .nftables, output: "nft: command not found"), .failed("nft: command not found"))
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

        let target = NFTTarget(family: "inet", table: "filter", chain: "input")
        XCTAssertEqual(FirewallCommands.rule(.nftables, action: .allow, port: 22, target: target), "LC_ALL=C nft add rule inet filter input tcp dport 22 accept 2>&1")
        XCTAssertEqual(FirewallCommands.rule(.nftables, action: .allow, port: 22, source: "10.0.0.0/8", target: target), "LC_ALL=C nft add rule inet filter input ip saddr 10.0.0.0/8 tcp dport 22 accept 2>&1")
        XCTAssertEqual(FirewallCommands.rule(.nftables, action: .deny, port: 23, transport: .udp, target: target), "LC_ALL=C nft add rule inet filter input udp dport 23 drop 2>&1")
        // Without a known table / chain the change is disabled, never guessed.
        XCTAssertNil(FirewallCommands.rule(.nftables, action: .allow, port: 22))
        XCTAssertNil(FirewallCommands.rule(.nftables, action: .allow, port: 22, target: NFTTarget(family: "inet", table: "filter", chain: "input; id")))
        XCTAssertNil(FirewallCommands.rule(.nftables, action: .allow, port: 22, target: NFTTarget(family: "inet", table: "", chain: "input")))
        XCTAssertTrue(FirewallCommands.list(.nftables).contains("nft -a list ruleset"), "handles only come with -a")
    }

    func testRemoveCommandsOnlyAcceptRuleIDSTheyBuilt() {
        let ufwRules = FirewallParser.parseUFWRules(ufwOutput)
        XCTAssertEqual(FirewallCommands.removeRule(.ufw, rule: ufwRules[0]), "LC_ALL=C ufw --force delete 1 2>&1")
        XCTAssertNil(FirewallCommands.removeRule(.ufw, rule: FirewallRule(id: "1; rm -rf /", action: "allow")))

        let firewalldOutput = "public (active)\n  ports: 22/tcp 80/tcp\n  rich rules:\n\trule family=\"ipv4\" port port=\"9000\" protocol=\"udp\" drop\n"
        let fwdRules = FirewallParser.parseFirewalldRules(firewalldOutput)
        XCTAssertEqual(
            FirewallCommands.removeRule(.firewalld, rule: fwdRules[0]),
            "LC_ALL=C firewall-cmd --permanent --remove-port=22/tcp 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1"
        )
        XCTAssertEqual(
            FirewallCommands.removeRule(.firewalld, rule: fwdRules[2]),
            "LC_ALL=C firewall-cmd --permanent --remove-rich-rule='rule family=\"ipv4\" port port=\"9000\" protocol=\"udp\" drop' 2>&1 && LC_ALL=C firewall-cmd --reload 2>&1",
            "the id the parser produced goes back out with its `rule ` prefix intact"
        )
        XCTAssertNil(FirewallCommands.removeRule(.firewalld, rule: FirewallRule(id: "port:22/tcp; id", action: "allow")))

        let nftRules = FirewallParser.parseNFTRules("table inet filter {\n\tchain input {\n\t\ttcp dport 8080 accept # handle 5\n\t}\n}\n")
        XCTAssertEqual(FirewallCommands.removeRule(.nftables, rule: nftRules[0]), "LC_ALL=C nft delete rule inet filter input handle 5 2>&1")
        // No table / chain read, or an id that is not a handle: refused.
        XCTAssertNil(FirewallCommands.removeRule(.nftables, rule: FirewallRule(id: "5", action: "allow")))
        XCTAssertNil(FirewallCommands.removeRule(.nftables, rule: FirewallRule(id: "line:3", action: "allow", nftTarget: NFTTarget(family: "inet", table: "filter", chain: "input"))))
        XCTAssertNil(FirewallCommands.removeRule(.nftables, rule: FirewallRule(id: "5; id", action: "allow", nftTarget: NFTTarget(family: "inet", table: "filter", chain: "input"))))
    }

    // MARK: - Rollback

    func testArmedChangeSchedulesADetachedRollback() {
        let undo = "LC_ALL=C ufw --force delete allow 8080/tcp 2>&1"
        let armed = FirewallCommands.armed("LC_ALL=C ufw allow 8080/tcp 2>&1", undo: undo, token: "abc12345", seconds: 60)
        XCTAssertNotNil(armed)
        XCTAssertTrue(armed?.hasPrefix("umask 077; ") ?? false, "the rollback script is private to the user")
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
        XCTAssertTrue(FirewallCommands.snapshot(.ufw, token: "abc12345")?.hasPrefix("umask 077; ") ?? false)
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
