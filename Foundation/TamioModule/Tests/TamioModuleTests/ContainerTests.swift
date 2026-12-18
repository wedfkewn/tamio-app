//
//  ContainerTests.swift
//  TamioModuleTests
//
//  Docker / Podman: engine detection in three states, the tables the CLI
//  prints, stats units, inspect (environment values are counted, not
//  kept), and container names that must never become shell words.
//

import XCTest
import NSRemoteShell
@testable import TamioModule

final class ContainerTests: XCTestCase {
    // MARK: - Detection

    func testAvailabilityIsThreeStates() {
        XCTAssertEqual(
            ContainerParser.parseAvailability("docker\tDocker version 27.3.1, build ce12230\n"),
            .available(engine: .docker, version: "Docker version 27.3.1, build ce12230")
        )
        XCTAssertEqual(
            ContainerParser.parseAvailability("podman\tpodman version 5.2.3\n"),
            .available(engine: .podman, version: "podman version 5.2.3")
        )
        XCTAssertEqual(ContainerParser.parseAvailability("container-missing\n"), .missing)
        // No answer, an unrecognised answer or a shell error is "unknown",
        // never "not installed".
        XCTAssertEqual(ContainerParser.parseAvailability(""), .unknown)
        XCTAssertEqual(ContainerParser.parseAvailability("   \n"), .unknown)
        XCTAssertEqual(ContainerParser.parseAvailability("bash: docker: command not found"), .unknown)
        XCTAssertEqual(ContainerParser.parseAvailability("Welcome to Ubuntu\n"), .unknown)
        XCTAssertNil(ContainerEngineAvailability.unknown.engine)
        XCTAssertNil(ContainerEngineAvailability.missing.engine)
        XCTAssertEqual(ContainerEngineAvailability.available(engine: .podman, version: nil).engine, .podman)

        // A docker line without the tab still names the engine, version unknown.
        XCTAssertEqual(ContainerParser.parseAvailability("docker"), .available(engine: .docker, version: nil))
    }

    func testDetectCommandCoversBothEnginesInCLocale() {
        let detect = ContainerCommands.detect
        XCTAssertTrue(detect.contains("command -v docker"))
        XCTAssertTrue(detect.contains("command -v podman"))
        XCTAssertTrue(detect.contains("container-missing"))
        XCTAssertTrue(detect.contains("LC_ALL=C docker --version"))
        XCTAssertTrue(detect.contains("LC_ALL=C podman --version"))
        // docker is checked first.
        XCTAssertLessThan(detect.range(of: "command -v docker")!.lowerBound, detect.range(of: "command -v podman")!.lowerBound)
    }

    // MARK: - Lists

    private let containersOutput = """
    a1b2c3d4e5f6\tweb\tnginx:1.27\trunning\tUp 2 hours\t0.0.0.0:8080->80/tcp
    9f8e7d6c5b4a\tmetrics\tprom/prometheus:v2.54\trunning\tUp 2 hours\t9090/tcp
    0011223344556677\tbroken\talpine:3\texited\tExited (137) 3 minutes ago\t
    """

