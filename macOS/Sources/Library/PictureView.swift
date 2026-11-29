import AppKit
import RiverCore
import RiverKit
import SwiftUI

struct PictureView: View {
    private static let shownLines = 8

    let library: Library
    let entry: LibraryEntry
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let turn: (Item.Kind) -> Void
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var image: CGImage?
    @State private var captured = ""
    @State private var isActualSize = false
    @State private var showsCaptured = false
    @State private var showsAllCaptured = false
    @State private var didCopy = false

    init(
        library: Library, entry: LibraryEntry, tag: String?, close: @escaping () -> Void, pick: @escaping (String) -> Void,
        turn: @escaping (Item.Kind) -> Void
    ) {
        self.library = library
        self.entry = entry
        self.tag = tag
        self.close = close
        self.pick = pick
        self.turn = turn
        _draft = State(initialValue: Draft(library: library, id: entry.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(from: entry.from, close: leave) {
                if let link = entry.item.link {
                    Button("Copy link") {
                        Clipboard.copy(link.absoluteString)
                        toast.show("Link copied")
                    }
                    .buttonStyle(.pill)
                }
            }
            GeometryReader { area in
                if entry.isTall {
                    tall(in: area.size)
                } else {
                    wide(in: area.size)
                }
            }
        }
        .background(Palette.window.ignoresSafeArea())
        .task {
            await draft.follow()
        }
        .task {
            await load()
        }
        .onDisappear {
            Task { await draft.flush() }
        }
    }

    private func wide(in size: CGSize) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                picture(corner: 7)
                    .frame(maxHeight: isActualSize ? nil : max(size.height - 94, 120))
                    .onTapGesture { isActualSize.toggle() }
                words
                    .frame(maxWidth: 660, alignment: .leading)
                    .padding(.top, 30)
                    .padding(.bottom, 80)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func tall(in size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 64) {
            picture(corner: 28)
                .frame(maxHeight: max(size.height - 76, 120))
            ScrollView {
                words
                    .padding(.top, 18)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 72)
        .padding(.top, 44)
    }

    @ViewBuilder private func picture(corner: CGFloat) -> some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Palette.chip
                    .aspectRatio(entry.picture?.aspect ?? 1.6, contentMode: .fit)
            }
        }
        .clipShape(.rect(cornerRadius: corner))
        .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Palette.line))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleField(draft: draft, shown: entry.title, size: 24)
            TagChips(tags: entry.tags, picked: tag, pick: pick)
                .padding(.top, 14)
            capturedText
                .padding(.top, 26)
            notes
                .padding(.top, 26)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var capturedText: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { showsCaptured.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        Text("Captured text")
                            .font(.system(size: 15, weight: .semibold))
                            .kerning(-0.2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsCaptured ? 90 : 0))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Spacer()
                if showsCaptured, !captured.isEmpty {
                    Button(action: copyCaptured) {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.quiet(isOn: didCopy))
                    .help("Copy")
                }
            }
            if showsCaptured {
                Text(captured.isEmpty ? "No text was read from this picture." : captured)
                    .font(.system(size: 15))
                    .lineSpacing(7)
                    .foregroundStyle(captured.isEmpty ? Palette.gray : Palette.body)
                    .lineLimit(showsAllCaptured ? nil : Self.shownLines)
                    .textSelection(.enabled)
                if isLong {
                    Button(showsAllCaptured ? "Show less" : "Show all") { showsAllCaptured.toggle() }
                        .buttonStyle(.quiet)
                }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
            TextField("Add a note", text: Bindable(draft).body, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(Palette.body)
                .disabled(!draft.isLoaded)
            if draft.isSettled, !draft.body.allSatisfy(\.isWhitespace) {
                Button("Open in editor", action: openInEditor)
                    .buttonStyle(.quiet)
                    .padding(.top, 4)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: draft.isSettled)
    }

    private var isLong: Bool {
        captured.count > Self.shownLines * 70 || captured.count(where: \.isNewline) >= Self.shownLines
    }

    private func load() async {
        guard let id = entry.picture?.file else { return }
        image = try? await library.thumbnail(of: id, maxSide: 2800)
        captured = ((try? await library.text(of: id)) ?? [:]).sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
    }

    private func leave() {
        Task { await draft.flush() }
        close()
    }

    private func openInEditor() {
        Task {
            await draft.flush()
            turn(.note)
        }
    }

    private func copyCaptured() {
        Clipboard.copy(captured)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            didCopy = false
        }
    }
}
