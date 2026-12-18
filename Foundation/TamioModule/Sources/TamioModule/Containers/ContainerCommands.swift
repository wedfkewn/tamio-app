//
//  ContainerCommands.swift
//  TamioModule
//
//  The commands the container views run over the existing SSH channel.
//  Docker and Podman share the same CLI surface for everything used here.
//  Container references (names / IDs) are checked against the alphabet they
//  may use and quoted, so a name can never become a shell word or an option.
//  `LC_ALL=C` keeps numbers and dates in the C locale for the parsers.
//

import Foundation

public enum ContainerCommands {
    /// Prints `docker<TAB>Docker version …` when docker exists, likewise for
    /// podman, `container-missing` when neither does. Docker wins when both
    /// are installed (it is the default the user's compose files expect).
    public static let detect =
        "if command -v docker >/dev/null 2>&1; then printf 'docker\t%s\n' \"$(LC_ALL=C docker --version 2>&1 | head -n 1)\"; "
        + "elif command -v podman >/dev/null 2>&1; then printf 'podman\t%s\n' \"$(LC_ALL=C podman --version 2>&1 | head -n 1)\"; "
        + "else echo container-missing; fi"

    private static let listFormat = "{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}\t{{.Ports}}"
    private static let statsFormat = "{{.ID}}\t{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}\t{{.BlockIO}}"
    private static let imagesFormat = "{{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.Size}}\t{{.CreatedSince}}"
    private static let networksFormat = "{{.ID}}\t{{.Name}}\t{{.Driver}}\t{{.Scope}}"
    private static let volumesFormat = "{{.Name}}\t{{.Driver}}"

    /// Container names and IDs: letters, digits and `_ . -`, starting with a
    /// letter or digit. Anything else is refused rather than quoted.
    public static func isValidReference(_ reference: String) -> Bool {
        guard !reference.isEmpty, reference.count <= 128 else { return false }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        guard let first = reference.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        return reference.allSatisfy { allowed.contains($0) }
    }

    private static func ref(_ container: String) -> String? {
        guard isValidReference(container) else { return nil }
        return ShellQuote.single(container)
    }

    public static func list(_ engine: ContainerEngineKind) -> String {
        "LC_ALL=C \(engine.rawValue) ps -a --format '\(listFormat)' 2>&1"
    }

    public static func stats(_ engine: ContainerEngineKind) -> String {
        "LC_ALL=C \(engine.rawValue) stats --no-stream --format '\(statsFormat)' 2>&1"
    }

    public static func start(_ engine: ContainerEngineKind, container: String) -> String? {
        guard let container = ref(container) else { return nil }
        return "\(engine.rawValue) start \(container) 2>&1"
    }

    public static func stop(_ engine: ContainerEngineKind, container: String) -> String? {
        guard let container = ref(container) else { return nil }
        return "\(engine.rawValue) stop \(container) 2>&1"
    }

    public static func restart(_ engine: ContainerEngineKind, container: String) -> String? {
        guard let container = ref(container) else { return nil }
        return "\(engine.rawValue) restart \(container) 2>&1"
    }

    /// Removing a running container needs `force` (the caller asks first).
    public static func remove(_ engine: ContainerEngineKind, container: String, force: Bool = false) -> String? {
        guard let container = ref(container) else { return nil }
        return "\(engine.rawValue) rm \(force ? "-f " : "")\(container) 2>&1"
    }

    public static func logs(_ engine: ContainerEngineKind, container: String, lines: Int = 200, timestamps: Bool = false) -> String? {
        guard let container = ref(container) else { return nil }
        let count = min(max(1, lines), 5000)
        return "\(engine.rawValue) logs --tail \(count) \(timestamps ? "--timestamps " : "")\(container) 2>&1"
    }

    public static func inspect(_ engine: ContainerEngineKind, container: String) -> String? {
        guard let container = ref(container) else { return nil }
        return "\(engine.rawValue) inspect \(container) 2>&1"
    }

    public static func images(_ engine: ContainerEngineKind) -> String {
        "LC_ALL=C \(engine.rawValue) images --format '\(imagesFormat)' 2>&1"
    }

    public static func networks(_ engine: ContainerEngineKind) -> String {
        "LC_ALL=C \(engine.rawValue) network ls --format '\(networksFormat)' 2>&1"
    }

    public static func volumes(_ engine: ContainerEngineKind) -> String {
        "LC_ALL=C \(engine.rawValue) volume ls --format '\(volumesFormat)' 2>&1"
    }

    /// Compose projects as JSON (docker compose ≥ 2.21 and podman compose;
    /// an older CLI prints an error, which the parser turns into no rows).
    public static func composeProjects(_ engine: ContainerEngineKind) -> String {
        "\(engine.rawValue) compose ls -a --format json 2>/dev/null"
    }
}
