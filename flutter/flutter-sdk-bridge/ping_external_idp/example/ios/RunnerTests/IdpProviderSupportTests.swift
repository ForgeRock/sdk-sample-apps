/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import AuthenticationServices
import XCTest
import PingExternalIdP
@testable import ping_external_idp

/// A provider handler that does what the test says, so the real wrapper and the real native
/// `IdpCallback.authorize` can run without any provider UI.
@MainActor
private final class StubIdpHandler: NSObject, @preconcurrency IdpHandler {
    var tokenType: String
    private let behaviour: () throws -> IdpResult

    init(tokenType: String = "id_token", _ behaviour: @escaping () throws -> IdpResult) {
        self.tokenType = tokenType
        self.behaviour = behaviour
    }

    func authorize(idpClient: IdpClient) async throws -> IdpResult { try behaviour() }
}

/// A failure that is not an `IdpExceptions`, as a provider SDK's own error would be.
private struct ProviderSdkError: LocalizedError {
    var errorDescription: String? { "the provider SDK said no" }
}

/// Unit tests for the provider-facing pieces: cancel recognition, handler routing, URL routing,
/// and that the native modules this package depends on are really linked into the host.
final class IdpProviderSupportTests: XCTestCase {
    // MARK: - Cancel recognition

    func testFacebooksCancelIsACancel() {
        XCTAssertTrue(IdpCancellation.isCancellation(
            IdpExceptions.idpCanceledException(message: "User cancelled"), provider: "facebook-ios"
        ))
    }

    func testSignInWithApplesCancelIsACancel() {
        XCTAssertTrue(IdpCancellation.isCancellation(ASAuthorizationError(.canceled), provider: "apple-ios"))
    }

    func testOtherSignInWithAppleFailuresAreNotACancel() {
        XCTAssertFalse(IdpCancellation.isCancellation(ASAuthorizationError(.failed), provider: "apple-ios"))
        XCTAssertFalse(IdpCancellation.isCancellation(ASAuthorizationError(.unknown), provider: "apple-ios"))
    }

    func testGoogleCancelIsRecognisedFromItsMessage() {
        let cancel = IdpExceptions.illegalStateException(message: IdpCancellation.googleCancelMessage)

        XCTAssertTrue(IdpCancellation.isCancellation(cancel, provider: "google-ios"))
    }

    func testGoogleCancelTextIsMatchedAnywhereInTheMessage() {
        let cancel = IdpExceptions.illegalStateException(message: "Error: \(IdpCancellation.googleCancelMessage) (-5)")

        XCTAssertTrue(IdpCancellation.isCancellation(cancel, provider: "Google-iOS"))
    }

    func testDenyingOnGooglesConsentPageIsACancel() {
        // Google reports Cancel or Deny on its consent page as the OAuth error `access_denied`, and
        // the Google SDK keeps that as the whole description.
        let denied = IdpExceptions.illegalStateException(message: IdpCancellation.googleAccessDeniedMessage)

        XCTAssertTrue(IdpCancellation.isCancellation(denied, provider: "google-ios"))
        XCTAssertTrue(IdpCancellation.isCancellation(
            IdpExceptions.illegalStateException(message: "  Access_Denied\n"), provider: "Google-iOS"
        ))
    }

    func testAccessDeniedIsOnlyACancelWhenItIsTheWholeMessage() {
        let longer = IdpExceptions.illegalStateException(message: "request failed: access_denied by policy")

        XCTAssertFalse(IdpCancellation.isCancellation(longer, provider: "google-ios"))
    }

    func testAccessDeniedFromAnotherProviderIsNotACancel() {
        let denied = IdpExceptions.illegalStateException(message: IdpCancellation.googleAccessDeniedMessage)

        XCTAssertFalse(IdpCancellation.isCancellation(denied, provider: "facebook-ios"))
        XCTAssertFalse(IdpCancellation.isCancellation(denied, provider: "apple-ios"))
    }

    func testGoogleCancelTextFromAnotherProviderIsNotACancel() {
        let message = IdpExceptions.illegalStateException(message: IdpCancellation.googleCancelMessage)

        XCTAssertFalse(IdpCancellation.isCancellation(message, provider: "apple-ios"))
    }

    func testOtherGoogleFailuresAreNotACancel() {
        let failure = IdpExceptions.illegalStateException(message: "The operation couldn't be completed.")

        XCTAssertFalse(IdpCancellation.isCancellation(failure, provider: "google-ios"))
        XCTAssertFalse(IdpCancellation.isCancellation(
            IdpExceptions.illegalStateException(message: nil), provider: "google-ios"
        ))
    }

