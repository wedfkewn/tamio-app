//
//  Phase4FileToolsTests.swift
//  TamioModuleTests
//
//  Phase 4 SFTP: search filters, remote favorites, permission / owner
//  validation, archive command building, preview kinds, upload resume and
//  the find/replace helper.
//

@testable import TamioModule
import XCTest

final class Phase4FileToolsTests: XCTestCase {
    // MARK: Search

    func testSearchMatchesSubstringAndWildcards() {
        XCTAssertTrue(RemoteFileSearch.matches(name: "Report.PDF", query: "rep"))
        XCTAssertTrue(RemoteFileSearch.matches(name: "notes.txt", query: "*.txt"))
        XCTAssertTrue(RemoteFileSearch.matches(name: "notes.txt", query: "note?.*"))
        XCTAssertFalse(RemoteFileSearch.matches(name: "notes.txt", query: "*.md"))
        XCTAssertTrue(RemoteFileSearch.matches(name: "anything", query: "  "))
        XCTAssertTrue(RemoteFileSearch.wildcardMatch(Array("abc"), Array("*")))
        XCTAssertTrue(RemoteFileSearch.wildcardMatch(Array("a"), Array("a*")))
        XCTAssertFalse(RemoteFileSearch.wildcardMatch(Array("a"), Array("a?b")))
    }

    func testFindCommandQuotesRootAndStripsGlobCharacters() {
        let command = RemoteFileSearch.findCommand(root: "/srv/my app", query: "it's *[x]*", maxDepth: 99)
        XCTAssertNotNil(command)
        XCTAssertTrue(command!.hasPrefix("find '/srv/my app' -maxdepth 8 -iname "))
        XCTAssertTrue(command!.contains("it'\\''s"))
        XCTAssertFalse(command!.contains("["))
        XCTAssertNil(RemoteFileSearch.findCommand(root: "/", query: "   "))
        XCTAssertNil(RemoteFileSearch.findCommand(root: "/", query: "*?[]"))
    }

    func testFindOutputParsesDeduplicatesAndKeepsOrder() {
        let hits = RemoteFileSearch.parseFindOutput("/a/b.txt\n\n/a/c.txt\nnot-a-path\n/a/b.txt\n")
        XCTAssertEqual(hits, ["/a/b.txt", "/a/c.txt"])
        XCTAssertEqual(RemoteFileSearch.parent(of: "/a/b/c.txt"), "/a/b")
        XCTAssertEqual(RemoteFileSearch.parent(of: "/x"), "/")
    }

    // MARK: Favorites

    func testFavoritesPersistPerServerAndDeduplicate() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-favorites-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = RemoteFavoritesStore(file: file)
        let first = UUID()
        let second = UUID()

        XCTAssertNotNil(store.add(path: "/srv/app/", for: first))
        XCTAssertEqual(store.favorites(for: first).first?.path, "/srv/app")
        XCTAssertEqual(store.favorites(for: first).first?.label, "app")
        store.add(path: "/srv/app", label: "App folder", for: first)
        XCTAssertEqual(store.favorites(for: first).count, 1)
        XCTAssertEqual(store.favorites(for: first).first?.label, "App folder")
        XCTAssertTrue(store.favorites(for: second).isEmpty)
        XCTAssertTrue(store.isFavorite(path: "/srv/app/", for: first))

        // A second store reads the file back.
        let reloaded = RemoteFavoritesStore(file: file)
        XCTAssertEqual(reloaded.favorites(for: first).count, 1)
        XCTAssertEqual(reloaded.favorites(for: first).first?.label, "App folder")

