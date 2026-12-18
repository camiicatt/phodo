import AuthenticationServices
import SwiftUI

/// Sign in / sign up with Apple or an email code. Same screen for both: new
/// people get an account automatically and go on to claim a username.
struct AuthView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var password = ""
    @State private var agreed = false
    /// The nonce for the Apple request in flight (see `AppleSignIn`).
    @State private var appleNonce = ""
    @FocusState private var focused: Bool

    /// Apple's reviewer can't receive our emails, so this one address uses a password.
    private var isReviewAccount: Bool {
        email.trimmingCharacters(in: .whitespaces).lowercased() == AppStore.reviewEmail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer().frame(height: 40)
            Text("phodo").font(PhFont.title(64))
            Text("one pic a day.\njust for your people.").font(PhFont.mono(16)).foregroundStyle(theme.softInk)
                .fixedSize(horizontal: false, vertical: true)
            InkLine().padding(.vertical, 8)

            if !codeSent {
                terms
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
                Button { Task { isReviewAccount ? await reviewSignIn() : await send() } } label: {
                    if busy { ProgressView().tint(theme.bg) } else { Text(isReviewAccount ? "let me in" : "send me a code") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy || !email.contains("@") || !agreed || (isReviewAccount && password.isEmpty))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("check your email ✉︎").font(PhFont.bold(22))
                    Text("enter the code we sent to \(email). (tapping the link on this phone works too.)")
                        .font(PhFont.body(17)).fixedSize(horizontal: false, vertical: true)
                }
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
                HStack {
                    Button("different email") { codeSent = false; code = ""; errorText = nil }
                    Spacer()
                    Button("resend") { Task { await send() } }
                }
                .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            }

            if let errorText {
                Text(errorText).font(PhFont.mono(13))
            }
            Spacer()
            if !store.isLive {
                Text("demo mode: no backend set up, any code works")
                    .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
            }
        }
        .foregroundStyle(theme.ink)
        .readableWidth(560)
        .phodoPage()
        .onAppear { errorText = store.loadError }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("done") { focused = false }.font(PhFont.bold(17))
            }
        }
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
        .disabled(busy || !agreed)
        .opacity(agreed ? 1 : 0.35)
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
            Button { agreed.toggle() } label: {
                Image(systemName: agreed ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22)).foregroundStyle(theme.ink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("agree to the terms and privacy policy")
            .accessibilityAddTraits(agreed ? .isSelected : [])
            Text("i agree to the [terms](https://phodo.app/terms) and [privacy policy](https://phodo.app/privacy). no bullying, nudity, hate or spam. we remove it and the people who post it.")
                .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                .tint(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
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
