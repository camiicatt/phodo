import Photos
import SwiftUI
import UIKit

/// phodo's own photo picker: the pic you tapped big on top, your camera roll
/// underneath (keep tapping to compare), then "next" → the editor, all in one screen.
/// Replaces the system picker, whose close-then-open-the-editor hand-off sometimes
/// dropped the pic.
struct LibraryPicker: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    /// The full-size pic + how it was edited, once they tap "use it".
    let onPicked: (CGImage, EditSettings) -> Void

    @State private var library = PhotoLibrary()
    @State private var selected: PHAsset?
    @State private var preview: UIImage?
    @State private var loadingFull = false
    /// The full-size pic for whatever's picked, loaded in the background while they look,
    /// so "next" is instant.
    @State private var ready: (id: String, image: CGImage)?
    @State private var readying: Task<CGImage?, Never>?
    @State private var error: String?
    /// Pics whose file says they were made with AI (AIImageCheck). They can't go on to the editor.
    @State private var aiMade: Set<String> = []
    @State private var showWhole = true   // opens showing the whole pic; ⤢ fills the square
    // editing step (same screen, no second hand-off)
    @State private var base: CGImage?
    @State private var edits = EditSettings()

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 4)

    var body: some View {
        ZStack {
            if let base {
                PhotoEditView(base: base, settings: $edits, isNew: true,
                              onDone: { onPicked(base, edits) },
                              onBack: { withAnimation(Self.slide) { self.base = nil } })
                    .background(theme.bg.ignoresSafeArea())
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            } else {
                pickStep
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .offset(x: -60))))
            }
        }
        .background(theme.bg.ignoresSafeArea())
        .task { await library.start() }
        .onChange(of: library.assets.first) { _, first in
            if selected == nil, let first { choose(first) }   // open on the newest pic, like instagram
        }
    }

    // MARK: pick

    private var pickStep: some View {
        VStack(spacing: 0) {
            header
            switch library.access {
            case .authorized, .limited:
                previewBox
                // the gallery sits on the darker paper, like the header
                VStack(spacing: 0) {
                    gridHeader
                    grid
                }
                .background(theme.sunken.ignoresSafeArea(edges: .bottom))
            case .notDetermined:
                Spacer(); ProgressView(); Spacer()
            default:
                denied
            }
        }
        .foregroundStyle(theme.ink)
    }

    private var header: some View {
        HStack {
            Button("cancel") { dismiss() }.font(PhFont.mono(15))
            Spacer()
            Text("pick a pic").font(PhFont.bold(22))
            Spacer()
            Button { Task { await next() } } label: {
                Text("next →")
                    .opacity(loadingFull ? 0 : 1)
                    .overlay { if loadingFull { ProgressView().controlSize(.small).tint(theme.bg) } }
                .font(PhFont.bold(15)).foregroundStyle(theme.bg)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Pill().fill(theme.ink.opacity(selected == nil || isAIMade ? 0.35 : 1)))
            }
            .buttonStyle(SquishStyle())
            .disabled(selected == nil || loadingFull || isAIMade)
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 10)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { InkLine().padding(.horizontal, Metrics.margin) }   // like today's header
        .background(theme.sunken.ignoresSafeArea(edges: .top))
    }

    /// The light table: the tapped pic taped down on the darker paper, wearing their trim.
    /// Starts showing the whole pic; ⤢ fills the square instead. The real crop is in the editor.
    private var previewBox: some View {
        let trim = PixelTrim(rawValue: store.me.nameTrim)
        // whole pic: the box hugs a wide pic's shape; tall pics stay in a square
        let shape = showWhole ? preview.map { max($0.size.width / max($0.size.height, 1), 1) } ?? 1 : 1
        return Color.clear
            .aspectRatio(shape, contentMode: .fit)
            .frame(maxWidth: 520)
            .overlay {
                ZStack {
                    if let preview {
                        TrimFrame(trim: trim) {
                            Group {
                                if showWhole {
                                    Image(uiImage: preview).resizable().scaledToFit()
                                } else {
                                    Color.clear
                                        .overlay { Image(uiImage: preview).resizable().scaledToFill() }
                                        .clipped()
                                }
                            }
                            // no trim → a thin ink line is the edge instead
                            .overlay(Rectangle().stroke(theme.ink, lineWidth: trim == nil ? Metrics.line : 0))
                        }
                        .transition(.opacity)
                        .id(selected?.localIdentifier)
                    } else if selected != nil {
                        ProgressView()
                    } else if library.assets.isEmpty && library.loaded {
                        Text("no pics in your camera roll yet").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 18)
            }
            .overlay(alignment: .bottomTrailing) {
                if preview != nil {
                    Button { withAnimation(.snappy) { showWhole.toggle() } } label: {
                        Image(systemName: showWhole ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.ink)
                            .frame(width: 30, height: 30)
                            .background(Pill().fill(theme.card))
                            .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
                    }
                    .buttonStyle(SquishStyle())
                    .padding(.trailing, 30).padding(.bottom, 26)   // tucked inside the pic's corner
                    .accessibilityLabel(showWhole ? "fill the square" : "show the whole pic")
                }
            }
            .overlay(alignment: .bottom) {
                if let error {
                    Text(error).font(PhFont.mono(12)).foregroundStyle(theme.bg)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Pill().fill(theme.ink))
                        .padding(10)
                }
            }
            .frame(maxWidth: .infinity)
            .background(theme.bg)   // the lighter middle
            .overlay(alignment: .bottom) { InkLine() }
            .layoutPriority(1)   // the square first; the grid gets what's left
            .animation(.easeOut(duration: 0.15), value: selected?.localIdentifier)
            .animation(.snappy, value: showWhole)
            .animation(.snappy, value: shape)
    }

    private var gridHeader: some View {
        HStack {
            Text("recents").font(PhFont.bold(17))
            Spacer()
            if library.access == .limited {
                Button { library.pickMore() } label: { TagChip(text: "pick more pics") }
                    .buttonStyle(SquishStyle())
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 10)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(library.assets, id: \.localIdentifier) { asset in
                    Button { choose(asset) } label: {
                        Thumb(asset: asset, library: library)
                            .overlay {
                                if selected?.localIdentifier == asset.localIdentifier {
                                    Rectangle().strokeBorder(theme.ink, lineWidth: 3)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if selected?.localIdentifier == asset.localIdentifier {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold)).foregroundStyle(theme.ink)
                                        .frame(width: 22, height: 22)
                                        .background(Rectangle().fill(theme.accent))
                                        .overlay(Rectangle().stroke(theme.ink, lineWidth: 1.5))
                                        .rotationEffect(.degrees(6))   // stamped on, a little crooked
                                        .padding(6)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("photo")
                    .accessibilityAddTraits(selected?.localIdentifier == asset.localIdentifier ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var denied: some View {
        VStack(spacing: 14) {
            Spacer()
            Text("phodo can't see your pics").font(PhFont.bold(24))
            Text("turn on photos access for phodo in settings to pick one")
                .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                .multilineTextAlignment(.center)
            Button("open settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(PrimaryButtonStyle())
            Spacer()
        }
        .padding(.horizontal, Metrics.margin)
    }

    // MARK: actions

    private static let slide = Animation.spring(response: 0.38, dampingFraction: 0.92)

    private var isAIMade: Bool { selected.map { aiMade.contains($0.localIdentifier) } ?? false }

    private func choose(_ asset: PHAsset) {
        guard selected?.localIdentifier != asset.localIdentifier else { return }
        selected = asset
        preview = nil
        error = nil
        let id = asset.localIdentifier
        library.image(for: asset, side: 1200) { image in
            guard selected?.localIdentifier == id else { return }   // they tapped another one meanwhile
            preview = image
        }
        // start getting the full-size one now (after a beat, in case they're still tapping around)
        readying?.cancel()
        readying = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return nil }
            let image = await loadFull(asset)
            guard !Task.isCancelled, selected?.localIdentifier == id else { return image }
            if aiMade.contains(id) { error = AIImageCheck.message }   // tell them now, not after "next"
            else if let image { ready = (id, image) }
            return image
        }
    }

    /// Bytes → decoded, downsized pic, off the main thread so nothing stutters.
    /// Reads the original file for AI labels at the same time, while its metadata is
    /// still there (it's stripped before upload).
    private func loadFull(_ asset: PHAsset) async -> CGImage? {
        guard let data = await library.fullData(for: asset) else { return nil }
        let (image, verdict) = await Task.detached(priority: .userInitiated) {
            (PhotoProcessor.downsample(data), AIImageCheck.check(data))
        }.value
        if verdict.isAIMade {
            print("[phodo] blocked a pic: \(verdict.reason ?? "")")
            aiMade.insert(asset.localIdentifier)
        }
        return image
    }

    /// Full-size pic (downloads from iCloud if needed) → editor.
    private func next() async {
        guard let selected else { return }
        let id = selected.localIdentifier
        var image = ready?.id == id ? ready?.image : nil
        if image == nil {
            loadingFull = true
            if let readying { image = await readying.value }
            if image == nil { image = await loadFull(selected) }
            loadingFull = false
        }
        guard self.selected?.localIdentifier == id else { return }
        if aiMade.contains(id) { error = AIImageCheck.message; return }
        guard let image else { error = "couldn't open that pic, try another"; return }
        edits = EditSettings()
        withAnimation(Self.slide) { base = image }
    }
}

/// One square in the grid.
private struct Thumb: View {
    @Environment(\.theme) private var theme
    let asset: PHAsset
    let library: PhotoLibrary
    @State private var image: UIImage?

    var body: some View {
        Rectangle().fill(theme.sunken)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .contentShape(Rectangle())
            .onAppear {
                library.image(for: asset, side: 300) { image = $0 }
            }
    }
}

/// The camera roll, newest first, kept up to date while the picker is open.
@Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    var access: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    var assets: [PHAsset] = []
    var loaded = false

    @ObservationIgnored private var fetch: PHFetchResult<PHAsset>?
    @ObservationIgnored private let manager = PHCachingImageManager()

    @MainActor
    func start() async {
        if access == .notDetermined {
            access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard access == .authorized || access == .limited else { return }
        PHPhotoLibrary.shared().register(self)
        reload()
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    private func reload() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        fetch = result
        assets = result.objects(at: IndexSet(integersIn: 0..<result.count))
        loaded = true
    }

    func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in self.reload() }   // e.g. after "pick more pics"
    }

    /// A screen-sized copy (fast, may come from iCloud).
    func image(for asset: PHAsset, side: CGFloat, done: @escaping (UIImage?) -> Void) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        let scale = UIScreen.main.scale
        manager.requestImage(for: asset, targetSize: CGSize(width: side * scale, height: side * scale),
                             contentMode: .aspectFill, options: options) { image, _ in
            DispatchQueue.main.async { done(image) }
        }
    }

    /// The original file's bytes (downloads from iCloud if it's only there).
    func fullData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .current   // includes edits made in Photos
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                cont.resume(returning: data)
            }
        }
    }

    /// "Selected photos only" access: let them add more to what phodo can see.
    @MainActor
    func pickMore() {
        let root = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        var top = root
        while let next = top?.presentedViewController { top = next }
        if let top { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) }
    }
}