        // toggle returns whether the path is a bookmark afterwards.
        XCTAssertFalse(store.toggle(path: "/srv/app", for: first))
        XCTAssertFalse(store.isFavorite(path: "/srv/app", for: first))
        XCTAssertTrue(store.toggle(path: "/srv/app", for: first))
        XCTAssertTrue(store.isFavorite(path: "/srv/app", for: first))
        XCTAssertNil(store.add(path: "relative/path", for: first))
    }

    // MARK: Permissions

    func testPermissionParsingAndToggles() {
        XCTAssertEqual(RemoteFilePermissions.parse("644"), 0o644)
        XCTAssertEqual(RemoteFilePermissions.parse("0644"), 0o644)
        XCTAssertEqual(RemoteFilePermissions.parse("0o755"), 0o755)
        XCTAssertEqual(RemoteFilePermissions.parse("7777"), 0o7777)
        XCTAssertNil(RemoteFilePermissions.parse("888"))
        XCTAssertNil(RemoteFilePermissions.parse(""))
        XCTAssertNil(RemoteFilePermissions.parse("10000"))
        XCTAssertEqual(RemoteFilePermissions.octal(0o644), "0644")
        XCTAssertEqual(RemoteFilePermissions.symbolic(0o644), "rw-r--r--")
        XCTAssertEqual(RemoteFilePermissions.symbolic(0o755), "rwxr-xr-x")

        var mode: UInt16 = 0o644
        mode = RemoteFilePermissions.set(mode, bit: .ownerExecute, on: true)
        mode = RemoteFilePermissions.set(mode, bit: .otherWrite, on: true)
        XCTAssertEqual(RemoteFilePermissions.octal(mode), "0746")
        mode = RemoteFilePermissions.set(mode, bit: .ownerWrite, on: false)
        XCTAssertFalse(RemoteFilePermissions.contains(mode, .ownerWrite))
    }

    func testSymbolicParseAndValidation() {
        XCTAssertEqual(RemoteFilePermissions.parseSymbolic("drwxr-xr-x"), 0o755)
        XCTAssertEqual(RemoteFilePermissions.parseSymbolic("-rw-r--r--"), 0o644)
        XCTAssertNil(RemoteFilePermissions.parseSymbolic("rwx"))
    }

    func testChmodChownCommandsValidateInput() {
        XCTAssertEqual(RemoteFileAttributeCommands.chmod(path: "/tmp/a b.txt", mode: 0o644), "chmod 0644 -- '/tmp/a b.txt'")
        XCTAssertNil(RemoteFileAttributeCommands.chmod(path: "/tmp/x", mode: 0o10000))
        XCTAssertEqual(RemoteFileAttributeCommands.chown(path: "/tmp/it's", owner: "alice", group: "staff"), "chown -- 'alice:staff' '/tmp/it'\\''s'")
        XCTAssertNil(RemoteFileAttributeCommands.chown(path: "/tmp/x", owner: "-evil", group: nil))
        XCTAssertNil(RemoteFileAttributeCommands.chown(path: "/tmp/x", owner: "alice", group: "bad group"))
        XCTAssertTrue(RemoteFileAttributeCommands.isValidAccount("www-data"))
        XCTAssertTrue(RemoteFileAttributeCommands.isValidAccount("1000"))
        XCTAssertFalse(RemoteFileAttributeCommands.isValidAccount(""))
        XCTAssertEqual(RemoteFileAttributeCommands.backup(path: "/a/b.txt"), "cp -p -- '/a/b.txt' '/a/b.txt.bak'")
    }

    // MARK: Archives and preview kinds

    func testArchiveDetectionCoversTheSupportedFormats() {
        XCTAssertEqual(RemoteArchiveFormat.detect("site.zip"), .zip)
        XCTAssertEqual(RemoteArchiveFormat.detect("logs.tar.gz"), .tarGz)
        XCTAssertEqual(RemoteArchiveFormat.detect("logs.tgz"), .tarGz)
        XCTAssertEqual(RemoteArchiveFormat.detect("logs.tar.bz2"), .tarBz2)
        XCTAssertEqual(RemoteArchiveFormat.detect("logs.tar.xz"), .tarXz)
        XCTAssertNil(RemoteArchiveFormat.detect("notes.txt"))
        XCTAssertEqual(RemoteArchiveCommands.defaultArchiveName(for: ["docs"], format: .tarGz), "docs.tar.gz")
        XCTAssertEqual(RemoteArchiveCommands.defaultArchiveName(for: ["a", "b"], format: .zip), "archive.zip")
        XCTAssertEqual(RemoteArchiveCommands.defaultArchiveName(for: ["old.zip"], format: .tarGz), "old.tar.gz")
    }

    func testCompressQuotesNamesAndRejectsTraversal() {
        let zip = RemoteArchiveCommands.compress(directory: "/srv/data", names: ["a b.txt", "it's"], archiveName: "out.zip", format: .zip)
        XCTAssertEqual(zip, "cd '/srv/data' && zip -r -q 'out.zip' -- 'a b.txt' 'it'\\''s'")
        XCTAssertNil(RemoteArchiveCommands.compress(directory: "/srv/data", names: ["../etc/passwd"], archiveName: "out.zip", format: .zip))
        XCTAssertNil(RemoteArchiveCommands.compress(directory: "/srv/data", names: ["ok"], archiveName: "a/b.zip", format: .zip))
        XCTAssertNil(RemoteArchiveCommands.compress(directory: "/srv/data", names: [], archiveName: "out.zip", format: .zip))
        let tar = RemoteArchiveCommands.compress(directory: "/srv/data", names: ["docs"], archiveName: "out.tar.gz", format: .tarGz)
        XCTAssertEqual(tar, "tar -czf '/srv/data/out.tar.gz' -C '/srv/data' -- 'docs'")
    }

    func testExtractCommandsKeepExistingFilesUnlessOverwriting() {
        XCTAssertEqual(RemoteArchiveCommands.extract(archivePath: "/srv/a.zip", into: "/srv", format: .zip), "unzip -n '/srv/a.zip' -d '/srv'")
        XCTAssertEqual(RemoteArchiveCommands.extract(archivePath: "/srv/a.zip", into: "/srv", format: .zip, overwrite: true), "unzip -o '/srv/a.zip' -d '/srv'")
        XCTAssertEqual(RemoteArchiveCommands.extract(archivePath: "/srv/a.tar.gz", into: "/srv/out", format: .tarGz), "tar -xzkf '/srv/a.tar.gz' -C '/srv/out'")
        XCTAssertEqual(RemoteArchiveCommands.extract(archivePath: "/srv/a.tar.xz", into: "/srv", format: .tarXz, overwrite: true), "tar -xJf '/srv/a.tar.xz' -C '/srv'")
    }

    func testPreviewKindByExtension() {
        XCTAssertEqual(RemotePreviewKind.detect(name: "photo.JPG"), .image)
        XCTAssertEqual(RemotePreviewKind.detect(name: "doc.pdf"), .pdf)
        XCTAssertEqual(RemotePreviewKind.detect(name: "clip.mp4"), .video)
        XCTAssertEqual(RemotePreviewKind.detect(name: "voice.m4a"), .audio)
        XCTAssertEqual(RemotePreviewKind.detect(name: "README.md"), .markdown)
        XCTAssertEqual(RemotePreviewKind.detect(name: "main.swift"), .text)
        XCTAssertEqual(RemotePreviewKind.detect(name: "blob.bin"), .unsupported)
        XCTAssertTrue(RemotePreviewKind.detect(name: "README.md").isPreviewable)
        XCTAssertFalse(RemotePreviewKind.detect(name: "main.swift").isPreviewable)
    }

    // MARK: Command exit marker

    func testExitMarkerParsesOutputAndStatus() {
        let parsed = RemoteCommandExit.parse("hello\nworld\n__TAMIO_EXIT__0\n")
        XCTAssertEqual(parsed.output, "hello\nworld")
        XCTAssertEqual(parsed.exitCode, 0)
        XCTAssertTrue(parsed.succeeded)
        let failed = RemoteCommandExit.parse("rm: no such file\n__TAMIO_EXIT__2\n")
        XCTAssertEqual(failed.exitCode, 2)
        XCTAssertFalse(failed.succeeded)
        XCTAssertNil(RemoteCommandExit.parse("no marker here").exitCode)
        XCTAssertTrue(RemoteCommandExit.wrap("ls /tmp").contains(RemoteCommandExit.marker))
    }

    // MARK: Upload resume

    private func record(size: Int64 = 100, mtime: TimeInterval = 5) -> UploadResumeRecord {
        UploadResumeRecord(
            machineID: UUID(), localPath: "/local/big.bin", localSize: size, localModificationTime: mtime,
            remoteDirectory: "/srv", remoteName: "big.bin", partName: UploadResume.partName(for: "big.bin")
        )
    }

    func testUploadResumeDecision() {
        let rec = record()
        XCTAssertEqual(UploadResume.decide(record: rec, localSize: 100, localModificationTime: 5, remotePartSize: 40), .resume(offset: 40))
        XCTAssertEqual(UploadResume.decide(record: rec, localSize: 100, localModificationTime: 5, remotePartSize: 100), .resume(offset: 100))
        // No part yet, no record, or a changed local file all start over.
        XCTAssertEqual(UploadResume.decide(record: rec, localSize: 100, localModificationTime: 5, remotePartSize: nil), .fresh)
        XCTAssertEqual(UploadResume.decide(record: nil, localSize: 100, localModificationTime: 5, remotePartSize: 40), .fresh)
        XCTAssertEqual(UploadResume.decide(record: rec, localSize: 100, localModificationTime: 6, remotePartSize: 40), .fresh)
        XCTAssertEqual(UploadResume.decide(record: rec, localSize: 100, localModificationTime: 5, remotePartSize: 200), .fresh)
        XCTAssertEqual(UploadResume.decide(record: rec, localSize: 0, localModificationTime: 5, remotePartSize: 0), .fresh)
    }

    func testResumedUploadProgressStartsAtOffsetAndReachesTotal() {
        // A resumed upload reports the remainder from 0; the bar must start at
        // the bytes already on the server instead and end at the full size.
        XCTAssertEqual(UploadResume.resumedProgress(offset: 40, total: 100, completed: 0), 40)
        XCTAssertEqual(UploadResume.resumedProgress(offset: 40, total: 100, completed: 30), 70)
        XCTAssertEqual(UploadResume.resumedProgress(offset: 40, total: 100, completed: 60), 100)
        XCTAssertEqual(UploadResume.resumedProgress(offset: 40, total: 100, completed: 999), 100)
        XCTAssertEqual(UploadResume.resumedProgress(offset: -1, total: 100, completed: 10), 10)
        XCTAssertEqual(UploadResume.resumedProgress(offset: 10, total: 0, completed: 10), 0)
    }

    func testUploadResumeRemainderCopiesFromOffset() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-resume-\(UUID().uuidString).bin")
        let data = Data((0 ..< 200).map { UInt8($0 % 251) })
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let rest = UploadResume.makeRemainder(of: url.path, from: 120)
        XCTAssertNotNil(rest)
        defer { if let rest { try? FileManager.default.removeItem(at: rest) } }
        XCTAssertEqual(try Data(contentsOf: rest!), data.subdata(in: 120 ..< 200))
    }

    func testUploadResumeStoreRoundTripAndPrune() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-resume-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = UploadResumeStore(file: file)
        let rec = record()
        store.save(rec)
        XCTAssertEqual(store.record(machineID: rec.machineID, localPath: rec.localPath, remoteDirectory: rec.remoteDirectory, remoteName: rec.remoteName), rec)

        let reloaded = UploadResumeStore(file: file)
        XCTAssertEqual(reloaded.allRecords().count, 1)
        XCTAssertEqual(reloaded.allRecords().first, rec)

        reloaded.remove(machineID: rec.machineID, localPath: rec.localPath, remoteDirectory: rec.remoteDirectory, remoteName: rec.remoteName)
        XCTAssertTrue(UploadResumeStore(file: file).allRecords().isEmpty)

        var old = record()
        old.updatedAt = Date(timeIntervalSinceNow: -8 * 86400)
        reloaded.save(old)
        reloaded.prune()
        XCTAssertTrue(reloaded.allRecords().isEmpty)
    }

    // MARK: Find & replace

    func testFindReplaceCountsAndReplacesLiterally() {
        XCTAssertEqual(TextFindReplace.count(of: "cat", in: "cat dog CAT catalog"), 3)
        let result = TextFindReplace.replaceAll(in: "cat dog CAT", find: "cat", with: "fox")
        XCTAssertEqual(result.text, "fox dog fox")
        XCTAssertEqual(result.count, 2)
        let sensitive = TextFindReplace.replaceAll(in: "Cat cat", find: "cat", with: "x", caseSensitive: true)
        XCTAssertEqual(sensitive.text, "Cat x")
        XCTAssertEqual(sensitive.count, 1)
        let regexLike = TextFindReplace.replaceAll(in: "a.b a.b", find: "a.b", with: "$1")
        XCTAssertEqual(regexLike.text, "$1 $1")
        XCTAssertEqual(TextFindReplace.replaceAll(in: "abc", find: "", with: "x").count, 0)
    }
}
