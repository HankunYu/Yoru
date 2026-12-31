import SwiftUI

/// Where to go: the files of the folder being played through, and the chapters of the
/// current file. Tapping a row jumps there; the panel stays open.
struct ContentsPanel: View {
    let model: PlayerModel
    @State private var page: Page

    private enum Page {
        case playlist
        case chapters
    }

    init(model: PlayerModel) {
        self.model = model
        _page = State(initialValue: Self.firstPage(of: model) ?? .playlist)
    }

    /// The chapters, where only they have something to show.
    private static func firstPage(of model: PlayerModel) -> Page? {
        model.playlist.isEmpty && !model.chapters.isEmpty ? .chapters : nil
    }

    var body: some View {
        SidePanelHeader(
            model: model,
            pages: [(Page.playlist, "Playlist"), (Page.chapters, "Chapters")],
            selection: $page
        )
        .onAppear {
            // Again where the panel is kept while it is closed, and the file changed.
            if let first = Self.firstPage(of: model) { page = first }
        }
        switch page {
        case .playlist:
            list(
                rows: model.playlist.map { Entry(id: $0.id, title: $0.title, detail: nil) },
                current: model.playlistIndex,
                empty: "This file was opened on its own."
            ) { id in
                if let entry = model.playlist.first(where: { $0.id == id }) {
                    model.selectPlaylistEntry(entry)
                }
            }
        case .chapters:
            list(
                rows: model.chapters.map { Entry(id: $0.id, title: $0.title, detail: PlayerModel.format(time: $0.time)) },
                current: model.currentChapter,
                empty: "This file has no chapters."
            ) { id in
                if let chapter = model.chapters.first(where: { $0.id == id }) {
                    model.seek(to: chapter)
                }
            }
        }
    }

    private struct Entry: Identifiable {
        let id: Int
        let title: String
        let detail: String?
    }

    @ViewBuilder
    private func list(
        rows: [Entry], current: Int?, empty: LocalizedStringKey, select: @escaping (Int) -> Void
    ) -> some View {
        if rows.isEmpty {
            Text(empty)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
        } else {
            ScrollViewReader { proxy in
                #if os(visionOS)
                // The system's list, with its rows and its light on them.
                List(rows) { row in
                    Button {
                        select(row.id)
                    } label: {
                        ContentsRow(title: row.title, detail: row.detail, isCurrent: row.id == current)
                    }
                    .listRowBackground(row.id == current ? Rectangle().fill(.white.opacity(0.14)) : nil)
                    .id(row.id)
                }
                .sidePanelScrollFade()
                .onAppear {
                    if let current {
                        proxy.scrollTo(current, anchor: .center)
                    }
                }
                #else
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(rows) { row in
                            Button {
                                select(row.id)
                            } label: {
                                ContentsRow(title: row.title, detail: row.detail, isCurrent: row.id == current)
                            }
                            .buttonStyle(.plain)
                            .id(row.id)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 20)
                }
                .sidePanelScrollFade()
                .onAppear {
                    if let current {
                        proxy.scrollTo(current, anchor: .center)
                    }
                }
                #endif
            }
        }
    }
}

private struct ContentsRow: View {
    let title: String
    let detail: String?
    let isCurrent: Bool

    var body: some View {
        #if os(visionOS)
        HStack(spacing: 14) {
            // Told by its mark and its weight, not by color alone.
            Image(systemName: "play.fill")
                .font(.footnote)
                .opacity(isCurrent ? 1 : 0)
                .frame(width: 16)
            Text(title)
                .fontWeight(isCurrent ? .bold : .regular)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        #else
        HStack(spacing: 10) {
            Image(systemName: "play.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.accent)
                .opacity(isCurrent ? 1 : 0)
                .frame(width: 14)
            Text(title)
                .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? Theme.accent : .white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .background(.white.opacity(isCurrent ? 0.12 : 0), in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        #endif
    }
}
