import SwiftUI

// Small reusable pieces from "the vibe" style sheet.

struct ScreenHeader<Accessory: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    var trailing: String = ""
    /// Optional button at the far right (e.g. add friends).
    @ViewBuilder var accessory: () -> Accessory

    init(title: String, trailing: String = "", @ViewBuilder accessory: @escaping () -> Accessory) {
        self.title = title; self.trailing = trailing; self.accessory = accessory
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                HStack(alignment: .lastTextBaseline) {
                    // never break the title mid-word ("toda / y"); shrink instead
                    Text(title).font(PhFont.title(52)).foregroundStyle(theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.5).layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(trailing).font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                        .lineLimit(1)
                }
                accessory()
            }
            InkLine()
        }
    }
}

extension View {
    /// A band a shade darker than the page behind a screen's header, reaching the screen
    /// edges and up under the status bar (matches the tab bar at the bottom).
    /// The scroll view it's in needs `.scrollClipDisabled()` so the band can reach past it.
    func tintedBand() -> some View { modifier(TintedBand()) }
}

private struct TintedBand: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content
            .padding(.top, 10)
            .background(alignment: .bottom) {
                theme.sunken
                    .padding(.horizontal, -1000)   // past the edges even on iPad, where the page is a centered column
                    .padding(.top, -400)
            }
    }
}

extension ScreenHeader where Accessory == EmptyView {
    init(title: String, trailing: String = "") {
        self.init(title: title, trailing: trailing) { EmptyView() }
    }
}

/// Round thin-outlined icon button, with an optional little number badge.
struct IconButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    var badge = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(theme.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(theme.card))
                .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 9 ? "9+" : "\(badge)")
                            .font(PhFont.bold(12)).foregroundStyle(theme.bg)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Pill().fill(theme.ink))
                            .offset(x: 0, y: 0)   // stays inside the button so the scroll edge never cuts it off
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: badge)
        }
        .buttonStyle(SquishStyle())
    }
}

struct InkLine: View {
    @Environment(\.theme) private var theme
    var body: some View { Rectangle().fill(theme.ink).frame(height: Metrics.line) }
}

/// Mono label above a field ("caption", "tags").
struct FieldLabel: View {
    @Environment(\.theme) private var theme
    let text: String
    var alignment: Alignment = .leading
    init(_ text: String, alignment: Alignment = .leading) { self.text = text; self.alignment = alignment }
    var body: some View {
        Text(text).font(PhFont.mono(13)).foregroundStyle(theme.softInk)
            .frame(maxWidth: .infinity, alignment: alignment)
    }
}

/// Filled ink capsule — "post it".
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PhFont.bold(20))
            .foregroundStyle(theme.bg)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Pill().fill(theme.ink.opacity(isEnabled ? 1 : 0.35)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Outlined capsule — "edit profile".
struct OutlineButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PhFont.bold(17))
            .foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Pill().fill(configuration.isPressed ? theme.chip : theme.card))
            .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Plain button that squishes a little while held and springs back.
struct SquishStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// #tag chip. Selected = ink fill, unselected = light chip, dashed = "+ add".
struct TagChip: View {
    @Environment(\.theme) private var theme
    let text: String
    var selected = false
    var dashed = false

    var body: some View {
        Text(text)
            .font(PhFont.mono(15))
            .foregroundStyle(selected ? theme.bg : theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Pill().fill(selected ? theme.ink : (dashed ? Color.clear : theme.chip)))
            .overlay(
                Pill().strokeBorder(theme.ink, style: StrokeStyle(lineWidth: Metrics.line, dash: dashed ? [4, 3] : []))
            )
            .contentShape(Pill())
    }
}

/// Two-option pill toggle ("friends / just me", "pics / journal").
struct PillToggle: View {
    @Environment(\.theme) private var theme
    let options: [String]
    @Binding var selection: Int
    /// Stretch across the whole width, options sharing it evenly (profiles).
    var fill = false
    @Namespace private var knob
    @State private var taps = 0

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let on = selection == i
                Button { taps += 1; withAnimation(Motion.slide) { selection = i } } label: {
                    Text(options[i])
                        .font(PhFont.mono(15))
                        .foregroundStyle(on ? theme.bg : theme.ink)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, fill ? 8 : 16).frame(minHeight: 42)
                        .frame(maxWidth: fill ? .infinity : nil)
                        .background {
                            if on { Pill().fill(theme.ink).matchedGeometryEffect(id: "knob", in: knob) }
                        }
                        .contentShape(Pill())
                }
                .buttonStyle(SquishStyle())
            }
        }
        .padding(4)
        .background(Pill().fill(theme.chip))
        .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
        .fixedSize(horizontal: !fill, vertical: true)
        .sensoryFeedback(.selection, trigger: taps)
    }
}

