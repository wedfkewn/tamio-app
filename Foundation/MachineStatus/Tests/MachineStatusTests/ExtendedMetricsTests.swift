//
//  ExtendedMetricsTests.swift
//  MachineStatusTests
//
//  Fixture-driven tests for the slow monitor probe: thermal zones, hwmon,
//  cpufreq, who, uname / cpuinfo / DMI, DRM GPU temperature, SMART, and the
//  nvidia-smi temperature column.
//

@testable import MachineStatus
import XCTest

final class ExtendedMetricsTests: XCTestCase {
    // MARK: - Temperature

    private let thermalFixture = """
    thermal	thermal_zone0	x86_pkg_temp	53000
    thermal	thermal_zone1	acpitz	27800
    thermal	thermal_zone2		
    thermal	thermal_zone3	iwlwifi_1	-5000
    """

    func testThermalZonesBecomeSensors() {
        let sensors = ExtendedMetricsParser.parseThermalZones(thermalFixture)
        XCTAssertEqual(sensors.count, 3)
        XCTAssertEqual(sensors[0].id, "thermal:thermal_zone0")
        XCTAssertEqual(sensors[0].name, "x86_pkg_temp")
        XCTAssertEqual(sensors[0].celsius, 53.0, accuracy: 0.0001)
        XCTAssertEqual(sensors[1].celsius, 27.8, accuracy: 0.0001)
        // A zone without a value is skipped, not reported as zero.
        XCTAssertFalse(sensors.contains { $0.id == "thermal:thermal_zone2" })
        // A sub-zero sensor is a real reading on some boards.
        XCTAssertEqual(sensors[2].id, "thermal:thermal_zone3")
        XCTAssertEqual(sensors[2].celsius, -5.0, accuracy: 0.0001)
    }

    private let hwmonFixture = """
    hwmon	coretemp	temp1_input	45000
    hwmon	coretemp	temp2_input	46000
    hwmon	nvme	temp1_input	38850
    hwmon	acpitz	temp1_input	bad
    """

    func testHwmonSensorsReadTheirChipAndLabel() {
        let sensors = ExtendedMetricsParser.parseHwmon(hwmonFixture)
        XCTAssertEqual(sensors.count, 3)
        XCTAssertEqual(sensors[0].id, "hwmon:coretemp:temp1")
        XCTAssertEqual(sensors[0].name, "coretemp temp1")
        XCTAssertEqual(sensors[0].celsius, 45.0, accuracy: 0.0001)
        XCTAssertEqual(sensors[2].celsius, 38.85, accuracy: 0.0001)
    }

    func testPrimaryCPUTemperaturePrefersThePackageSensor() {
        let sensors = [
            ServerStatus.TemperatureSensor(id: "hwmon:nvme:temp1", name: "nvme temp1", celsius: 80),
            ServerStatus.TemperatureSensor(id: "hwmon:acpitz:temp1", name: "acpitz temp1", celsius: 20),
            ServerStatus.TemperatureSensor(id: "hwmon:coretemp:temp1", name: "coretemp temp1", celsius: 45),
        ]
        XCTAssertEqual(ExtendedMetricsParser.primaryCPUTemperature(from: sensors), 45)
        XCTAssertNil(ExtendedMetricsParser.primaryCPUTemperature(from: [
            .init(id: "hwmon:nvme:temp1", name: "nvme temp1", celsius: 80),
        ]))
        XCTAssertNil(ExtendedMetricsParser.primaryCPUTemperature(from: []))
    }

    // MARK: - Frequency

    func testFrequencyFromCpufreqIsAveragedAcrossCPUs() {
        let result = ExtendedMetricsParser.parseCPUFrequency(cpufreq: "cur 3199999\ncur 3000000\nmax 4200000\n", cpuinfo: "")
        XCTAssertEqual(result.currentMHz ?? 0, 3099.9995, accuracy: 0.01)
        XCTAssertEqual(result.maxMHz ?? 0, 4200, accuracy: 0.01)
    }