    func testUnrelatedErrorsAreNotACancel() {
        struct Boom: Error {}

        XCTAssertFalse(IdpCancellation.isCancellation(Boom(), provider: "google-ios"))
        XCTAssertFalse(IdpCancellation.isCancellation(
            IdpExceptions.unsupportedIdpException(message: "x"), provider: "google-ios"
        ))
    }

    // MARK: - Handler routing

    func testProvidersRouteByTheWordTheirNameContains() {
        XCTAssertEqual(IdpProviderRoute.route(for: "google-ios"), .google)
        XCTAssertEqual(IdpProviderRoute.route(for: "Google-Android"), .google)
        XCTAssertEqual(IdpProviderRoute.route(for: "apple-ios"), .apple)
        XCTAssertEqual(IdpProviderRoute.route(for: "my-siwa"), .apple)
        XCTAssertEqual(IdpProviderRoute.route(for: "facebook-ios"), .facebook)
    }

    func testFacebookLimitedLoginIsCheckedBeforeFacebook() {
        XCTAssertEqual(IdpProviderRoute.route(for: "fb-limited-ios"), .facebookLimited)
        XCTAssertEqual(IdpProviderRoute.route(for: "facebook-fb-limited"), .facebookLimited)
    }

    func testAppleWinsOverGoogleWhenAnameContainsBoth() {
        XCTAssertEqual(IdpProviderRoute.route(for: "apple-google"), .apple)
    }

    func testAProviderWithNoHandlerHasNoRoute() {
        XCTAssertNil(IdpProviderRoute.route(for: "line-ios"))
        XCTAssertNil(IdpProviderRoute.route(for: "localAuthentication"))
        XCTAssertNil(IdpProviderRoute.route(for: ""))
    }

    @MainActor
    func testGoogleAndAppleHandlersAreCreated() {
        XCTAssertNotNil(IdpHandlerResolver.resolve(provider: "google-ios"))
        XCTAssertNotNil(IdpHandlerResolver.resolve(provider: "apple-ios"))
        XCTAssertNil(IdpHandlerResolver.resolve(provider: "line-ios"))
    }

    // MARK: - Linking
    //
    // The native modules are found by class name at runtime, and a name that drifts, or a module
    // the linker dropped, fails silently. These pin the names this package depends on.

    func testTheNativeJourneyCanFindTheCallbackRegistrar() throws {
        // `Journey` looks this class up by name and calls `registerCallbacks` on it; without it
        // `SelectIdPCallback` and `IdPCallback` never appear in a journey.
        let registrar = try XCTUnwrap(NSClassFromString("PingExternalIdP.IdpCallbacks") as? NSObject.Type)

        XCTAssertTrue(registrar.responds(to: Selector(("registerCallbacks"))))
    }

    func testTheProviderHandlersAreLinked() {
        XCTAssertNotNil(NSClassFromString("PingExternalIdPGoogle.GoogleHandler"))
        XCTAssertNotNil(NSClassFromString("PingExternalIdPApple.AppleHandler"))
        XCTAssertNotNil(NSClassFromString(IdpHandlerResolver.facebookHandlerClassName))
    }

    // MARK: - URL routing

    /// An app configured for Facebook sign-in, as its `Info.plist` would say.
    private let facebookApp: [String: Any] = ["FacebookAppID": "1234567890"]

    private func isFacebook(_ url: String, _ infoDictionary: [String: Any]?) -> Bool {
        ProviderUrlHandler.isFacebookUrl(URL(string: url)!, infoDictionary: infoDictionary)
    }

    func testFacebookReturnUrlsAreRecognisedByTheAppsFacebookScheme() {
        XCTAssertTrue(isFacebook("fb1234567890://authorize?code=1", facebookApp))
        XCTAssertTrue(isFacebook("FB1234567890://authorize", facebookApp))
    }

    func testTheSchemeSuffixIsPartOfTheFacebookScheme() {
        let withSuffix: [String: Any] = ["FacebookAppID": "1234567890", "FacebookUrlSchemeSuffix": "dev"]

        XCTAssertTrue(isFacebook("fb1234567890dev://authorize", withSuffix))
        XCTAssertFalse(isFacebook("fb1234567890://authorize", withSuffix))
    }

