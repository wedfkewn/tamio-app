//
//  PackageTests.swift
//  TamioModuleTests
//
//  apt / pacman / dnf: detection, the compact listings each prints, package
//  name validation, non-interactive commands, and spotting a prompt that
//  needs the terminal.
//

import XCTest
import NSRemoteShell
@testable import TamioModule

final class PackageTests: XCTestCase {
    func testAvailability() {
        XCTAssertEqual(PackageParser.parseAvailability("package:apt\n"), .available(.apt))
        XCTAssertEqual(PackageParser.parseAvailability("package:pacman\n"), .available(.pacman))
        XCTAssertEqual(PackageParser.parseAvailability("package:dnf\n"), .available(.dnf))
        XCTAssertEqual(PackageParser.parseAvailability("package:none\n"), .missing)
        XCTAssertEqual(PackageParser.parseAvailability(""), .unknown)
        XCTAssertEqual(PackageParser.parseAvailability("sh: apt-get: not found"), .unknown)
        XCTAssertNil(PackageManagerAvailability.unknown.kind)
        XCTAssertEqual(PackageManagerAvailability.available(.dnf).kind, .dnf)
        XCTAssertTrue(PackageCommands.detect.contains("package:apt"))
        XCTAssertTrue(PackageCommands.detect.contains("package:pacman"))
        XCTAssertTrue(PackageCommands.detect.contains("package:dnf"))
        XCTAssertTrue(PackageCommands.detect.contains("package:none"))
    }

    func testInstalledListings() {
        let dpkg = "bash\t5.1-6ubuntu1\t3368\ncurl\t7.81.0-1\t500\nlibfoo2\t1.0\t\n"
        let debian = PackageParser.parseDPkgQuery(dpkg)
        XCTAssertEqual(debian.count, 3)
        XCTAssertEqual(debian[0].name, "bash")
        XCTAssertEqual(debian[0].version, "5.1-6ubuntu1")
        XCTAssertEqual(debian[0].details, "3368")
        XCTAssertNil(debian[2].details, "an empty size column is unknown, not an empty string")
        XCTAssertTrue(PackageParser.parseDPkgQuery("dpkg-query: no packages found matching nope\n").isEmpty)

        let pacman = PackageParser.parsePacmanQuery("bash 5.1.016-1\nlinux 6.1.1-1\n")
        XCTAssertEqual(pacman.map(\.name), ["bash", "linux"])
        XCTAssertEqual(pacman[0].version, "5.1.016-1")
        XCTAssertTrue(PackageParser.parsePacmanQuery("").isEmpty)

        let rpmText = "bash\t5.1.8-6.el9\nkernel\t5.14.0-1.el9\n"
        let fedoraPackages = PackageParser.parseRPMQuery(rpmText)
        XCTAssertEqual(fedoraPackages.map(\.name), ["bash", "kernel"])
        XCTAssertEqual(fedoraPackages[1].version, "5.14.0-1.el9")

        XCTAssertEqual(PackageParser.parseInstalled(.apt, dpkg).count, 3)
        XCTAssertEqual(PackageParser.parseInstalled(.pacman, "bash 5.1\n").count, 1)
        XCTAssertEqual(PackageParser.parseInstalled(.dnf, rpmText).count, 2)
    }

    func testUpgradableListings() {
        let apt = """
        Listing...
        libssl3/jammy-updates 3.0.2-0ubuntu1.10 amd64 [upgradable from: 3.0.2-0ubuntu1.9]
        curl/jammy 7.81.0-1ubuntu1.15 amd64 [upgradable from: 7.81.0-1ubuntu1.14]
        """
        let debian = PackageParser.parseAPTUpgradable(apt)
        XCTAssertEqual(debian.map(\.name), ["libssl3", "curl"])
        XCTAssertEqual(debian[0].candidateVersion, "3.0.2-0ubuntu1.10")
        XCTAssertEqual(debian[0].currentVersion, "3.0.2-0ubuntu1.9")

        let pacman = PackageParser.parsePacmanUpgradable("linux 6.1.0-1 -> 6.1.1-1\nfoo 1.0-1 -> 1.1-1 [ignored]\n")
        XCTAssertEqual(pacman.count, 2)
        XCTAssertEqual(pacman[0].name, "linux")
        XCTAssertEqual(pacman[0].currentVersion, "6.1.0-1")
        XCTAssertEqual(pacman[0].candidateVersion, "6.1.1-1")
        XCTAssertEqual(pacman[1].candidateVersion, "1.1-1", "the [ignored] suffix is not part of the version")

        let dnf = """
        kernel.x86_64          5.14.0-1.el9           baseos
        curl.x86_64            7.76.1-1.el9           baseos

        Obsoleting Packages
        foo.x86_64  1.0  baseos
        """
        let fedora = PackageParser.parseDNFUpdates(dnf)
        XCTAssertEqual(fedora.map(\.name), ["kernel", "curl"], "the arch suffix is stripped, the Obsoleting section is not an update")
        XCTAssertEqual(fedora[0].candidateVersion, "5.14.0-1.el9")
        XCTAssertNil(fedora[0].currentVersion, "dnf check-update does not say what is installed")

        XCTAssertEqual(PackageParser.parseUpgradable(.apt, apt).count, 2)
        XCTAssertTrue(PackageParser.parseUpgradable(.apt, "Listing...\n").isEmpty)
    }

