/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import AuthenticationServices
import Foundation
import PingExternalIdP
import PingExternalIdPApple
import PingExternalIdPFacebook
import PingExternalIdPGoogle

/// How a provider's sign-in ended.
enum IdpSignInOutcome: Sendable {
    /// The user signed in. The native callback keeps the provider's token on itself.
    case signedIn
    /// The user dismissed the provider's sign-in.
    case cancelled
    /// The sign-in failed. [IdpExceptions] is what the native callback reported.
    case failed(IdpExceptions)
}

/// Runs the provider's sign-in on a native `IdpCallback`.
///
/// A seam so the host API's logic can be unit tested without presenting a real provider's UI.
protocol IdpAuthorizing: Sendable {
    /// Signs in with the callback's provider. Provider UI needs the main actor.
    @MainActor
    func authorize(_ callback: IdpCallback) async -> IdpSignInOutcome
}

/// The production ``IdpAuthorizing``: runs `IdpCallback.authorize` with the provider's own handler
/// wrapped, so what the handler itself threw can be seen.
///
/// The native callback catches every error a handler throws and rethrows it as
/// `IdpExceptions.illegalStateException(message: error.localizedDescription)`. That loses two things:
/// a cancelled sign-in looks like any other failure, and an invalid argument (a missing client ID,
/// say) is no longer one. For an `IdpExceptions` the message also gains its case name in front
/// (`illegalStateException Idp Exception: ...`). The wrapper sees the handler's own error first, so
/// the outcome is reported from that: a cancel as a cancel, and a failure as what the handler threw.
///
/// Google and Facebook sign-in are checked against the app's `Info.plist` before they start (see
/// ``GoogleSignInSetup`` and ``FacebookSignInSetup``): both SDKs raise an Objective-C exception,
/// which Swift cannot catch and which ends the app, when the entries they need are missing or
/// misplaced.
struct NativeIdpAuthorizer: IdpAuthorizing {
    /// The app's `Info.plist`, read when a sign-in starts. Injectable so tests need not change the
    /// host app's.
    var infoDictionary: @Sendable () -> [String: Any]? = { Bundle.main.infoDictionary }

    /// The handler for a provider name, or `nil` when none serves it. Injectable so tests can run the
    /// real path with a handler that does not put up provider UI.
    var resolveHandler: @MainActor @Sendable (String) -> (any IdpHandler)? = {
        IdpHandlerResolver.resolve(provider: $0)
    }

    @MainActor
    func authorize(_ callback: IdpCallback) async -> IdpSignInOutcome {
        let route = IdpProviderRoute.route(for: callback.provider)
        let setupProblem: String?
        switch route {
        case .google:
            setupProblem = GoogleSignInSetup.problem(infoDictionary: infoDictionary())
        case .facebook, .facebookLimited:
            setupProblem = FacebookSignInSetup.problem(infoDictionary: infoDictionary())
        case .apple, nil:
            setupProblem = nil
        }
        if let setupProblem {
            // Reported as a configuration error, the same way the rest of the bridge reports a bad
            // argument, instead of letting the provider's SDK crash the app.
            return .failed(.illegalArgumentException(message: setupProblem))
        }
        guard let handler = resolveHandler(callback.provider) else {
            // A provider this bridge cannot route: let the native callback report it the way it
            // reports any provider with no handler (`unsupportedIdpException`).
            return Self.outcome(of: await callback.authorize(), observed: nil)
        }
        let observing = CancellationObservingIdpHandler(base: handler, provider: callback.provider)
        let result = await callback.authorize(idpHandler: observing)
        return Self.outcome(of: result, observed: observing)
    }

    /// The outcome of a native `authorize`, with [observed] the wrapper around the handler it ran, if any.
    @MainActor
    private static func outcome(
        of result: Result<IdpResult, IdpExceptions>,
        observed: CancellationObservingIdpHandler?
    ) -> IdpSignInOutcome {
        switch result {
        case .success:
            // The IdpResult carries the provider's token. It stays on the native callback.
            return .signedIn
        case .failure(let flattened):
            if observed?.cancelled == true { return .cancelled }
            // A failure the handler threw is reported as the handler threw it. Without a handler (or
            // one that threw nothing), the native answer is all there is, such as `unsupportedIdpException`.
            guard let thrown = observed?.thrownError else { return .failed(flattened) }
            return .failed(exception(from: thrown))
        }
    }

    /// The `IdpExceptions` for an error a handler threw: the error itself when it is one (the SDK's
    /// own handlers throw these), otherwise an illegal-state failure carrying the error's description.
    static func exception(from error: Error) -> IdpExceptions {
        if let exception = error as? IdpExceptions { return exception }
        return .illegalStateException(message: error.localizedDescription)
    }
}

