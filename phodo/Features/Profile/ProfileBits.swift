import PhotosUI
import SwiftUI

/// Pieces shared by edit profile, sign-up, and the "finish your profile" prompt.

/// Tap to pick a profile pic: center square → 512px JPEG (no metadata) → upload.
struct AvatarPickerRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    var title = "change profile pic"
    @State private var item: PhotosPickerItem?
    @State private var uploading = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhotosPicker(selection: $item, matching: .images) {
                HStack(spacing: 16) {
                    Avatar(person: store.me, size: 76)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: uploading ? "hourglass" : "camera")
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(theme.bg)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(theme.ink))
                        }
                    Text(uploading ? "saving…" : title).font(PhFont.bold(17))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(uploading)
            .accessibilityLabel(title)
            if let error { Text(error).font(PhFont.mono(13)) }
        }
        .onChange(of: item) { _, picked in Task { await upload(picked) } }
    }

    private func upload(_ picked: PhotosPickerItem?) async {
        guard let picked, let data = try? await picked.loadTransferable(type: Data.self),
              let base = PhotoProcessor.downsample(data, maxPixel: 1024) else { return }
        var square = EditSettings()
        square.aspect = .square
        let cropped = PhotoProcessor.resize(PhotoEditor.render(base, square), maxPixel: 512)
        guard let jpeg = PhotoProcessor.encodeJPEG(cropped, quality: 0.85) else { return }
        uploading = true
        defer { uploading = false; item = nil }
        do {
            try await store.setAvatar(jpeg)
            error = nil
        } catch {
            self.error = "couldn't save that pic, try again"
        }
    }
}

/// Pick a pixel trim (shown under your name, and around your pics).
struct TrimPicker: View {
    @Environment(\.theme) private var theme
    @Environment(Purchases.self) private var purchases
    @Binding var selection: String
    var allowNone = true

    @State private var drawing = false
    @State private var unlocking = false
    /// Unlocked from the unlock sheet: open the grid once that sheet has closed.
    @State private var drawAfterUnlock = false

    private var drawn: PixelTrim? { PixelTrim(rawValue: selection).flatMap { $0.isCustom ? $0 : nil } }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if allowNone {
                    Button { selection = "" } label: { TagChip(text: "none", selected: selection.isEmpty) }
                        .buttonStyle(SquishStyle())
                }
                ForEach(PixelTrim.allCases) { t in
                    Button { withAnimation(.snappy) { selection = t.rawValue } } label: {
                        PixelTrimView(trim: t, pixel: 2)
                            .frame(width: 86)
                            .padding(.horizontal, 10).padding(.vertical, 10)
                            .background(Pill().fill(selection == t.rawValue ? theme.card : theme.chip))
                            .overlay(Pill().strokeBorder(theme.ink, lineWidth: selection == t.rawValue ? 2 : Metrics.line))
                    }
                    .buttonStyle(SquishStyle())
                    .accessibilityLabel("\(t.label) trim")
                    .accessibilityAddTraits(selection == t.rawValue ? .isSelected : [])
                }
                // your own drawn trim (tap to change it), then "draw your own"
                if let drawn {
                    Button { drawing = true } label: {
                        PixelTrimView(trim: drawn, pixel: 2)
                            .frame(width: 86)
                            .padding(.horizontal, 10).padding(.vertical, 10)
                            .background(Pill().fill(theme.card))
                            .overlay(Pill().strokeBorder(theme.ink, lineWidth: 2))
                    }
                    .buttonStyle(SquishStyle())
                    .accessibilityLabel("your own trim, tap to change it")
                    .accessibilityAddTraits(.isSelected)
                }
                Button {
                    if purchases.ownsDrawing { drawing = true } else { unlocking = true }
                } label: {
                    HStack(spacing: 6) {
                        Text(drawn == nil ? "✎ draw your own" : "✎ draw again").font(PhFont.mono(13))
                        if !purchases.ownsDrawing, let price = purchases.drawTrim?.displayPrice {
                            Text(price).font(PhFont.mono(11)).foregroundStyle(theme.softInk)
                        }
                    }
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(Pill().fill(theme.chip))
                    .overlay(Pill().strokeBorder(theme.ink, style: StrokeStyle(lineWidth: Metrics.line, dash: [4, 3])))
                }
                .buttonStyle(SquishStyle())
            }
            .padding(2)
        }
        .sheet(isPresented: $drawing) {
            TrimDrawSheet(start: drawn) { trim in withAnimation(.snappy) { selection = trim.rawValue } }
                .environment(\.theme, theme)
        }
        .sheet(isPresented: $unlocking, onDismiss: {
            if drawAfterUnlock { drawAfterUnlock = false; drawing = true }
        }) {
            TrimUnlockSheet { drawAfterUnlock = true }
                .environment(\.theme, theme)
                .environment(purchases)
                .presentationDetents([.large])
        }
    }
}

/// Pick a kaomoji face (next to your name).
struct FacePicker: View {
    @Binding var selection: String
    var allowNone = true

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if allowNone {
                    Button { selection = "" } label: { TagChip(text: "none", selected: selection.isEmpty) }
                        .buttonStyle(SquishStyle())
                }
                ForEach(Kaomoji.all, id: \.self) { k in
                    Button { withAnimation(.snappy) { selection = k } } label: {
                        TagChip(text: k, selected: selection == k)
                    }
                    .buttonStyle(SquishStyle())
                }
            }
            .padding(2)
        }
    }
}

/// For people who signed up before trims / faces existed (or skipped a photo):
/// a one-screen "finish your profile". "later" hides it for a day.
struct FinishProfileSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let later: () -> Void
    @State private var trim = ""
    @State private var face = ""
    @State private var bio = ""

    private var ready: Bool { store.me.avatarPath != nil && !trim.isEmpty && !face.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("make your\nprofile yours").font(PhFont.title(40))
                }
                AvatarPickerRow(title: store.me.avatarPath == nil ? "add a profile pic" : "change profile pic")

                VStack(alignment: .leading, spacing: 8) {
                    FieldLabel("trim")
                    TrimPicker(selection: $trim, allowNone: false)
                    if let t = PixelTrim(rawValue: trim) { PixelTrimView(trim: t).padding(.top, 4) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    FieldLabel("face")
                    FacePicker(selection: $face, allowNone: false)
                }
                VStack(spacing: 8) {
                    FieldLabel("bio (optional)")
                    TextField("", text: $bio, prompt: Text("a line about you").foregroundStyle(theme.softInk.opacity(0.7)))
                        .font(PhFont.body(18))
                    InkLine()
                }

                Button("save") {
                    store.me.nameTrim = trim; store.me.face = face
                    if !bio.trimmingCharacters(in: .whitespaces).isEmpty { store.me.bio = bio }
                    Task { await store.saveProfile() }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!ready)
                if !ready {
                    Text(store.me.avatarPath == nil ? "add a pic, a trim and a face to save" : "pick a trim and a face to save")
                        .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                        .frame(maxWidth: .infinity)
                }
                Button("later") { later(); dismiss() }
                    .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 28).padding(.bottom, 20)
        }
        .inkScrollBar()
        .phodoPage()
        .onAppear { trim = store.me.nameTrim; face = store.me.face; bio = store.me.bio }
    }
}

extension Person {
    /// Missing the newer profile bits (photo, trim, face).
    var profileIncomplete: Bool { avatarPath == nil || nameTrim.isEmpty || face.isEmpty }
}
