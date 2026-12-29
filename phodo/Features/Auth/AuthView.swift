import AuthenticationServices
import SwiftUI

/// Sign in / sign up with Apple or an email code. Same screen for both: new
/// people get an account automatically and go on to claim a username.
struct AuthView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    /// Back to the intro ("what's phodo?").
    let showIntro: () -> Void

    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var password = ""
    @State private var agreed = false
    /// Goes up when someone tries to continue without ticking the terms: shakes the box.
    @State private var nudges = 0
    /// Shows "tick this first" right by the box.
    @State private var needsTick = false
    /// The nonce for the Apple request in flight (see `AppleSignIn`).
    @State private var appleNonce = ""
    @FocusState private var focused: Bool

    /// Apple's reviewer can't receive our emails, so this one address uses a password.
    private var isReviewAccount: Bool {
        email.trimmingCharacters(in: .whitespaces).lowercased() == AppStore.reviewEmail
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { page }
                .readableWidth(560)
                .padding(.top, 12).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .inkScrollBar()
        .foregroundStyle(theme.ink)
        .phodoPage()
        .sensoryFeedback(.warning, trigger: nudges)
        .onChange(of: store.loadError, initial: true) { _, problem in if let problem { errorText = problem } }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("done") { focused = false }.font(PhFont.bold(17))
            }
        }
    }

    @ViewBuilder
    private var page: some View {
            Button(action: codeSent ? otherEmail : showIntro) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .light))
                    Text(codeSent ? "back" : "what's phodo?")
                }
                .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(SquishStyle())
            VStack(alignment: .leading, spacing: 8) {
                Text(codeSent ? "check your\nemail" : "come on in").font(PhFont.title(48))
                    .fixedSize(horizontal: false, vertical: true)
                if codeSent {
                    Text("we sent a code to \(email)")
                        .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let errorText {
                Text(errorText).font(PhFont.mono(14))
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                        .strokeBorder(theme.ink, lineWidth: Metrics.line))
            }

            if !codeSent {
                appleButton
                HStack(spacing: 12) {
                    InkLine()
                    Text("or").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                    InkLine()
                }
                field("email", text: $email, prompt: "you@example.com")
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                if isReviewAccount {
                    VStack(spacing: 8) {
                        FieldLabel("password (app review)")
                        SecureField("", text: $password).font(PhFont.body(22)).focused($focused)
                        InkLine()
                    }
                }
                Button {
                    guard agreed else { nudge(); return }
                    Task { isReviewAccount ? await reviewSignIn() : await send() }
                } label: {
                    if busy { ProgressView().tint(theme.bg) } else { Text(isReviewAccount ? "let me in" : "send me a code") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || !email.contains("@") || (isReviewAccount && password.isEmpty))
                terms
            } else {
                field("code", text: $code, prompt: "123456")
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .onChange(of: code) { _, new in
                        let digits = String(new.filter(\.isNumber).prefix(8))
                        if digits != new { code = digits }
                    }
                Button { Task { await verify() } } label: {
                    if busy { ProgressView().tint(theme.bg) } else { Text("let me in") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || code.filter(\.isNumber).count < 6)
                Button("resend") { Task { await send() } }.disabled(busy)
                    .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }

            if !store.isLive {
                Text("demo mode: no backend set up, any code works")
                    .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
            }
    }

    private func otherEmail() { codeSent = false; code = ""; errorText = nil }

    private func nudge() {
        focused = false
        needsTick = true
        withAnimation(.linear(duration: 0.35)) { nudges += 1 }
    }

    /// Apple's own button (its look is an App Store rule), shaped like phodo's other buttons.
    private var appleButton: some View {
        SignInWithAppleButton(.continue) { request in
            appleNonce = AppleSignIn.makeNonce()
            AppleSignIn.prepare(request, nonce: appleNonce)
        } onCompletion: { outcome in
            Task { await finishApple(outcome) }
        }
        .signInWithAppleButtonStyle(theme.isDark ? .white : .black)
        .frame(height: 52)
        .clipShape(Pill())
        .disabled(busy)
        // not ticked yet: catch the tap and point at the box instead of a dead grey button
        .overlay {
            if !agreed { Color.clear.contentShape(Rectangle()).onTapGesture { nudge() } }
        }
        .accessibilityHint(agreed ? "" : "agree to the terms first")
    }

    private func finishApple(_ outcome: Result<ASAuthorization, Error>) async {
        switch outcome {
        case .failure(let error):
            if !error.isAppleCancel { errorText = "apple sign-in didn't work. try again or use email" }
        case .success(let authorization):
            busy = true; defer { busy = false }
            do {
                try await store.signInWithApple(AppleSignIn.result(from: authorization, nonce: appleNonce))
                errorText = nil
            } catch {
                errorText = "apple sign-in didn't work. try again or use email"
                print("[phodo] apple sign-in failed: \(error)")
            }
        }
    }

    /// Apple requires people to agree to terms that forbid objectionable content.
    private var terms: some View {
        HStack(alignment: .top, spacing: 10) {
            Button { agreed.toggle(); needsTick = false } label: {
                Image(systemName: agreed ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22)).foregroundStyle(theme.ink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("agree to the terms and privacy policy")
            .accessibilityAddTraits(agreed ? .isSelected : [])
            VStack(alignment: .leading, spacing: 4) {
            if needsTick { Text("tick this first").font(PhFont.bold(15)) }
            Text("i agree to the [terms](https://phodo.app/terms) and [privacy policy](https://phodo.app/privacy). no bullying, nudity, hate or spam. we remove it and the people who post it.")
                .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                .tint(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(Shake(times: CGFloat(nudges)))
    }

    private func reviewSignIn() async {
        busy = true; defer { busy = false }
        do {
            try await store.signInForReview(password: password)
        } catch {
            errorText = "wrong password"
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(spacing: 8) {
            FieldLabel(label)
            TextField("", text: text, prompt: Text(prompt).foregroundStyle(theme.softInk.opacity(0.6)))
                .font(PhFont.body(22))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
            InkLine()
        }
    }

    private func send() async {
        busy = true; defer { busy = false }
        do {
            try await store.sendCode(to: email)
            codeSent = true; errorText = nil
        } catch {
            errorText = error.localizedDescription.lowercased()
        }
    }

    private func verify() async {
        busy = true; defer { busy = false }
        do {
            try await store.verify(email: email, code: code)
        } catch {
            errorText = "that code didn't work — check it or resend"
        }
    }
}

/// A quick side-to-side "no" each time `times` goes up by one.
private struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(times * .pi * 6), y: 0))
    }
}