    func testFrequencyFallsBackToProcCpuinfo() {
        let cpuinfo = """
        processor	: 0
        cpu MHz		: 2399.998
        processor	: 1
        cpu MHz		: 2400.000
        """
        let result = ExtendedMetricsParser.parseCPUFrequency(cpufreq: "", cpuinfo: cpuinfo)
        XCTAssertEqual(result.currentMHz ?? 0, 2399.999, accuracy: 0.01)
        XCTAssertNil(result.maxMHz)
        XCTAssertNil(ExtendedMetricsParser.parseCPUFrequency(cpufreq: "", cpuinfo: "vendor_id : GenuineIntel").currentMHz)
    }

    // MARK: - Online users

    func testWhoParsesNameTerminalHostAndTime() {
        let output = """
        root     pts/0        2026-12-18 09:30 (10.0.0.5)
        alice    tty1         2026-12-17 08:01
        bob      pts/2        2026-12-18 10:00 (2001:db8::1)
        """
        let users = ExtendedMetricsParser.parseWho(output)
        XCTAssertEqual(users.count, 3)
        XCTAssertEqual(users[0].name, "root")
        XCTAssertEqual(users[0].terminal, "pts/0")
        XCTAssertEqual(users[0].host, "10.0.0.5")
        XCTAssertEqual(users[0].since, "2026-12-18 09:30")
        XCTAssertNil(users[1].host)
        XCTAssertEqual(users[2].host, "2001:db8::1")
        XCTAssertTrue(ExtendedMetricsParser.parseWho("").isEmpty)
    }

    // MARK: - Hardware

    func testUnameCpuinfoAndDMIBecomeHardwareInfo() {
        let uname = ExtendedMetricsParser.parseUname("6.8.0-45-generic x86_64")
        XCTAssertEqual(uname.release, "6.8.0-45-generic")
        XCTAssertEqual(uname.machine, "x86_64")

        let cpuinfo = "vendor_id\t: GenuineIntel\nmodel name\t: AMD EPYC 7B13\n"
        XCTAssertEqual(ExtendedMetricsParser.parseCPUModel(cpuinfo), "AMD EPYC 7B13")
        XCTAssertEqual(ExtendedMetricsParser.parseCPUModel("processor\t: 0\nBogoMIPS\t: 50.00"), nil)

        let dmi = "sys_vendor\tDell Inc.\nproduct_name\tPowerEdge R740\nboard_name\t\n"
        let parts = ExtendedMetricsParser.parseDMI(dmi)
        XCTAssertEqual(parts.vendor, "Dell Inc.")
        XCTAssertEqual(parts.product, "PowerEdge R740")
        XCTAssertNil(parts.board)
    }

    // MARK: - GPU temperature

    func testDRMTemperaturesTakeTheWarmestValidReading() {
        let text = "/sys/class/drm/card0/device/hwmon/hwmon1/temp1_input\t42000\n/sys/class/drm/card0/device/hwmon/hwmon2/temp1_input\t39500\n"
        XCTAssertEqual(ExtendedMetricsParser.parseDRMTemperatures(text), 42.0)
        XCTAssertNil(ExtendedMetricsParser.parseDRMTemperatures(""))
        XCTAssertNil(ExtendedMetricsParser.parseDRMTemperatures("garbage\t-999000\n"))
    }

    func testNvidiaSmiTemperatureColumnIsOptional() {
        let withTemperature = """
        GPU-1111, NVIDIA GeForce RTX 4090, 24564, 4096, 20468, 95.02.3C.00.01, 42, 65, 31, 550.54.15, 58
        """
        guard case let .available(info) = ServerStatus.GraphicsInfo.parseCSV(withTemperature) else {
            return XCTFail("expected a GPU")
        }
        XCTAssertEqual(info.units[0].temperature, 58)

        // A 10-field line from an older fixture still parses, without a temperature.
        let withoutTemperature = "GPU-1111, RTX 4090, 24564, 4096, 20468, 95.02, 42, 65, 31, 550.54.15"
        guard case let .available(old) = ServerStatus.GraphicsInfo.parseCSV(withoutTemperature) else {
            return XCTFail("expected a GPU")
        }
        XCTAssertNil(old.units[0].temperature)

        // nvidia-smi prints [N/A] when the card has no temperature sensor.
        let na = "GPU-1111, RTX 4090, 24564, 4096, 20468, 95.02, 42, 65, 31, 550.54.15, [N/A]"
        guard case let .available(unknown) = ServerStatus.GraphicsInfo.parseCSV(na) else {
            return XCTFail("expected a GPU")
        }
        XCTAssertNil(unknown.units[0].temperature)
    }