    func testTheAppsOwnDeepLinksAreNotClaimedForFacebook() {
        // `FacebookHandler.handleOpenURL` answers true for any URL, so claiming one of these would
        // keep it from the app's own deep-link handling.
        XCTAssertFalse(isFacebook("com.pingidentity.flutter.journey://resume?suspendedId=1", facebookApp))
        XCTAssertFalse(isFacebook("https://example.com/callback", facebookApp))
    }

    func testOtherSchemesThatStartWithFbAreNotClaimedForFacebook() {
        XCTAssertFalse(isFacebook("fbpromo://offer", facebookApp))
        XCTAssertFalse(isFacebook("fb-x://open", facebookApp))
        XCTAssertFalse(isFacebook("fbfoo://open", facebookApp))
        // Another app's Facebook scheme, and one that only begins with this app's.
        XCTAssertFalse(isFacebook("fb9999999999://authorize", facebookApp))
        XCTAssertFalse(isFacebook("fb12345678901://authorize", facebookApp))
    }

    func testNothingIsClaimedForFacebookWhenTheAppHasNoFacebookAppId() {
        XCTAssertFalse(isFacebook("fb1234567890://authorize", [:]))
        XCTAssertFalse(isFacebook("fb1234567890://authorize", nil))
        XCTAssertFalse(isFacebook("fb://authorize", ["FacebookAppID": "  "]))
    }

    // MARK: - Google Sign-In setup

    /// An `Info.plist` as Google Sign-In wants it: the client ID and its reversed URL scheme.
    private let googleClientId = "123456789012-abc123.apps.googleusercontent.com"
    private var googleReadyPlist: [String: Any] {
        [
            "GIDClientID": googleClientId,
            "CFBundleURLTypes": [
                ["CFBundleURLSchemes": ["com.example.app"]],
                ["CFBundleURLSchemes": ["com.googleusercontent.apps.123456789012-abc123"]],
            ],
        ]
    }

    func testAnAppSetUpForGoogleHasNoProblem() {
        XCTAssertNil(GoogleSignInSetup.problem(infoDictionary: googleReadyPlist))
    }

