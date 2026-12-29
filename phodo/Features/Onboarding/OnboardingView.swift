import SwiftUI

/// After the first sign-in: claim a username (+13+ check) → your color →
/// make it yours (photo, trim, face; required) → daily nudge.
struct OnboardingView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var step = 0
    @State private var username = ""
    @State private var displayName = ""
    @State private var birthday: Date?          // nil until picked, so nobody sends today's date by accident
    @State private var pickingBirthday = false
    @State private var forward = true
    @State private var available: Bool?
    @State private var busy = false
    @State private var errorText: String?
    @State private var trim = ""
    @State private var face = ""
    @State private var bio = ""
    @FocusState private var field: Field?
    private enum Field { case username, name }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                // the username is claimed after step 1, so back stops at step 2
                if step == 0 {
                    Button("use another account") { Task { await store.signOut() } }
                } else if step > 1 {
                    Button { go(step - 1) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left").font(.system(size: 14, weight: .light))
                            Text("back")
                        }
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule().fill(theme.ink.opacity(i <= step ? 1 : 0.2)).frame(width: 22, height: 5)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("step \(step + 1) of 4")
            }
            .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            .frame(minHeight: 44)
            .disabled(busy)

            ScrollView {
                Group {
                    switch step {
                    case 0: you
                    case 1: color
                    case 2: yours
                    default: nudge
                    }
                }
                .id(step)
                .transition(.pageSlide(forward ? 1 : -1))
            }
            .scrollDismissesKeyboard(.interactively)
            .inkScrollBar()

            if let errorText { Text(errorText).font(PhFont.mono(13)) }

            VStack(alignment: .leading, spacing: 10) {
                // nothing filled in yet: the empty boxes say it already
                if !missing.isEmpty && missing.count < 3 {
                    Text("still need: " + missing.joined(separator: ", "))
                        .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                }
                Button { Task { await next() } } label: {
                    if busy { ProgressView().tint(theme.bg) } else { Text(step < 3 ? "next" : "let's go") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || !missing.isEmpty)
            }
            .padding(.bottom, 12)
        }
        .foregroundStyle(theme.ink)
        .readableWidth(560)
        .phodoPage()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .font(PhFont.bold(17))
            }
        }
    }

    /// What's left to fill in before "next" works, said out loud above the button.
    private var missing: [String] {
        switch step {
        case 0:
            return [Username.isValid(Username.clean(username)) && available != false ? nil : "a username",
                    displayName.trimmingCharacters(in: .whitespaces).isEmpty ? "your name" : nil,
                    birthday == nil ? "your birthday" : nil].compactMap { $0 }
        case 2:
            return [store.me.avatarPath == nil ? "a pic" : nil,
                    trim.isEmpty ? "a trim" : nil,
                    face.isEmpty ? "a face" : nil].compactMap { $0 }
        default:
            return []
        }
    }

    private func go(_ to: Int) {
        errorText = nil
        forward = to > step
        withAnimation(Motion.page) { step = to }
    }

    // MARK: steps

    private var yours: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("make it\nyours").font(PhFont.title(48))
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
        }
    }

    private var you: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("hi. who's this?").font(PhFont.title(48)).lineLimit(1).minimumScaleFactor(0.6)

            VStack(spacing: 8) {
                FieldLabel("username")
                HStack {
                    Text("@").font(PhFont.body(22)).foregroundStyle(theme.softInk)
                    TextField("", text: $username).font(PhFont.body(22))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($field, equals: .username).submitLabel(.next)
                        .onSubmit { field = .name }
                        // what you see is what you get: no spaces or capitals
                        .onChange(of: username) { _, new in
                            let clean = Username.clean(new)
                            if clean != new { username = clean }
                        }
                    availabilityBadge
                }
                InkLine()
            }
            .task(id: username) { await checkAvailability() }
            // signed in with Apple: start with the name Apple shared
            .onAppear { if displayName.isEmpty { displayName = store.me.displayName } }

            VStack(spacing: 8) {
                FieldLabel("name")
                TextField("", text: $displayName).font(PhFont.body(22))
                    .focused($field, equals: .name).submitLabel(birthday == nil ? .next : .done)
                    .onSubmit { if birthday == nil { pickingBirthday = true } }
                InkLine()
            }

            VStack(spacing: 8) {
                FieldLabel("birthday (we only keep whether you're 13+)")
                Button { pickingBirthday = true } label: {
                    HStack {
                        Text(birthday.map { $0.formatted(date: .long, time: .omitted).lowercased() } ?? "pick a date")
                            .font(PhFont.body(22))
                            .foregroundStyle(birthday == nil ? theme.softInk.opacity(0.6) : theme.ink)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 14, weight: .light))
                            .foregroundStyle(theme.softInk)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                InkLine()
            }
            .sheet(isPresented: $pickingBirthday) {
                BirthdaySheet(birthday: $birthday).environment(\.theme, theme.shaded)
                    .presentationDetents([.height(360)])
                    .presentationBackground(theme.shade)
            }
        }
    }

    @ViewBuilder
    private var availabilityBadge: some View {
        let clean = Username.clean(username)
        if clean.isEmpty {
            EmptyView()
        } else if !Username.isValid(clean) {
            Text("2–24 chars").font(PhFont.mono(12)).foregroundStyle(theme.softInk)
        } else if let available {
            Text(available ? "✓ free" : "taken").font(PhFont.mono(12))
        } else {
            Text("checking…").font(PhFont.mono(12)).foregroundStyle(theme.softInk)
        }
    }

    private var color: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("pick your\ncolor").font(PhFont.title(48))
            ColorPresetPicker()
            MiniTodayPreview()
        }
    }

    private var nudge: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("daily\nnudge?").font(PhFont.title(48))
            ReminderPicker()
            Text("allow notifications next to know when friends post.")
                .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                .padding(.top, 8)
        }
    }

    // MARK: actions

    private func checkAvailability() async {
        available = nil
        let clean = Username.clean(username)
        guard Username.isValid(clean) else { return }
        try? await Task.sleep(for: .milliseconds(350))   // wait until they stop typing
        guard !Task.isCancelled else { return }
        available = await store.isAvailable(clean)
    }

    private func next() async {
        errorText = nil
        if step == 0, let birthday {
            busy = true; defer { busy = false }
            do {
                try await store.claimProfile(username: username, displayName: displayName, birthday: birthday)
            } catch {
                errorText = error.localizedDescription.lowercased()
                return
            }
        }
        if step == 2 {
            store.me.nameTrim = trim; store.me.face = face; store.me.bio = bio
            await store.saveProfile()
        }
        if step < 3 { go(step + 1) } else { await store.finishOnboarding() }
    }
}