    func testContainersAreParsed() {
        let rows = ContainerParser.parseContainers(containersOutput)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].id, "a1b2c3d4e5f6")
        XCTAssertEqual(rows[0].name, "web")
        XCTAssertEqual(rows[0].image, "nginx:1.27")
        XCTAssertEqual(rows[0].state, "running")
        XCTAssertEqual(rows[0].status, "Up 2 hours")
        XCTAssertEqual(rows[0].ports, "0.0.0.0:8080->80/tcp")
        XCTAssertTrue(rows[0].isRunning)
        XCTAssertEqual(rows[1].name, "metrics")
        XCTAssertEqual(rows[1].ports, "9090/tcp")
        XCTAssertFalse(rows[2].isRunning)
        XCTAssertEqual(rows[2].id, "0011223344556677")
        XCTAssertEqual(rows[2].ports, "")
        XCTAssertEqual(rows[2].status, "Exited (137) 3 minutes ago")
    }

    func testContainerRowsWithoutAValidIDAreSkipped() {
        let output = "Error response from daemon: Cannot connect to the Docker daemon\nshort\tname\timage\trunning\tUp\t\n"
        XCTAssertTrue(ContainerParser.parseContainers(output).isEmpty)
        XCTAssertTrue(ContainerParser.parseContainers("").isEmpty)
    }

    func testImagesNetworksVolumes() {
        let images = ContainerParser.parseImages("""
        nginx\t1.27\ta1b2c3d4e5f6\t188 MB\t2 weeks ago
        postgres\t\t9f8e7d6c5b4a\t410 MB\t3 weeks ago
        """)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0].reference, "nginx:1.27")
        XCTAssertEqual(images[0].imageID, "a1b2c3d4e5f6")
        XCTAssertEqual(images[1].reference, "postgres", "an untagged image keeps its repository alone")
        XCTAssertNotEqual(images[0].id, images[1].id)

        let networks = ContainerParser.parseNetworks("""
        f1e2d3c4b5a6\tbridge\tbridge\tlocal
        0a1b2c3d4e5f\tapp_default\tbridge\tlocal
        """)
        XCTAssertEqual(networks.map(\.name), ["bridge", "app_default"])
        XCTAssertEqual(networks[1].driver, "bridge")
        XCTAssertEqual(networks[1].scope, "local")

        let volumes = ContainerParser.parseVolumes("""
        pgdata\tlocal
        app_uploads\tlocal
        """)
        XCTAssertEqual(volumes.map(\.name), ["pgdata", "app_uploads"])
        XCTAssertEqual(volumes[0].driver, "local")
        XCTAssertTrue(ContainerParser.parseVolumes("").isEmpty)
    }

    // MARK: - Stats

    private let statsOutput = """
    a1b2c3d4e5f6\tweb\t12.34%\t45.6MiB / 1.5GiB\t1.2kB / 3.4MB\t0B / 12.3MB
    9f8e7d6c5b4a\tmetrics\t0.00%\t0B / 0B\t0B / 0B\t0B / 0B
    """

    func testStatsWithUnits() {
        let rows = ContainerParser.parseStats(statsOutput)
        XCTAssertEqual(rows.count, 2)

        let web = rows[0]
        XCTAssertEqual(web.containerID, "a1b2c3d4e5f6")
        XCTAssertEqual(web.name, "web")
        XCTAssertEqual(web.cpuPercent, 12.34, accuracy: 0.0001)
        XCTAssertEqual(web.memoryBytes ?? 0, 45.6 * 1024 * 1024, accuracy: 1)
        XCTAssertEqual(web.memoryLimitBytes ?? 0, 1.5 * 1024 * 1024 * 1024, accuracy: 1)
        XCTAssertEqual(web.networkInBytes ?? 0, 1_200, accuracy: 0.001)
        XCTAssertEqual(web.networkOutBytes ?? 0, 3_400_000, accuracy: 0.001)
        XCTAssertEqual(web.blockReadBytes ?? 0, 0, accuracy: 0.001)
        XCTAssertEqual(web.blockWriteBytes ?? 0, 12_300_000, accuracy: 0.001)
        XCTAssertEqual(web.memoryPercent ?? 0, 45.6 / 1536 * 100, accuracy: 0.001)

        // 0B / 0B: the limit is zero, so there is no honest percentage.
        let metrics = rows[1]
        XCTAssertEqual(metrics.cpuPercent, 0)
        XCTAssertEqual(metrics.memoryBytes, 0)
        XCTAssertEqual(metrics.memoryLimitBytes, 0)
        XCTAssertNil(metrics.memoryPercent)
    }

    func testUnknownUnitsAreNilNotZero() {
        XCTAssertNil(ContainerParser.parseQuantity("--"))
        XCTAssertNil(ContainerParser.parseQuantity("N/A"))
        XCTAssertNil(ContainerParser.parseQuantity(""))
        XCTAssertNil(ContainerParser.parseQuantity("12.3XB"))
        XCTAssertNil(ContainerParser.parsePercent("--"))
        XCTAssertNil(ContainerParser.parsePercent("12.3"))
        XCTAssertNil(ContainerParser.parsePercent("N/A"))
        XCTAssertEqual(ContainerParser.parseQuantity("1024B"), 1024)
        XCTAssertEqual(ContainerParser.parseQuantity("1KiB"), 1024)
        XCTAssertEqual(ContainerParser.parseQuantity("1kB"), 1_000)
        XCTAssertEqual(ContainerParser.parseQuantity("1TiB"), 1024 * 1024 * 1024 * 1024)
        XCTAssertEqual(ContainerParser.parseQuantity("1.5GiB"), 1.5 * 1024 * 1024 * 1024)
        XCTAssertEqual(ContainerParser.parseQuantity("7"), 7, "a bare number is bytes")

        // A stats row whose CPU column does not parse is dropped rather than shown as 0 %.
        let bad = "a1b2c3d4e5f6\tweb\t--\t45.6MiB / 1.5GiB\t1.2kB / 3.4MB\t0B / 12.3MB\n"
        XCTAssertTrue(ContainerParser.parseStats(bad).isEmpty)

        // A missing half does not stop the other half from being read.
        let partial = ContainerParser.parseStats("a1b2c3d4e5f6\tweb\t1.00%\t45.6MiB / N/A\t--\t0B / 12.3MB\n")
        XCTAssertEqual(partial.count, 1)
        XCTAssertEqual(partial[0].memoryBytes ?? 0, 45.6 * 1024 * 1024, accuracy: 1)
        XCTAssertNil(partial[0].memoryLimitBytes)
        XCTAssertNil(partial[0].memoryPercent)
        XCTAssertNil(partial[0].networkInBytes)
        XCTAssertEqual(partial[0].blockWriteBytes ?? 0, 12_300_000, accuracy: 0.001)
    }

    func testEngineErrorsAreNotAnEmptyList() {
        XCTAssertNotNil(ContainerParser.engineError(in: "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?\n"))
        XCTAssertNotNil(ContainerParser.engineError(in: "permission denied while trying to connect to the Docker daemon socket at unix:///var/run/docker.sock\n"))
        XCTAssertNotNil(ContainerParser.engineError(in: "Error response from daemon: conflict: unable to delete 123 (must be forced)\n"))
        XCTAssertNotNil(ContainerParser.engineError(in: "bash: docker: command not found\n"))
        // podman-docker prints this notice before normal output: neutral, not an error.
        XCTAssertNil(ContainerParser.engineError(in: "Emulate Docker CLI using podman. Create /etc/containers/nodocker to quiet msg.\n"))
        // A table row is a row even when the container is called "error-handler".
        XCTAssertNil(ContainerParser.engineError(in: containersOutput))
        XCTAssertNil(ContainerParser.engineError(in: "a1b2c3d4e5f6\terror-handler\talpine:3\trunning\tUp 1 hour\t\n"))
        XCTAssertNil(ContainerParser.engineError(in: ""))
        XCTAssertNil(ContainerParser.engineError(in: "   \n"))
        // The wording the error line itself is kept for the view to show.
        XCTAssertEqual(ContainerParser.engineError(in: "Error response from daemon: boom\nmore"), "Error response from daemon: boom")
    }

    // MARK: - Compose

    func testComposeProjectsFromJSON() {
        let output = """
        [{"Name":"app","Status":"running(2)","ConfigFiles":"/srv/app/compose.yml"},{"Name":"empty","Status":"exited(0)","ConfigFiles":"/srv/empty/compose.yaml"}]
        """
        let projects = ContainerParser.parseComposeProjects(output)
        XCTAssertEqual(projects.map(\.name), ["app", "empty"])
        XCTAssertEqual(projects[0].status, "running(2)")
        XCTAssertEqual(projects[0].configFiles, "/srv/app/compose.yml")
        // An older CLI prints a message instead of JSON: no rows, not a crash.
        XCTAssertTrue(ContainerParser.parseComposeProjects("docker: 'compose' is not a docker command.").isEmpty)
        XCTAssertTrue(ContainerParser.parseComposeProjects("").isEmpty)
    }

    // MARK: - Inspect

    private let inspectOutput = """
    [{"Id":"a1b2c3d4e5f6a1b2c3d4e5f6","Name":"/web","Created":"2026-12-01T10:00:00Z",
      "Config":{"Image":"nginx:1.27","Cmd":["nginx","-g","daemon off;"],"Env":["PATH=/usr/sbin:/usr/bin","NGINX_VERSION=1.27","DB_PASSWORD=secret"]},
      "State":{"Status":"running","StartedAt":"2026-12-18T08:00:00Z","FinishedAt":"0001-01-01T00:00:00Z","Health":{"Status":"healthy"}},
      "HostConfig":{"RestartPolicy":{"Name":"unless-stopped"}},
      "Mounts":[{"Type":"volume","Name":"html","Source":"/var/lib/docker/volumes/html/_data","Destination":"/usr/share/nginx/html"}],
      "NetworkSettings":{"Networks":{"app_default":{},"bridge":{}}}}]
    """

    func testInspectReadsTheEssentialsAndCountsEnvironment() {
        guard let detail = ContainerParser.parseInspect(inspectOutput) else { return XCTFail("inspect did not parse") }
        XCTAssertEqual(detail.id, "a1b2c3d4e5f6a1b2c3d4e5f6")
        XCTAssertEqual(detail.name, "web", "the leading slash is not part of the name")
        XCTAssertEqual(detail.image, "nginx:1.27")
        XCTAssertEqual(detail.command, ["nginx", "-g", "daemon off;"])
        XCTAssertEqual(detail.state, "running")
        XCTAssertEqual(detail.restartPolicy, "unless-stopped")
        XCTAssertEqual(detail.health, "healthy")
        XCTAssertEqual(detail.environmentCount, 3)
        XCTAssertEqual(detail.networks, ["app_default", "bridge"])
        XCTAssertEqual(detail.mounts.count, 1)
        XCTAssertTrue(detail.mounts[0].contains("/usr/share/nginx/html"))
        XCTAssertEqual(detail.startedAt, "2026-12-18T08:00:00Z")
        XCTAssertNotNil(detail.created)
        // The environment values themselves are not kept anywhere on the detail.
        let mirror = Mirror(reflecting: detail)
        for child in mirror.children {
            XCTAssertFalse(String(describing: child.value).contains("DB_PASSWORD"), "secret env value leaked into \(child.label ?? "?")")
        }
    }

    func testInspectWithoutOptionalSections() {
        let minimal = #"[{"Id":"abc","Name":"plain","Config":{"Image":"alpine:3"},"State":{"Status":"created"}}]"#
        guard let detail = ContainerParser.parseInspect(minimal) else { return XCTFail("minimal inspect did not parse") }
        XCTAssertEqual(detail.name, "plain")
        XCTAssertEqual(detail.state, "created")
        XCTAssertNil(detail.restartPolicy, "an empty restart policy is unknown, not a name")
        XCTAssertNil(detail.health)
        XCTAssertEqual(detail.environmentCount, 0)
        XCTAssertTrue(detail.mounts.isEmpty)
        XCTAssertTrue(detail.networks.isEmpty)
        XCTAssertNil(ContainerParser.parseInspect("Error: No such object: nope"))
        XCTAssertNil(ContainerParser.parseInspect(""))
    }

    // MARK: - Commands

    func testListCommandsUseCLocaleAndTabFormat() {
        for engine in ContainerEngineKind.allCases {
            XCTAssertTrue(ContainerCommands.list(engine).hasPrefix("LC_ALL=C \(engine.rawValue) ps -a --format "))
            XCTAssertTrue(ContainerCommands.list(engine).contains("{{.Names}}"))
            XCTAssertTrue(ContainerCommands.stats(engine).hasPrefix("LC_ALL=C \(engine.rawValue) stats --no-stream --format "))
            XCTAssertTrue(ContainerCommands.images(engine).hasPrefix("LC_ALL=C \(engine.rawValue) images --format "))
            XCTAssertTrue(ContainerCommands.networks(engine).hasPrefix("LC_ALL=C \(engine.rawValue) network ls --format "))
            XCTAssertTrue(ContainerCommands.volumes(engine).hasPrefix("LC_ALL=C \(engine.rawValue) volume ls --format "))
            XCTAssertTrue(ContainerCommands.composeProjects(engine).contains("compose ls -a --format json"))
        }
        // The format string is single-quoted so the shell leaves the braces alone.
        XCTAssertTrue(ContainerCommands.list(.docker).contains("'{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}\t{{.Ports}}'"))
    }

    func testCommandsQuoteValidReferencesAndRefuseOthers() {
        XCTAssertEqual(ContainerCommands.start(.docker, container: "web"), "docker start 'web' 2>&1")
        XCTAssertEqual(ContainerCommands.stop(.podman, container: "app_db-1"), "podman stop 'app_db-1' 2>&1")
        XCTAssertEqual(ContainerCommands.restart(.docker, container: "a1b2c3d4e5f6"), "docker restart 'a1b2c3d4e5f6' 2>&1")
        XCTAssertEqual(ContainerCommands.remove(.docker, container: "broken"), "docker rm 'broken' 2>&1")
        XCTAssertEqual(ContainerCommands.remove(.docker, container: "broken", force: true), "docker rm -f 'broken' 2>&1")
        XCTAssertEqual(ContainerCommands.logs(.docker, container: "web"), "docker logs --tail 200 'web' 2>&1")
        XCTAssertEqual(ContainerCommands.logs(.docker, container: "web", lines: 50, timestamps: true), "docker logs --tail 50 --timestamps 'web' 2>&1")
        XCTAssertEqual(ContainerCommands.inspect(.docker, container: "web"), "docker inspect 'web' 2>&1")

        // Lines are clamped: a huge tail cannot flood the channel, zero is one.
        XCTAssertTrue(ContainerCommands.logs(.docker, container: "web", lines: 0)?.contains("--tail 1 ") ?? false)
        XCTAssertTrue(ContainerCommands.logs(.docker, container: "web", lines: 1_000_000)?.contains("--tail 5000 ") ?? false)

        for hostile in ["web; rm -rf /", "-f", "--privileged", "web\nid", "web && id", "$(id)", "`id`", "web tv", "", "a/b", ".hidden", "a'b"] {
            XCTAssertFalse(ContainerCommands.isValidReference(hostile), "accepted \(hostile)")
            XCTAssertNil(ContainerCommands.start(.docker, container: hostile), "built start for \(hostile)")
            XCTAssertNil(ContainerCommands.stop(.docker, container: hostile))
            XCTAssertNil(ContainerCommands.restart(.docker, container: hostile))
            XCTAssertNil(ContainerCommands.remove(.docker, container: hostile, force: true))
            XCTAssertNil(ContainerCommands.logs(.docker, container: hostile))
            XCTAssertNil(ContainerCommands.inspect(.docker, container: hostile))
        }
        XCTAssertFalse(ContainerCommands.isValidReference(String(repeating: "a", count: 129)))
        XCTAssertTrue(ContainerCommands.isValidReference(String(repeating: "a", count: 128)))
    }

    // MARK: - Controller

    func testAnUnconnectedShellAnswersUnknownAndNil() {
        let controller = ContainerController(shell: NSRemoteShell())
        XCTAssertEqual(controller.availability(), .unknown, "not being able to ask is unknown, not missing")
        XCTAssertNil(controller.lastError, "never asked: there is no error message to show")
        XCTAssertNil(controller.containers(.docker))
        XCTAssertNil(controller.stats(.docker))
        XCTAssertNil(controller.images(.docker))
        XCTAssertNil(controller.networks(.docker))
        XCTAssertNil(controller.volumes(.docker))
        XCTAssertNil(controller.composeProjects(.docker))
        XCTAssertNil(controller.inspect(.docker, container: "web"))
        XCTAssertNil(controller.logs(.docker, container: "web"))
        XCTAssertNil(controller.start(.docker, container: "web"))
        XCTAssertNil(controller.stop(.docker, container: "web"))
        XCTAssertNil(controller.restart(.docker, container: "web"))
        XCTAssertNil(controller.remove(.docker, container: "web", force: true))
    }
}
