//
//  FileTransferContext+Preview.swift
//  TamioModule
//
//  Downloads a remote file into a scratch folder for an in-app preview
//  (images, PDF, audio, video, Markdown) and hands back the local URL.
//

import Foundation
import NSRemoteShell

public extension FileTransferContext {
    /// Downloads `remotePath` into a new temporary folder and returns the
    /// local file URL. Throws a `RemoteTextFileError.transfer` on failure.
    @MainActor
    func downloadForPreview(at remotePath: String) async throws -> URL {
        if let connectError = await ensureConnected() {
            throw RemoteTextFileError.transfer(connectError)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TamioPreview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = (remotePath as NSString).lastPathComponent
        let local = folder.appendingPathComponent(name.isEmpty ? "preview" : name)
        nonisolated(unsafe) let shell = shell
        let ok: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let completed = shell.requestDownload(fromFileAndWait: remotePath, toLocalPath: local.path) { _, _, _ in
                } withContinuationHandler: {
                    true
                }
                continuation.resume(returning: completed)
            }
        }
        guard ok else {
            try? FileManager.default.removeItem(at: folder)
            throw RemoteTextFileError.transfer(shell.getLastFileTransferError() ?? String(localized: "Couldn't read \(remotePath)."))
        }
        return local
    }

    /// Removes the scratch folder `downloadForPreview` created for `url`.
    /// Only folders named `TamioPreview-…` are touched, so a wrong URL can
    /// never take anything else with it.
    nonisolated static func cleanupPreview(at url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("TamioPreview-") else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