/// A photo (or its placeholder) in a rounded, 1px-outlined frame.
/// `aspect` is height / width so masonry can lay out before the image loads.
struct PhotoTile: View {
    @Environment(\.theme) private var theme
    let image: UIImage?
    var url: URL? = nil
    var tint: Color? = nil
    var aspect: CGFloat = 1
    /// Varies placeholder brightness so neighboring tiles stay distinct.
    var seed: Int = 0
    /// Thin ink outline; off when a pixel trim is the border instead.
    var outlined = true

    private var placeholder: Color {
        [theme.photoTint, theme.sunken, theme.photoTint.opacity(0.75)][abs(seed) % 3]
    }

    var body: some View {
        Rectangle()
            .fill(tint ?? placeholder)
            .aspectRatio(1 / aspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let url {
                    // cached on the phone by photo, so it's instant after the first time
                    CachedImage(url: url)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: outlined ? Metrics.line : 0))
    }
}

/// 🔔 "tell me when they post". Filled when on.
struct BellButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    let person: Person
    var size: CGFloat = 44
    @State private var taps = 0

    var body: some View {
        let on = store.hasBell(person.id)
        Button { taps += 1; Task { await store.toggleBell(person.id) } } label: {
            Image(systemName: on ? "bell.fill" : "bell")
                .font(.system(size: size * 0.39, weight: .light))
                .foregroundStyle(theme.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(on ? theme.chip : .clear))
                .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: taps)
        .accessibilityLabel(on ? "stop notifying me when @\(person.username) posts"
                               : "notify me when @\(person.username) posts")
    }
}

/// Round profile picture, or the first letter of the username.
struct Avatar: View {
    @Environment(\.theme) private var theme
    let person: Person
    var size: CGFloat = 32

    var body: some View {
        Circle().fill(theme.photoTint)
            .frame(width: size, height: size)
            .overlay {
                if let url = person.avatarURL {
                    CachedImage(url: url) { initial }
                } else {
                    initial
                }
            }
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            .accessibilityHidden(true)
    }

    private var initial: some View {
        Text(String(person.username.prefix(1))).font(PhFont.title(size * 0.45)).foregroundStyle(theme.ink)
    }
}