    func testPromptsThatNeedTheTerminal() {
        XCTAssertTrue(PackageParser.needsTerminal("Do you want to continue? [Y/n] "))
        XCTAssertTrue(PackageParser.needsTerminal("[sudo] password for kk: "))
        XCTAssertTrue(PackageParser.needsTerminal("A terminal is required to read the password"))
        XCTAssertTrue(PackageParser.needsTerminal("Do you want to remove these packages? [Y/n]"))
        XCTAssertFalse(PackageParser.needsTerminal("Reading package lists...\nSetting up curl (7.81.0-1) ...\n"))
        XCTAssertFalse(PackageParser.needsTerminal(""))
    }

    func testPackageNamesAreWhitelisted() {
        XCTAssertTrue(PackageCommands.isValidPackageName("libssl3"))
        XCTAssertTrue(PackageCommands.isValidPackageName("g++"))
        XCTAssertTrue(PackageCommands.isValidPackageName("python3.11-minimal"))
        XCTAssertTrue(PackageCommands.isValidPackageName("curl:amd64"))
        XCTAssertFalse(PackageCommands.isValidPackageName("-y"), "an option is never a package")
        XCTAssertFalse(PackageCommands.isValidPackageName("--force-yes"))
        XCTAssertFalse(PackageCommands.isValidPackageName(""))
        XCTAssertFalse(PackageCommands.isValidPackageName("foo bar"))
        XCTAssertFalse(PackageCommands.isValidPackageName("foo;id"))
        XCTAssertFalse(PackageCommands.isValidPackageName("foo\nbar"))
        XCTAssertFalse(PackageCommands.isValidPackageName(String(repeating: "a", count: 201)))
        XCTAssertNil(PackageCommands.install(.apt, ["-y"]))
        XCTAssertNil(PackageCommands.install(.apt, []))
        XCTAssertNil(PackageCommands.remove(.dnf, ["curl", "git; rm -rf /"]), "one bad name refuses the whole command")
    }

    func testNonInteractiveCommands() {
        XCTAssertEqual(PackageCommands.install(.apt, ["curl"]), "LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get install -y 'curl' 2>&1")
        XCTAssertEqual(PackageCommands.install(.pacman, ["curl", "git"]), "LC_ALL=C pacman -S --noconfirm 'curl' 'git' 2>&1")
        XCTAssertEqual(PackageCommands.install(.dnf, ["curl"]), "LC_ALL=C dnf -y install 'curl' 2>&1")
        XCTAssertEqual(PackageCommands.remove(.apt, ["curl"]), "LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get remove -y 'curl' 2>&1")
        XCTAssertEqual(PackageCommands.remove(.pacman, ["curl"]), "LC_ALL=C pacman -R --noconfirm 'curl' 2>&1")
        XCTAssertEqual(PackageCommands.remove(.dnf, ["curl"]), "LC_ALL=C dnf -y remove 'curl' 2>&1")
        XCTAssertTrue(PackageCommands.upgradeAll(.apt).contains("apt-get upgrade -y"))
        XCTAssertTrue(PackageCommands.upgradeAll(.pacman).contains("pacman -Syu --noconfirm"))
        XCTAssertTrue(PackageCommands.upgradeAll(.dnf).contains("dnf -y upgrade"))
        XCTAssertTrue(PackageCommands.refreshIndex(.apt)?.contains("apt-get update") ?? false)
        XCTAssertNil(PackageCommands.refreshIndex(.pacman), "a partial -Sy is not offered")
        XCTAssertTrue(PackageCommands.list(.apt).contains("dpkg-query -W"))
        XCTAssertTrue(PackageCommands.list(.pacman).contains("pacman -Q"))
        XCTAssertTrue(PackageCommands.list(.dnf).contains("rpm -qa"))
        XCTAssertTrue(PackageCommands.upgradable(.apt).contains("apt list --upgradable"))
        XCTAssertTrue(PackageCommands.upgradable(.pacman).contains("pacman -Qu"))
        XCTAssertTrue(PackageCommands.upgradable(.dnf).contains("dnf -q check-update"))
    }

    func testAnUnconnectedShellAnswersUnknownAndNil() {
        let controller = PackageController(shell: NSRemoteShell())
        XCTAssertEqual(controller.availability(), .unknown)
        XCTAssertNil(controller.installed(.apt))
        XCTAssertNil(controller.upgradable(.apt))
        XCTAssertNil(controller.install(.apt, ["curl"]))
        XCTAssertNil(controller.remove(.apt, ["curl"]))
        XCTAssertNil(controller.upgradeAll(.apt))
        XCTAssertNil(controller.refreshIndex(.apt))
        XCTAssertNil(controller.refreshIndex(.pacman))
        XCTAssertTrue(controller.needsTerminal("Do you want to continue? [Y/n]"))
    }
}