/// Spin to your birthday. Starts around the usual age, and nothing is set until "that's me".
private struct BirthdaySheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Binding var birthday: Date?
    @State private var picked = Calendar.current.date(byAdding: .year, value: -18, to: Date())!

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("your birthday").font(PhFont.bold(22)).padding(.top, 24)
            DatePicker("birthday", selection: $picked, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.wheel).labelsHidden()
                .frame(maxWidth: .infinity)
            Button("that's me") { birthday = picked; dismiss() }
                .buttonStyle(PrimaryButtonStyle())
        }
        .foregroundStyle(theme.ink)
        .phodoPage()
        .onAppear { if let birthday { picked = birthday } }
    }
}

/// Swatches; tapping one recolors the whole app live.
struct ColorPresetPicker: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FieldLabel("light")
            grid(ThemePreset.light)
            FieldLabel("dark")
            grid(ThemePreset.darks)
        }
    }

    private func grid(_ presets: [ThemePreset]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(presets) { preset in
                let t = Theme(preset: preset)
                let selected = preset.id == store.themeID
                Button { store.setTheme(preset) } label: {
                    VStack(spacing: 6) {
                        HStack(spacing: 0) { t.bg; t.photoTint; t.ink }
                            .frame(height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(t.ink, lineWidth: selected ? 2.5 : 1))
                        Text(preset.name).font(PhFont.mono(13))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// A tiny "today" screen so people see what their color looks like.
private struct MiniTodayPreview: View {
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("today").font(PhFont.title(26))
            HStack(spacing: 10) {
                PhotoTile(image: nil, aspect: 1.1)
                VStack(alignment: .leading, spacing: 8) {
                    Text("iced latte walk").font(PhFont.body(15))
                    TagChip(text: "#coffee", selected: true)
                    TagChip(text: "#nap")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.radius).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius).strokeBorder(theme.ink, lineWidth: Metrics.line))
    }
}

struct ReminderPicker: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var on = false
    @State private var time = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date())!

    var body: some View {
        // one box: the checkbox, and the time once it's on
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $on) { Text("remind me").font(PhFont.body(20)) }
                .toggleStyle(PhodoToggleStyle(boxed: false))
            if on {
                InkLine().opacity(0.4)
                HStack {
                    Text("at").font(PhFont.mono(15))
                    Spacer()
                    TimeChip(time: $time)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line))
        .foregroundStyle(theme.ink)
        .animation(Motion.press, value: on)
        .onAppear {
            on = store.reminderTime != nil
            if let t = store.reminderTime { time = t }
        }
        .onChange(of: on) { _, isOn in Task { await store.setReminder(isOn ? time : nil) } }
        .onChange(of: time) { _, t in if on { Task { await store.setReminder(t) } } }
    }
}
