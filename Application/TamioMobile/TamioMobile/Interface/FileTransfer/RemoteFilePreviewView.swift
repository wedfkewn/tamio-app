//
//  RemoteFilePreviewView.swift
//  TamioMobile
//
//  In-app preview of a remote file: images, PDF (PDFKit), audio and video
//  (AVKit) and Markdown rendered natively. The file is downloaded to a
//  scratch folder first, so the preview never works on a stale copy.
//

import AVKit
import PDFKit
import SwiftUI
import TamioModule
import UIKit

struct RemoteFilePreviewView: View {
    @ObservedObject var context: FileTransferContext
    let entry: FileEntry

    @Environment(\.dismiss) private var dismiss

    private enum Phase {
        case loading
        case loaded(URL)
        case failed(String)
    }

    @State private var phase = Phase.loading

    private var kind: RemotePreviewKind { RemotePreviewKind.detect(name: entry.name) }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .loading:
                    ProgressView("Loading \(entry.name)…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case let .failed(message):
                    EmptyStateView(
                        "Can't preview \(entry.name)",
                        systemImage: "exclamationmark.triangle",
                        message: message,
                        actionTitle: "Try Again"
                    ) {
                        Task { await load() }
                    }
                    .padding(RX.Space.s4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case let .loaded(url):
                    preview(url)
                }
            }
            .background(RXBackdrop().ignoresSafeArea())
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
        .onDisappear { discardLoadedPreview() }
    }

    @ViewBuilder private func preview(_ url: URL) -> some View {
        switch kind {
        case .image:
            RemoteImagePreview(url: url)
        case .pdf:
            RemotePDFPreview(url: url)
        case .audio, .video:
            RemoteVideoPreview(url: url)
        case .markdown:
            RemoteMarkdownPreview(url: url)
        default:
            EmptyStateView("No preview", systemImage: "doc", message: "This file type opens in the editor instead.")
        }
    }

    private func load() async {
        discardLoadedPreview()
        phase = .loading
        do {
            let url = try await context.downloadForPreview(at: entry.path)
            phase = .loaded(url)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// The preview owns the scratch folder `downloadForPreview` made: remove
    /// it when the sheet closes (or the preview is reloaded) so previews do
    /// not pile up in tmp.
    private func discardLoadedPreview() {
        if case let .loaded(url) = phase {
            FileTransferContext.cleanupPreview(at: url)
            phase = .loading
        }
    }
}

private struct RemoteImagePreview: View {
    let url: URL
    @State private var image: DecodedPreviewImage?
    @State private var finishedLoading = false

    var body: some View {
        Group {
            if let image = image?.image {
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                }
                .background(Color.black)
            } else if finishedLoading {
                EmptyStateView("Can't decode this image", systemImage: "photo", message: nil)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            let path = url.path
            image = await Task.detached(priority: .userInitiated) {
                DecodedPreviewImage(image: UIImage(contentsOfFile: path))
            }.value
            finishedLoading = true
        }
    }
}

/// Carries a decoded UIKit image across the detached task boundary.
private struct DecodedPreviewImage: @unchecked Sendable {
    let image: UIImage?
}

private struct RemotePDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context _: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .secondarySystemBackground
        return view
    }

    func updateUIView(_ view: PDFView, context _: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}

private struct RemoteVideoPreview: View {
    let url: URL
    @State private var player: AVPlayer

    init(url: URL) {
        self.url = url
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VideoPlayer(player: player)
            .background(Color.black)
            .ignoresSafeArea(edges: .bottom)
            .onDisappear { player.pause() }
    }
}

private struct RemoteMarkdownPreview: View {
    let url: URL
    @State private var text: String?
    @State private var attributed: AttributedString?
    @State private var finishedLoading = false

    var body: some View {
        ScrollView {
            if let attributed {
                Text(attributed)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RX.Space.s4)
            } else if let text {
                Text(text)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RX.Space.s4)
            } else if finishedLoading {
                Text("Couldn't read the Markdown file.")
                    .foregroundStyle(.secondary)
                    .padding(RX.Space.s4)
            } else {
                ProgressView()
                    .padding(RX.Space.s4)
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) { () -> MarkdownPreviewContent in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    return MarkdownPreviewContent(text: nil, attributed: nil)
                }
                let attributed = try? AttributedString(
                    markdown: text,
                    options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                )
                return MarkdownPreviewContent(text: text, attributed: attributed)
            }.value
            text = loaded.text
            attributed = loaded.attributed
            finishedLoading = true
        }
    }
}

private struct MarkdownPreviewContent: Sendable {
    let text: String?
    let attributed: AttributedString?
}
