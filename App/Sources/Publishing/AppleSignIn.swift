import AuthenticationServices
import SwiftUI
import TrailKit

enum SignInTrouble: Error {
    /// The hiker has closed the sheet.
    case cancelled
    case failed
}

/// Where the hiker proves that an Apple Account is theirs: at Apple, or a stand-in for tests.
@MainActor
protocol AppleSignIn {
    func ask() async throws(SignInTrouble) -> SignInProof
}

/// Asks for neither name nor email address. It needs the entitlement `com.apple.developer.applesignin` in `Project.swift`.
@MainActor
final class SignInAtApple: NSObject, AppleSignIn {
    private var controller: ASAuthorizationController?
    private var answer: CheckedContinuation<ASAuthorizationAppleIDCredential?, any Error>?

    func ask() async throws(SignInTrouble) -> SignInProof {
        guard answer == nil else { throw .cancelled }
        let nonce = SignInProof.Nonce()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = []
        request.nonce = nonce.hash
        let controller = ASAuthorizationController(authorizationRequests: [request])
        (controller.delegate, controller.presentationContextProvider) = (self, self)
        self.controller = controller
        let credential: ASAuthorizationAppleIDCredential?
        do {
            credential = try await withCheckedThrowingContinuation {
                answer = $0
                controller.performRequests()
            }
        } catch {
            throw (error as? ASAuthorizationError)?.code == .canceled ? .cancelled : .failed
        }
        guard let credential, let token = credential.identityToken, let code = credential.authorizationCode else {
            throw .failed
        }
        return SignInProof(
            token: String(decoding: token, as: UTF8.self), nonce: nonce, code: String(decoding: code, as: UTF8.self),
            user: credential.user)
    }

    private func end(_ result: Result<ASAuthorizationAppleIDCredential?, any Error>) {
        answer?.resume(with: result)
        (answer, controller) = (nil, nil)
    }
}

extension SignInAtApple: ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    func authorizationController(
        controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization
    ) { end(.success(authorization.credential as? ASAuthorizationAppleIDCredential)) }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        end(.failure(error))
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? UIWindow(windowScene: scenes[0])
    }
}

/// The button as Apple wants it, black in light and white in dark. What it does is up to the page.
struct AppleButton: View {
    let act: () -> Void
    @Environment(\.colorScheme) private var colors

    var body: some View {
        // Its colors can't be changed once it is there.
        Button(isWhite: colors == .dark, act: act).id(colors).frame(height: 56)
    }

    private struct Button: UIViewRepresentable {
        let isWhite: Bool
        let act: () -> Void

        func makeCoordinator() -> Tap { Tap() }

        func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
            let button = ASAuthorizationAppleIDButton(type: .continue, style: isWhite ? .white : .black)
            button.cornerRadius = 28
            button.addTarget(context.coordinator, action: #selector(Tap.tap), for: .touchUpInside)
            button.accessibilityIdentifier = "apple"
            return button
        }

        func updateUIView(_ button: ASAuthorizationAppleIDButton, context: Context) { context.coordinator.act = act }
    }

    private final class Tap: NSObject {
        var act: () -> Void = {}
        @objc func tap() { act() }
    }
}

/// The session, in the keychain of this iPhone. It isn't synced, and no other iPhone can read it from a backup.
struct KeychainSafe: SessionSafe {
    var service = "app.trailgood.routes"

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "session"]
    }

    var session: AccountSession? {
        var found: CFTypeRef?
        let query = item.merging([
            kSecReturnData: true, kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitOne,
        ]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let all = found as? [CFString: Any],
            let key = (all[kSecValueData] as? Data).flatMap({ String(data: $0, encoding: .utf8) }),
            // One from before that was kept is no good any more: the hiker signs in once again.
            let account = (all[kSecAttrGeneric] as? Data).flatMap({ String(data: $0, encoding: .utf8) }),
            !account.isEmpty
        else { return nil }
        return AccountSession(key: key, account: account)
    }

    func keep(_ session: AccountSession?) throws {
        let isGone = SecItemDelete(item as CFDictionary)
        guard [errSecSuccess, errSecItemNotFound].contains(isGone) else { throw Trouble(status: isGone) }
        guard let session else { return }
        let new = item.merging([
            kSecValueData: Data(session.key.utf8), kSecAttrSynchronizable: false,
            // In the same item, so that one is never there with the other of somebody else.
            kSecAttrGeneric: Data(session.account.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else { throw Trouble(status: status) }
    }

    private struct Trouble: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? }
    }
}
