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
        phase = .loading
        do {
            let url = try await context.downloadForPreview(at: entry.path)
            phase = .loaded(url)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

private struct RemoteImagePreview: View {
    let url: URL

    var body: some View {
        if let image = UIImage(contentsOfFile: url.path) {
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
            .background(Color.black)
        } else {
            EmptyStateView("Can't decode this image", systemImage: "photo", message: nil)
        }
    }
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

    var body: some View {
        VideoPlayer(player: AVPlayer(url: url))
            .background(Color.black)
            .ignoresSafeArea(edges: .bottom)
    }
}

private struct RemoteMarkdownPreview: View {
    let url: URL

    var body: some View {
        ScrollView {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                if let attributed = try? AttributedString(markdown: text, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                    Text(attributed)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RX.Space.s4)
                } else {
                    Text(text)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RX.Space.s4)
                }
            } else {
                Text("Couldn't read the Markdown file.")
                    .foregroundStyle(.secondary)
                    .padding(RX.Space.s4)
            }
        }
    }
}