/// Which native provider handler serves a provider name.
enum IdpProviderRoute: Equatable, Sendable {
    case apple
    case google
    case facebook
    case facebookLimited

    /// The route for [provider], or `nil` when its name matches none of them.
    ///
    /// The native `IdpCallback` routes by the same case-insensitive substring match on the provider
    /// name. The order matters: a name that contains both `apple` and `google` goes to Apple, and
    /// `fb-limited` is checked before `facebook`.
    static func route(for provider: String) -> IdpProviderRoute? {
        let name = provider.lowercased()
        if name.contains("apple") || name.contains("siwa") { return .apple }
        if name.contains("google") { return .google }
        if name.contains("fb-limited") { return .facebookLimited }
        if name.contains("facebook") { return .facebook }
        return nil
    }
}

/// Creates the native provider handler for a provider name, the way the native `IdpCallback` does.
///
/// The native callback resolves the same handlers privately. It cannot be asked to resolve a
/// handler without also running it, and this bridge needs to wrap the handler before it runs, so
/// the routing is repeated here (see ``IdpProviderRoute``).
@MainActor
enum IdpHandlerResolver {
    /// The handler for [provider], or `nil` when its name matches none of them.
    static func resolve(provider: String) -> (any IdpHandler)? {
        switch IdpProviderRoute.route(for: provider) {
        case .apple: return AppleHandler()
        case .google: return GoogleHandler()
        case .facebook: return makeFacebookHandler(limitedLogin: false)
        case .facebookLimited: return makeFacebookHandler(limitedLogin: true)
        case nil: return nil
        }
    }

    /// The class name `FacebookHandler` is created from. Its initializer is internal to its module
    /// (the native SDK, like the React Native bridge, creates it by class name), so it is created
    /// through the Objective-C runtime.
    static let facebookHandlerClassName = "PingExternalIdPFacebook.FacebookHandler"

    private static func makeFacebookHandler(limitedLogin: Bool) -> (any IdpHandler)? {
        guard let handlerClass = NSClassFromString(facebookHandlerClassName) as? (NSObject & IdpHandler).Type
        else { return nil }
        let handler = handlerClass.init()
        (handler as? FacebookLimitedLoginConfigurable)?.facebookLimitedLoginEnabled = limitedLogin
        return handler
    }
}

/// Wraps a provider's handler to see what it throws before the native callback flattens it: whether
/// the user cancelled, and the error itself.
@MainActor
final class CancellationObservingIdpHandler: NSObject, @preconcurrency IdpHandler {
    private var base: any IdpHandler
    private let provider: String

    /// Whether the wrapped handler's last `authorize` failed because the user cancelled.
    private(set) var cancelled = false

    /// The error the wrapped handler's last `authorize` threw, or `nil` if it did not throw.
    private(set) var thrownError: Error?

    init(base: any IdpHandler, provider: String) {
        self.base = base
        self.provider = provider
        super.init()
    }

    var tokenType: String {
        get { base.tokenType }
        set { base.tokenType = newValue }
    }

    func authorize(idpClient: IdpClient) async throws -> IdpResult {
        // Each attempt starts clean, so a retry through the same wrapper is never judged by the last one.
        cancelled = false
        thrownError = nil
        do {
            return try await base.authorize(idpClient: idpClient)
        } catch {
            thrownError = error
            if IdpCancellation.isCancellation(error, provider: provider) {
                cancelled = true
            }
            throw error
        }
    }
}

/// What Google Sign-In needs in the app's `Info.plist` before it can start a sign-in.
///
/// Google Sign-In (9.0.0) raises `NSInvalidArgumentException` when an interactive sign-in starts and
/// either of these is missing, and an exception raised in Objective-C cannot be caught from Swift:
/// - `GIDClientID`, the iOS OAuth client ID;
/// - a `CFBundleURLTypes` scheme equal to that client ID reversed by its dots and lowercased
///   (`123-abc.apps.googleusercontent.com` becomes `com.googleusercontent.apps.123-abc`).
///
/// Ping's own Google handler checks only the client ID the server sends, which Google Sign-In never
/// uses, so neither is checked before it runs.
enum GoogleSignInSetup {
    /// What the app's [infoDictionary] is missing for Google Sign-In, in words for the developer, or
    /// `nil` when it is set up.
    nonisolated static func problem(infoDictionary: [String: Any]?) -> String? {
        guard let clientId = infoDictionary?["GIDClientID"] as? String,
              !clientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return "Google sign-in needs GIDClientID in the app's Info.plist: the iOS OAuth client ID from Google Cloud."
        }
        // The same derivation Google Sign-In uses, so a client ID it would reject is rejected here too.
        let scheme = clientId.components(separatedBy: ".").reversed().joined(separator: ".").lowercased()
        let urlTypes = infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let declared = urlTypes.flatMap { ($0["CFBundleURLSchemes"] as? [String] ?? []).map { $0.lowercased() } }
        guard declared.contains(scheme) else {
            return "Google sign-in needs the URL scheme \(scheme) in the app's Info.plist CFBundleURLTypes: "
                + "GIDClientID reversed."
        }
        return nil
    }
}