/// Pinterest-style layout. Two columns on a phone; more as the space gets wider
/// (about one per 190pt, up to 5: iPad, landscape, bigger windows).
/// Each item goes into whichever column is currently shortest, using `weight`
/// (≈ aspect ratio + room for the caption).
struct Masonry<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    var spacing: CGFloat = 10   // tight, so pics stay big inside their trims
    let weight: (Item) -> CGFloat
    @ViewBuilder let cell: (Item) -> Cell
    @State private var width: CGFloat = 0

    static func columnCount(for width: CGFloat) -> Int {
        min(5, max(2, Int(width / 190)))
    }

    var body: some View {
        let count = Self.columnCount(for: width)
        let columns = split(into: count)
        VStack(spacing: 0) {
            // measures the width the page *offers*, never the grid's own size, so a
            // wide card can't make the grid measure itself wider and lock that in
            Color.clear.frame(height: 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            Columns(spacing: spacing) {
                ForEach(0..<count, id: \.self) { i in
                    VStack(spacing: spacing) {
                        ForEach(columns[i]) { cell($0) }
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: count)
    }

    private func split(into count: Int) -> [[Item]] {
        var columns = Array(repeating: [Item](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for item in items {
            let i = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[i].append(item)
            heights[i] += weight(item)
        }
        return columns
    }
}

/// Side-by-side columns that always split exactly the width they're offered,
/// whatever is inside them (nothing can push them past the screen edge).
private struct Columns: Layout {
    var spacing: CGFloat

    private func columnWidth(_ total: CGFloat, _ n: Int) -> CGFloat {
        max(0, (total - spacing * CGFloat(n - 1)) / CGFloat(max(n, 1)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let total = proposal.width ?? 360
        let w = columnWidth(total, subviews.count)
        let h = subviews.map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = columnWidth(bounds.width, subviews.count)
        for (i, sub) in subviews.enumerated() {
            sub.place(at: CGPoint(x: bounds.minX + CGFloat(i) * (w + spacing), y: bounds.minY),
                      anchor: .topLeading, proposal: ProposedViewSize(width: w, height: nil))
        }
    }
}

extension View {
    /// Keeps forms and single-column screens a comfortable width on big screens
    /// (iPad), centered; no effect on a phone.
    func readableWidth(_ max: CGFloat = 640) -> some View {
        frame(maxWidth: max).frame(maxWidth: .infinity)
    }
}

/// Simple wrapping row for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            for (index, x) in row.items {
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [(Int, CGFloat)] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + size.width > width, !rows[rows.count - 1].items.isEmpty {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            let x = rows[rows.count - 1].items.isEmpty ? 0 : rows[rows.count - 1].width + spacing
            rows[rows.count - 1].items.append((i, x))
            rows[rows.count - 1].width = x + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

extension View {
    /// Standard page: themed background + side margins.
    func phodoPage() -> some View { modifier(PageModifier()) }
}

private struct PageModifier: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Metrics.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.bg.ignoresSafeArea())
            .tint(theme.ink)
            .toggleStyle(PhodoToggleStyle())       // every switch on a phodo page looks the same
    }
}

// MARK: - text prompt (in place of the system alert with a text box)

extension View {
    /// A small sheet in phodo's style that asks for one bit of text
    /// ("new scrapbook", "rename", "new tag") instead of the grey system alert.
    func textPrompt(_ title: String, isPresented: Binding<Bool>, text: Binding<String>,
                    placeholder: String, confirm: String, onConfirm: @escaping () -> Void) -> some View {
        modifier(TextPromptModifier(title: title, isPresented: isPresented, text: text,
                                    placeholder: placeholder, confirm: confirm, onConfirm: onConfirm))
    }
}

private struct TextPromptModifier: ViewModifier {
    @Environment(\.theme) private var theme
    let title: String
    @Binding var isPresented: Bool
    @Binding var text: String
    let placeholder: String
    let confirm: String
    let onConfirm: () -> Void
    @State private var height: CGFloat = 210

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            TextPromptSheet(title: title, text: $text, placeholder: placeholder, confirm: confirm,
                            height: $height, onConfirm: onConfirm)
                .environment(\.theme, theme)
                .presentationDetents([.height(height)])
                .presentationBackground(theme.bg)
        }
    }
}

private struct TextPromptSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let title: String
    @Binding var text: String
    let placeholder: String
    let confirm: String
    @Binding var height: CGFloat
    let onConfirm: () -> Void
    @FocusState private var typing: Bool

    private var empty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(PhFont.bold(22))
            VStack(spacing: 8) {
                TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(theme.softInk.opacity(0.7)))
                    .font(PhFont.body(20))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { if !empty { onConfirm(); dismiss() } }
                InkLine()
            }
            HStack(spacing: 10) {
                Button("cancel") { dismiss() }.buttonStyle(OutlineButtonStyle())
                Button(confirm) { onConfirm(); dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(empty)
            }
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 26).padding(.bottom, 14)
        // the sheet is exactly as tall as what's in it
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { height = geo.size.height }
                .onChange(of: geo.size.height) { _, h in height = h }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { typing = true }
    }
}

/// phodo's on/off setting: a checkbox (✓ when on) at the end of the row, and the
/// row in its own outlined box so each setting stands apart. Pass `boxed: false`
/// when the row already sits in a box with other things (the daily nudge).
struct PhodoToggleStyle: ToggleStyle {
    var boxed = true

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, boxed: boxed)
    }

    private struct Row: View {
        @Environment(\.theme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let boxed: Bool

        var body: some View {
            let on = configuration.isOn
            Button {
                withAnimation(Motion.press) { configuration.isOn.toggle() }
            } label: {
                HStack(spacing: 12) {
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                    RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                        .fill(on ? theme.ink : theme.card)
                        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: 1.5))
                        .overlay {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(theme.bg)
                                .scaleEffect(on ? 1 : 0.4)
                                .opacity(on ? 1 : 0)
                        }
                        .frame(width: 28, height: 28)
                }
                .padding(.horizontal, boxed ? 16 : 0).padding(.vertical, boxed ? 14 : 0)
                .background {
                    if boxed {
                        RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card)
                    }
                }
                .overlay {
                    if boxed {
                        RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.ink)
            .opacity(isEnabled ? 1 : 0.4)
            .sensoryFeedback(.selection, trigger: on)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

/// A time of day shown as a phodo chip ("9:00 pm"). Tapping it opens the
/// system time picker, which sits invisibly on top so the look stays phodo's.
struct TimeChip: View {
    @Environment(\.theme) private var theme
    @Binding var time: Date

    var body: some View {
        Text(time.formatted(date: .omitted, time: .shortened).lowercased())
            .font(PhFont.mono(16))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Pill().fill(theme.card))
            .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
            .overlay {
                DatePicker("", selection: $time, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .colorMultiply(.clear)          // invisible, but still the thing you tap
                    .blendMode(.destinationOver)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("reminder time, \(time.formatted(date: .omitted, time: .shortened))")
    }
}
