import AuthenticationServices
import CryptoKit
import UIKit

/// Sign in with Apple helpers.
///
/// Apple signs a token that says who you are; Supabase checks it and signs you in.
/// A random "nonce" ties that token to this one request (Apple gets its hash,
/// Supabase gets the original and checks they match), so a stolen token can't be replayed.
enum AppleSignIn {
    /// What Apple hands back after you approve.
    struct Result {
        let idToken: String
        /// One-time code, used to cancel the Apple login when the account is deleted.
        let authorizationCode: String?
        /// The original nonce (the request carried its hash).
        let nonce: String
        /// Only sent the very first time someone signs in to phodo with Apple.
        let name: String?
    }

    enum Problem: LocalizedError {
        case noToken
        var errorDescription: String? { "apple didn't send a sign-in token. try again" }
    }

    static func makeNonce() -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<32).map { _ in chars.randomElement()! })
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Set up a request (scopes + hashed nonce). Used by the sign-in button.
    static func prepare(_ request: ASAuthorizationAppleIDRequest, nonce: String) {
        request.requestedScopes = [.fullName, .email]
        request.nonce = sha256(nonce)
    }

    /// Turn what Apple returned into a `Result`.
    static func result(from authorization: ASAuthorization, nonce: String) throws -> Result {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8) else { throw Problem.noToken }
        let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        let name = credential.fullName.flatMap {
            PersonNameComponentsFormatter.localizedString(from: $0, style: .default)
        }
        return Result(idToken: token, authorizationCode: code, nonce: nonce,
                      name: name?.isEmpty == false ? name : nil)
    }

    /// Ask Apple again without the button (before deleting an account, for a fresh code).
    @MainActor
    static func authorize() async throws -> Result {
        let nonce = makeNonce()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        prepare(request, nonce: nonce)
        request.requestedScopes = []
        let runner = Runner()
        let authorization = try await runner.run(request)
        return try result(from: authorization, nonce: nonce)
    }

    /// Wraps Apple's delegate-style controller in async/await.
    @MainActor
    private final class Runner: NSObject, ASAuthorizationControllerDelegate,
                                ASAuthorizationControllerPresentationContextProviding {
        private var continuation: CheckedContinuation<ASAuthorization, Error>?
        private var keepAlive: Runner?

        func run(_ request: ASAuthorizationAppleIDRequest) async throws -> ASAuthorization {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.keepAlive = self          // the controller only holds its delegate weakly
                let controller = ASAuthorizationController(authorizationRequests: [request])
                controller.delegate = self
                controller.presentationContextProvider = self
                controller.performRequests()
            }
        }

        nonisolated func authorizationController(controller: ASAuthorizationController,
                                                 didCompleteWithAuthorization authorization: ASAuthorization) {
            MainActor.assumeIsolated {
                continuation?.resume(returning: authorization)
                continuation = nil; keepAlive = nil
            }
        }

        nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
            MainActor.assumeIsolated {
                continuation?.resume(throwing: error)
                continuation = nil; keepAlive = nil
            }
        }

        nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
            MainActor.assumeIsolated {
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
            }
        }
    }
}

extension Error {
    /// The person closed Apple's sheet: not worth an error message.
    var isAppleCancel: Bool {
        (self as? ASAuthorizationError)?.code == .canceled
    }
}