    func testTheGoogleURLSchemeIsComparedWithoutRegardToCase() {
        var plist = googleReadyPlist
        plist["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["COM.GoogleUserContent.Apps.123456789012-ABC123"]]]

        XCTAssertNil(GoogleSignInSetup.problem(infoDictionary: plist))
    }

    func testAMissingGoogleClientIdIsReported() {
        XCTAssertTrue(GoogleSignInSetup.problem(infoDictionary: [:])?.contains("GIDClientID") == true)
        XCTAssertTrue(GoogleSignInSetup.problem(infoDictionary: nil)?.contains("GIDClientID") == true)
        XCTAssertTrue(GoogleSignInSetup.problem(infoDictionary: ["GIDClientID": "  "])?.contains("GIDClientID") == true)
        // Not a string, so Google Sign-In would not read it as a client ID either.
        XCTAssertTrue(GoogleSignInSetup.problem(infoDictionary: ["GIDClientID": 12345])?.contains("GIDClientID") == true)
    }

    func testAMissingGoogleURLSchemeIsReportedWithTheSchemeToAdd() {
        var plist = googleReadyPlist
        plist["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["com.example.app"]]]

        let problem = GoogleSignInSetup.problem(infoDictionary: plist)

        XCTAssertTrue(problem?.contains("com.googleusercontent.apps.123456789012-abc123") == true)
    }

    func testNoURLTypesAtAllIsAMissingGoogleURLScheme() {
        let plist: [String: Any] = ["GIDClientID": googleClientId]

        XCTAssertNotNil(GoogleSignInSetup.problem(infoDictionary: plist))
    }

    func testAnotherAppsGoogleSchemeDoesNotCount() {
        var plist = googleReadyPlist
        plist["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["com.googleusercontent.apps.999999999999-other"]]]

        XCTAssertNotNil(GoogleSignInSetup.problem(infoDictionary: plist))
    }

    @MainActor
    func testGoogleSignInIsRefusedAsAConfigErrorWhenTheAppIsNotSetUp() async {
        let callback = IdpCallback()
        callback.initValue(name: "provider", value: "google-ios")
        let authorizer = NativeIdpAuthorizer(infoDictionary: { [:] })

        let outcome = await authorizer.authorize(callback)

        guard case .failed(let exception) = outcome, case .illegalArgumentException(let message?) = exception else {
            return XCTFail("expected a refusal as illegalArgumentException, got \(outcome)")
        }
        XCTAssertTrue(message.contains("GIDClientID"))
    }

    @MainActor
    func testTheGoogleCheckIsNotAppliedToOtherProviders() async {
        // A provider with no handler reaches the native callback's own "unsupported" answer, which
        // shows the Google check did not intercept it. (Running a real Facebook or Apple handler
        // would put up provider UI.)
        let callback = IdpCallback()
        callback.initValue(name: "provider", value: "line-ios")
        let authorizer = NativeIdpAuthorizer(infoDictionary: { [:] })

        let outcome = await authorizer.authorize(callback)

        guard case .failed(let exception) = outcome, case .unsupportedIdpException = exception else {
            return XCTFail("expected the native unsupported answer, got \(outcome)")
        }
    }

    // MARK: - Facebook SDK setup

    /// An `Info.plist` as the Facebook SDK wants it: the app ID and its `fb<id>` URL scheme.
    private var facebookReadyPlist: [String: Any] {
        [
            "FacebookAppID": "999887766655",
            "CFBundleURLTypes": [
                ["CFBundleURLSchemes": ["com.example.app"]],
                ["CFBundleURLSchemes": ["fb999887766655"]],
            ],
            "LSApplicationQueriesSchemes": ["fbapi", "fb-messenger-share-api", "fbauth2"],
        ]
    }

    func testAnAppSetUpForFacebookHasNoProblem() {
        XCTAssertNil(FacebookSignInSetup.problem(infoDictionary: facebookReadyPlist))
    }

    func testTheFacebookSchemeIsComparedCaseSensitivelyLikeTheSDK() {
        // The SDK's own isRegisteredURLScheme is a case-sensitive containsObject:, so a declaration
        // whose case differs passes iOS's URL routing but still fails the SDK's check. The guard
        // must refuse it too, or it trades the crash away.
        var wrongCase = facebookReadyPlist
        wrongCase["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["FB999887766655"]]]

        XCTAssertNotNil(FacebookSignInSetup.problem(infoDictionary: wrongCase))

        // Exactly matching case (as the sibling test's fixture declares) is accepted — pinned by
        // testAnAppSetUpForFacebookHasNoProblem.
    }

    func testTheFacebookSchemeSuffixIsPartOfTheRequiredScheme() {
        var plist = facebookReadyPlist
        plist["FacebookUrlSchemeSuffix"] = "dev"

        XCTAssertNotNil(FacebookSignInSetup.problem(infoDictionary: plist))
        plist["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["fb999887766655dev"]]]

        XCTAssertNil(FacebookSignInSetup.problem(infoDictionary: plist))
    }

    func testAMissingFacebookAppIdIsReported() {
        XCTAssertTrue(FacebookSignInSetup.problem(infoDictionary: [:])?.contains("FacebookAppID") == true)
        XCTAssertTrue(FacebookSignInSetup.problem(infoDictionary: nil)?.contains("FacebookAppID") == true)
        XCTAssertTrue(FacebookSignInSetup.problem(infoDictionary: ["FacebookAppID": "  "])?.contains("FacebookAppID") == true)
    }

    func testAMissingFacebookURLSchemeIsReportedWithTheSchemeToAdd() {
        var plist = facebookReadyPlist
        plist["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["com.example.app"]]]

        let problem = FacebookSignInSetup.problem(infoDictionary: plist)

        XCTAssertTrue(problem?.contains("fb999887766655") == true)
    }

    func testAReservedSchemeAmongTheURLSchemesIsReported() {
        // The exact mistake the SDK rejects outright: fbapi registered as a URL scheme instead of
        // an application query scheme.
        for misplaced in ["fbapi", "fb-messenger-share-api"] {
            var plist = facebookReadyPlist
            plist["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["fb999887766655", misplaced]]]

            let problem = FacebookSignInSetup.problem(infoDictionary: plist)

            XCTAssertTrue(problem?.contains("LSApplicationQueriesSchemes") == true, misplaced)
        }
        // …and in the queries list, where they belong, it is fine (facebookReadyPlist asserts this).
    }

    @MainActor
    func testFacebookSignInIsRefusedAsAConfigErrorWhenTheAppIsNotSetUp() async {
        let callback = IdpCallback()
        callback.initValue(name: "provider", value: "facebook-ios")
        let authorizer = NativeIdpAuthorizer(infoDictionary: { [:] })

        let outcome = await authorizer.authorize(callback)

        guard case .failed(let exception) = outcome, case .illegalArgumentException(let message?) = exception else {
            return XCTFail("expected a refusal as illegalArgumentException, got \(outcome)")
        }
        XCTAssertTrue(message.contains("FacebookAppID"))
    }

    // MARK: - Handler routing (the real resolvers)

    @MainActor
    func testFacebookLimitedLoginResolvesAHandlerWithTheIdTokenTokenType() {
        let handler = IdpHandlerResolver.resolve(provider: "fb-limited-ios")

        XCTAssertNotNil(handler, "the Facebook module must be linked for the test host")
        XCTAssertEqual(handler?.tokenType, "id_token")
    }

    @MainActor
    func testClassicFacebookLoginResolvesAHandlerWithTheAccessTokenTokenType() {
        let handler = IdpHandlerResolver.resolve(provider: "facebook-ios")

        XCTAssertNotNil(handler)
        XCTAssertEqual(handler?.tokenType, "access_token")
    }

    @MainActor
    func testTheTwoFacebookRoutesResolveDifferentHandlers() {
        let classic = IdpHandlerResolver.resolve(provider: "facebook-ios")
        let limited = IdpHandlerResolver.resolve(provider: "fb-limited-ios")

        // Distinct configurations: a failed FacebookLimitedLoginConfigurable cast would leave both
        // the same and the server would receive the wrong token type for limited login.
        XCTAssertNotEqual(classic?.tokenType, limited?.tokenType)
    }

    // MARK: - The outcome of a real sign-in attempt

    /// Runs `NativeIdpAuthorizer` for [provider] with a handler that does [behaviour], through the real
    /// wrapper and the real native `IdpCallback.authorize`. Returns the outcome and the callback.
    @MainActor
    private func signIn(
        _ provider: String,
        tokenType: String = "id_token",
        _ behaviour: @escaping () throws -> IdpResult
    ) async -> (IdpSignInOutcome, IdpCallback) {
        // Built from the server's JSON the way the SDK builds it: `input` names the slots `payload()`
        // fills with the token and its type.
        let callback = IdpCallback()
        _ = await callback.initialize(with: [
            "type": "IdPCallback",
            "output": [
                ["name": "provider", "value": provider],
                ["name": "clientId", "value": "client-1"],
            ],
            "input": [
                ["name": "IDToken1token", "value": ""],
                ["name": "IDToken1token_type", "value": ""],
            ],
        ])
        // An Info.plist that satisfies both pre-checks, so the sign-in under test is the handler's
        // behaviour, not the app's configuration: these tests stub the handler itself. (A shallow
        // merge would drop one side's URL schemes, so the scheme lists are concatenated.)
        var merged = googleReadyPlist.merging(facebookReadyPlist) { googleValue, _ in googleValue }
        merged["CFBundleURLTypes"] =
            (googleReadyPlist["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            + (facebookReadyPlist["CFBundleURLTypes"] as? [[String: Any]] ?? [])
        let authorizer = NativeIdpAuthorizer(
            infoDictionary: { merged },
            resolveHandler: { _ in StubIdpHandler(tokenType: tokenType, behaviour) }
        )
        return (await authorizer.authorize(callback), callback)
    }

    /// The failure's exception, or a test failure if the outcome was anything else.
    private func failure(
        _ outcome: IdpSignInOutcome, file: StaticString = #filePath, line: UInt = #line
    ) -> IdpExceptions? {
        guard case .failed(let exception) = outcome else {
            XCTFail("expected a failure, got \(outcome)", file: file, line: line)
            return nil
        }
        return exception
    }

    @MainActor
    func testASuccessfulSignInKeepsTheTokenAndItsTypeOnTheCallback() async {
        let (outcome, callback) = await signIn("facebook-ios", tokenType: "access_token") {
            IdpResult(token: "token-1", additionalParameters: nil)
        }

        guard case .signedIn = outcome else { return XCTFail("expected signedIn, got \(outcome)") }
        // The token never leaves the native callback; its payload is what `next()` submits: the token,
        // then its type, in the callback's two input slots. The type comes from the handler.
        let input = callback.payload()["input"] as? [[String: Any]]
        XCTAssertEqual(input?.compactMap { $0["name"] as? String }, ["IDToken1token", "IDToken1token_type"])
        XCTAssertEqual(input?.compactMap { $0["value"] as? String }, ["token-1", "access_token"])
    }

    @MainActor
    func testAnInvalidArgumentFromTheHandlerIsStillAnInvalidArgument() async {
        // What the SDK's own handlers throw for a missing client ID. Native would flatten it to an
        // illegal-state failure, which is a different error code.
        let message = "Google authentication requires a valid client ID"
        let (outcome, _) = await signIn("google-ios") {
            throw IdpExceptions.illegalArgumentException(message: message)
        }

        guard let exception = failure(outcome), case .illegalArgumentException = exception else {
            return XCTFail("expected illegalArgumentException, got \(outcome)")
        }
        XCTAssertEqual(ExternalIdpErrorMapper.messageOf(exception), message)
        XCTAssertEqual(ExternalIdpErrorMapper.from(exception).code, ExternalIdpErrorCodes.configError)
    }

    @MainActor
    func testAHandlersOwnFailureKeepsItsMessageWithoutTheCaseNamePrefix() async {
        let message = "Facebook login manager is not initialized"
        let (outcome, _) = await signIn("facebook-ios") {
            throw IdpExceptions.illegalStateException(message: message)
        }

        guard let exception = failure(outcome), case .illegalStateException = exception else {
            return XCTFail("expected illegalStateException, got \(outcome)")
        }
        // Native flattening would have produced "illegalStateException Idp Exception: <message>".
        XCTAssertEqual(ExternalIdpErrorMapper.messageOf(exception), message)
        XCTAssertEqual(ExternalIdpErrorMapper.from(exception).code, ExternalIdpErrorCodes.authorizeError)
    }

    @MainActor
    func testAnErrorThatIsNotAnIdpExceptionBecomesAnIllegalStateFailureWithItsDescription() async {
        let (outcome, _) = await signIn("google-ios") { throw ProviderSdkError() }

        guard let exception = failure(outcome), case .illegalStateException = exception else {
            return XCTFail("expected illegalStateException, got \(outcome)")
        }
        XCTAssertEqual(ExternalIdpErrorMapper.messageOf(exception), "the provider SDK said no")
    }

    @MainActor
    func testTheHandlersOwnCancelIsACancel() async {
        let (outcome, _) = await signIn("facebook-ios") {
            throw IdpExceptions.idpCanceledException(message: "User cancelled the authentication process")
        }

        guard case .cancelled = outcome else { return XCTFail("expected cancelled, got \(outcome)") }
    }

    @MainActor
    func testSignInWithApplesCancelIsACancelButItsOtherFailuresAreNot() async {
        let (cancelled, _) = await signIn("apple-ios") { throw ASAuthorizationError(.canceled) }
        let (failed, _) = await signIn("apple-ios") { throw ASAuthorizationError(.failed) }

        guard case .cancelled = cancelled else { return XCTFail("expected cancelled, got \(cancelled)") }
        guard let exception = failure(failed), case .illegalStateException = exception else {
            return XCTFail("expected illegalStateException, got \(failed)")
        }
    }

    @MainActor
    func testBothOfGooglesCancelsAreCancelsThroughTheRealPath() async {
        let (dismissed, _) = await signIn("google-ios") {
            throw IdpExceptions.illegalStateException(message: IdpCancellation.googleCancelMessage)
        }
        let (denied, _) = await signIn("google-ios") {
            throw IdpExceptions.illegalStateException(message: IdpCancellation.googleAccessDeniedMessage)
        }

        guard case .cancelled = dismissed else { return XCTFail("expected cancelled, got \(dismissed)") }
        guard case .cancelled = denied else { return XCTFail("expected cancelled, got \(denied)") }
    }

    @MainActor
    func testAWrapperStartsEachAttemptClean() async {
        // The first attempt is cancelled and the second succeeds, through the same wrapper and the real
        // native callback: the second must not still look cancelled.
        let callback = IdpCallback()
        callback.initValue(name: "provider", value: "apple-ios")
        var attempts = 0
        let handler = StubIdpHandler {
            attempts += 1
            if attempts == 1 { throw ASAuthorizationError(.canceled) }
            return IdpResult(token: "token-1", additionalParameters: nil)
        }
        let observing = CancellationObservingIdpHandler(base: handler, provider: "apple-ios")

        _ = await callback.authorize(idpHandler: observing)
        XCTAssertTrue(observing.cancelled)
        XCTAssertNotNil(observing.thrownError)

        _ = await callback.authorize(idpHandler: observing)
        XCTAssertFalse(observing.cancelled)
        XCTAssertNil(observing.thrownError)
    }
}