/// What the Facebook SDK needs in the app's `Info.plist` before it can start a sign-in.
///
/// The Facebook SDK (18.1.x) raises `InvalidOperationException` when a login starts and any of
/// these is wrong (`FBSDKInternalUtility.validateURLSchemes`), and an exception raised in
/// Objective-C cannot be caught from Swift:
/// - `FacebookAppID` must be set;
/// - the scheme `fb<FacebookAppID><FacebookUrlSchemeSuffix>` must be declared in `CFBundleURLTypes`;
/// - `fbapi` and `fb-messenger-share-api` must NOT be declared there — they belong in
///   `LSApplicationQueriesSchemes` (a common copy-paste mistake the SDK rejects outright).
///
/// Ping's Facebook handler checks none of this before it runs, so the bridge does.
enum FacebookSignInSetup {
    /// The schemes the SDK refuses to see among the app's URL schemes.
    private static let reservedSchemes = ["fbapi", "fb-messenger-share-api"]

    /// What the app's [infoDictionary] is missing for Facebook sign-in, in words for the developer,
    /// or `nil` when it is set up.
    ///
    /// The scheme comparison is case-sensitive, exactly like the SDK's own
    /// `isRegisteredURLScheme` (`containsObject:` over the declared values, no lowercasing): a
    /// declaration whose case does not match `fb<FacebookAppID><FacebookUrlSchemeSuffix>` exactly
    /// passes iOS's own case-insensitive URL routing but fails the SDK's check, so accepting it
    /// here would trade this guard for the crash it exists to prevent.
    nonisolated static func problem(infoDictionary: [String: Any]?) -> String? {
        guard let appId = infoDictionary?["FacebookAppID"] as? String,
              !appId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return "Facebook sign-in needs FacebookAppID in the app's Info.plist: the app ID from the Meta developer console."
        }
        let suffix = infoDictionary?["FacebookUrlSchemeSuffix"] as? String ?? ""
        let scheme = "fb\(appId)\(suffix)"
        let urlTypes = infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let declared = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard declared.contains(scheme) else {
            return "Facebook sign-in needs the URL scheme \(scheme) in the app's Info.plist CFBundleURLTypes: "
                + "fb followed by the FacebookAppID (matching its case)."
        }
        if let misplaced = reservedSchemes.first(where: { declared.contains($0) }) {
            return "Facebook sign-in needs \(misplaced) moved from the app's Info.plist CFBundleURLSchemes to "
                + "LSApplicationQueriesSchemes."
        }
        return nil
    }
}

/// Recognises the errors each provider's sign-in ends with when the user cancels.
enum IdpCancellation {
    /// The text Google Sign-In gives its cancel error. It is a fixed English constant in the Google
    /// SDK (`kUserCanceledError`), and ping's Google handler passes only that text on, as
    /// `illegalStateException(message:)`, so the text is all there is to match.
    static let googleCancelMessage = "The user canceled the sign-in flow."

    /// The text Google Sign-In gives the error for a user who dismisses the sign-in from Google's own
    /// consent page (Cancel or Deny): the OAuth `error=access_denied` the page returns, which the
    /// Google SDK maps to its cancel error code but keeps as the error's whole description. As with
    /// [googleCancelMessage], the message is all ping's Google handler passes on. The match is on the
    /// whole message, so it does not catch a longer message that merely mentions it.
    static let googleAccessDeniedMessage = "access_denied"

    /// Whether [error], thrown by [provider]'s handler, means the user cancelled.
    static func isCancellation(_ error: Error, provider: String) -> Bool {
        // Facebook throws this itself when its login result is `.cancelled`.
        if case IdpExceptions.idpCanceledException = error { return true }
        // Sign in with Apple passes `ASAuthorizationError` through unchanged.
        if let authorizationError = error as? ASAuthorizationError, authorizationError.code == .canceled {
            return true
        }
        // Google's handler catches everything and rethrows only the message. Google reports a cancel
        // two ways: the system sheet dismissed (`googleCancelMessage`), and Cancel or Deny on Google's
        // consent page (`googleAccessDeniedMessage`).
        if provider.lowercased().contains("google"),
           case IdpExceptions.illegalStateException(let message?) = error,
           message.contains(googleCancelMessage) || isGoogleAccessDenied(message) {
            return true
        }
        return false
    }

    /// Whether [message] is exactly Google's `access_denied`, ignoring case and surrounding space.
    private static func isGoogleAccessDenied(_ message: String) -> Bool {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(googleAccessDeniedMessage) == .orderedSame
    }
}