    // MARK: - SMART

    func testSmartHealthDistinguishesAnswers() {
        let passed = "smart\t/dev/sda\tpassed\tSMART overall-health self-assessment test result: PASSED\n"
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth(passed),
                       .answered([.init(device: "/dev/sda", healthy: true, detail: "SMART overall-health self-assessment test result: PASSED")]))
        let mixed = "smart\t/dev/sda\tpassed\t\nsmart\t/dev/nvme0\tfailed\tSMART overall-health self-assessment test result: FAILED\n"
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth(mixed).disks?.count, 2)
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth(mixed).disks?[1].healthy, false)
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth("smart-missing\n"), .missing)
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth("smart\t/dev/sda\tnoPermission\t\n"), .noPermission)
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth(""), .unknown)
        XCTAssertEqual(ExtendedMetricsParser.parseSmartHealth("something else\n"), .unknown)
    }

    // MARK: - Assemble and script

    func testAssembleCombinesEverySection() {
        let sections = [
            "uname": "5.15.0-91-generic x86_64\n",
            "cpuinfo": "model name\t: Intel(R) Xeon(R) Gold 6338\n",
            "dmi": "sys_vendor\tSuper Micro\ntechnical\tignored\n",
            "thermal": thermalFixture,
            "hwmon": hwmonFixture,
            "cpufreq": "cur 2500000\nmax 3000000\n",
            "who": "alice    tty1         2026-12-17 08:01\n",
            "gputemp": "/sys/class/drm/card0/device/hwmon/hwmon1/temp1_input\t42000\n",
        ]
        let extended = ExtendedMetricsParser.assemble(sections)
        XCTAssertEqual(extended.sensors.count, 6)
        XCTAssertEqual(extended.cpuTemperatureCelsius, 53.0)
        XCTAssertEqual(extended.cpuFrequencyMHz, 2500)
        XCTAssertEqual(extended.cpuFrequencyMaxMHz, 3000)
        XCTAssertEqual(extended.gpuTemperatureCelsius, 42)
        XCTAssertEqual(extended.onlineUsers.count, 1)
        XCTAssertEqual(extended.hardware?.cpuModel, "Intel(R) Xeon(R) Gold 6338")
        XCTAssertEqual(extended.hardware?.kernelRelease, "5.15.0-91-generic")
        XCTAssertEqual(extended.hardware?.architecture, "x86_64")
        XCTAssertEqual(extended.hardware?.vendor, "Super Micro")
    }

    func testAssembleOnAHostThatAnswersNothing() {
        let extended = ExtendedMetricsParser.assemble([:])
        XCTAssertTrue(extended.sensors.isEmpty)
        XCTAssertNil(extended.cpuTemperatureCelsius)
        XCTAssertNil(extended.cpuFrequencyMHz)
        XCTAssertNil(extended.hardware)
    }

    func testExtendedScriptCarriesEverySectionMarker() {
        for section in ["uname", "cpuinfo", "dmi", "thermal", "hwmon", "cpufreq", "who", "gputemp"] {
            XCTAssertTrue(ServerStatus.extendedScript.contains("<<<TAMIO-SECTION:\(section)>>>"), "missing \(section)")
        }
        XCTAssertTrue(ServerStatus.extendedScript.contains("thermal_zone"))
        XCTAssertTrue(ServerStatus.extendedScript.contains("scaling_cur_freq"))
        XCTAssertTrue(ServerStatus.extendedScript.contains("who 2>/dev/null"))
        XCTAssertTrue(ServerStatus.smartScript.contains("smart-missing"))
        XCTAssertTrue(ServerStatus.smartScript.contains("smartctl -H"))
        // The GPU query now asks for the temperature column.
        XCTAssertTrue(ServerStatus.graphicsScript.contains("temperature.gpu"))
    }
}

private extension ServerStatus.SmartHealth {
    var disks: [ServerStatus.SmartDisk]? {
        if case let .answered(list) = self { return list }
        return nil
    }
}
