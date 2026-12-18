//
//  RemoteArchive.swift
//  TamioModule
//
//  Compress and extract archives with the tools a Linux or macOS server
//  already has: zip / unzip, and tar with gzip, bzip2 or xz. Names are
//  validated (no path separators) and quoted before they reach the shell.
//

import Foundation

public enum RemoteArchiveFormat: String, CaseIterable, Sendable {
    case zip
    case tarGz = "tar.gz"
    case tarBz2 = "tar.bz2"
    case tarXz = "tar.xz"

    /// The format of a file name, if it is one this module reads.
    public static func detect(_ name: String) -> RemoteArchiveFormat? {
        let lower = name.lowercased()
        if lower.hasSuffix(".zip") { return .zip }
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") { return .tarGz }
        if lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tbz2") { return .tarBz2 }
        if lower.hasSuffix(".tar.xz") || lower.hasSuffix(".txz") { return .tarXz }
        return nil
    }

    public var fileExtension: String { "." + rawValue }
    public var displayName: String { rawValue }
}

public enum RemoteArchiveCommands {
    /// A single path component: no slash, no newline, not "." or "..".
    public static func validatedName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 255, trimmed != ".", trimmed != ".." else { return nil }
        guard !trimmed.contains("/"), !trimmed.contains("\0"), !trimmed.contains("\n"), !trimmed.contains("\r") else { return nil }
        return trimmed
    }

    /// Compresses `names` (already inside `directory`) into `archiveName`
    /// beside them. nil when a name or the archive name is not a plain file
    /// name.
    public static func compress(directory: String, names: [String], archiveName: String, format: RemoteArchiveFormat) -> String? {
        guard !names.isEmpty, names.count <= 200 else { return nil }
        let clean = names.compactMap(validatedName)
        guard clean.count == names.count, let archive = validatedName(archiveName) else { return nil }
        let dir = ShellQuote.single(directory)
        let args = clean.map(ShellQuote.single).joined(separator: " ")
        switch format {
        case .zip:
            return "cd \(dir) && zip -r -q \(ShellQuote.single(archive)) -- \(args)"
        case .tarGz, .tarBz2, .tarXz:
            let archivePath = (directory as NSString).appendingPathComponent(archive)
            return "tar -c\(tarFlag(format))f \(ShellQuote.single(archivePath)) -C \(dir) -- \(args)"
        }
    }

    /// Extracts an archive into `directory`. Existing files are kept unless
    /// `overwrite` is true.
    public static func extract(archivePath: String, into directory: String, format: RemoteArchiveFormat, overwrite: Bool = false) -> String? {
        guard !archivePath.isEmpty, !archivePath.contains("\n") else { return nil }
        switch format {
        case .zip:
            return "unzip \(overwrite ? "-o" : "-n") \(ShellQuote.single(archivePath)) -d \(ShellQuote.single(directory))"
        case .tarGz, .tarBz2, .tarXz:
            let flag = tarFlag(format)
            return "tar -x\(flag)\(overwrite ? "" : "k")f \(ShellQuote.single(archivePath)) -C \(ShellQuote.single(directory))"
        }
    }

    /// "docs.tar.gz" for a single name, "archive.tar.gz" for several.
    public static func defaultArchiveName(for names: [String], format: RemoteArchiveFormat) -> String {
        guard let first = names.first, names.count == 1, let clean = validatedName(first) else {
            return "archive" + format.fileExtension
        }
        let lower = clean.lowercased()
        for suffix in [".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".txz", ".zip"] where lower.hasSuffix(suffix) {
            return (clean as NSString).deletingPathExtension + format.fileExtension
        }
        return clean + format.fileExtension
    }

    private static func tarFlag(_ format: RemoteArchiveFormat) -> String {
        switch format {
        case .tarGz: return "z"
        case .tarBz2: return "j"
        case .tarXz: return "J"
        case .zip: return ""
        }
    }
}

public enum RemotePreviewKind: String, Sendable {
    case image
    case pdf
    case audio
    case video
    case markdown
    case text
    case unsupported

    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif"]
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "aiff", "aif", "opus", "ogg"]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let textExtensions: Set<String> = [
        "txt", "text", "log", "json", "jsonl", "yml", "yaml", "xml", "csv", "tsv", "ini", "conf", "cfg", "toml", "env",
        "swift", "py", "js", "jsx", "ts", "tsx", "sh", "bash", "zsh", "c", "h", "cpp", "hpp", "cs", "java", "kt", "go",
        "rs", "rb", "php", "pl", "lua", "sql", "html", "htm", "css", "scss", "less", "vue", "svelte", "dockerfile",
        "makefile", "gitignore", "properties", "service", "timer", "rules", "list", "lock",
    ]

    public static func detect(name: String) -> RemotePreviewKind {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        if ext.isEmpty {
            if lower == "dockerfile" || lower == "makefile" { return .text }
            return .unsupported
        }
        if imageExtensions.contains(ext) { return .image }
        if ext == "pdf" { return .pdf }
        if audioExtensions.contains(ext) { return .audio }
        if videoExtensions.contains(ext) { return .video }
        if markdownExtensions.contains(ext) { return .markdown }
        if textExtensions.contains(ext) { return .text }
        return .unsupported
    }

    /// Whether the in-app preview can show this file (text goes to the editor).
    public var isPreviewable: Bool { self != .unsupported && self != .text }
}
