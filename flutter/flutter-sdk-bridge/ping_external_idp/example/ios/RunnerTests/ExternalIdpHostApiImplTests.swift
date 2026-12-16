/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import XCTest
import PingExternalIdP
import ping_core
@testable import ping_external_idp

/// A fake `ActiveNodeAccess` that records what it was asked for and hands `item` to the block.
private final class FakeAccess: ActiveNodeAccess, @unchecked Sendable {
    /// What to hand the block. `nil` means no active node; an `Error` is thrown, as the real handle
    /// does for a node the journey has moved on from.
    let item: Any?
    private(set) var requestedSerial: Int64?
    private(set) var requestedType: String?
    private(set) var requestedIndex: Int?

    init(item: Any?) { self.item = item }

    func withItem<T: Sendable>(
        nodeSerial: Int64,
        type: String,
        index: Int,
        _ body: @escaping @Sendable (_ item: Any) async throws -> T
    ) async throws -> T {
        requestedSerial = nodeSerial
        requestedType = type
        requestedIndex = index
        guard let item else { throw ActiveNodeError.noActiveNode }
        if let error = item as? Error { throw error }
        return try await body(item)
    }
}

/// A handle with no item access, the shape of a Journey from before the seam.
private final class PlainHandle: NativeHandle, @unchecked Sendable {}

/// A fake authorizer that reports `outcomes` in order (the last one repeats) and records its calls.
private final class FakeAuthorizer: IdpAuthorizing, @unchecked Sendable {
    private let outcomes: [IdpSignInOutcome]
    private(set) var calls = 0
    private(set) var lastCallback: IdpCallback?

    init(_ outcomes: IdpSignInOutcome...) { self.outcomes = outcomes }

    @MainActor
    func authorize(_ callback: IdpCallback) async -> IdpSignInOutcome {
        lastCallback = callback
        calls += 1
        return outcomes[min(calls - 1, outcomes.count - 1)]
    }
}

/// Unit tests for ``ExternalIdpHostApiImpl``: that each call finds the right callback on the right
/// node, never returns a token, and classifies failures.
final class ExternalIdpHostApiImplTests: XCTestCase {
    private var registeredIds: [String] = []

    override func tearDown() async throws {
        for id in registeredIds { await CoreRuntime.journeyRegistry.remove(id) }
        registeredIds = []
    }

    private func register(_ handle: NativeHandle) async -> String {
        let id = await CoreRuntime.journeyRegistry.register(handle)
        registeredIds.append(id)
        return id
    }

    private func select(
        _ api: ExternalIdpHostApiImpl,
        _ journeyId: String,
        provider: String = "google-ios",
        index: Int64 = 0,
        serial: Int64 = 1
    ) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            api.select(journeyId: journeyId, nodeSerial: serial, callbackIndex: index, provider: provider) {
                continuation.resume(returning: $0)
            }
        }
    }

    private func authorize(
        _ api: ExternalIdpHostApiImpl,
        _ journeyId: String,
        redirectUri: String? = nil,
        index: Int64 = 0,
        serial: Int64 = 1
    ) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            api.authorize(journeyId: journeyId, nodeSerial: serial, callbackIndex: index, redirectUri: redirectUri) {
                continuation.resume(returning: $0)
            }
        }
    }

    private func failure(_ result: Result<Void, Error>, file: StaticString = #filePath, line: UInt = #line) -> PigeonError {
        guard case .failure(let error) = result, let pigeon = error as? PigeonError else {
            XCTFail("expected a PigeonError failure, got \(result)", file: file, line: line)
            return PigeonError(code: "", message: nil, details: nil)
        }
        return pigeon
    }

    // MARK: - select

    func testSelectSetsTheProviderOnTheNativeCallback() async {
        let callback = SelectIdpCallback()
        let id = await register(FakeAccess(item: callback))

        let result = await select(ExternalIdpHostApiImpl(), id, provider: "google-ios")

        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(callback.value, "google-ios")
    }

    func testSelectCanChooseTheLocalAuthenticationPath() async {
        let callback = SelectIdpCallback()
        let id = await register(FakeAccess(item: callback))

        _ = await select(ExternalIdpHostApiImpl(), id, provider: "localAuthentication")

        XCTAssertEqual(callback.value, "localAuthentication")
    }

    func testSelectTrimsTheProviderName() async {
        let callback = SelectIdpCallback()
        let id = await register(FakeAccess(item: callback))

        _ = await select(ExternalIdpHostApiImpl(), id, provider: "  apple-ios ")

        XCTAssertEqual(callback.value, "apple-ios")
    }

    func testSelectAddressesTheSelectCallbackByTypeIndexAndNodeSerial() async {
        let access = FakeAccess(item: SelectIdpCallback())
        let id = await register(access)

        _ = await select(ExternalIdpHostApiImpl(), id, index: 2, serial: 9)

        XCTAssertEqual(access.requestedType, "SelectIdPCallback")
        XCTAssertEqual(access.requestedIndex, 2)
        XCTAssertEqual(access.requestedSerial, 9, "the node serial must reach withItem unchanged")
    }

    func testSelectRejectsABlankProviderWithoutTouchingTheJourney() async {
        let access = FakeAccess(item: SelectIdpCallback())
        let id = await register(access)

        for blank in ["", "   "] {
            let error = failure(await select(ExternalIdpHostApiImpl(), id, provider: blank))

            XCTAssertEqual(error.code, ExternalIdpErrorCodes.configError)
            XCTAssertEqual(error.details as? String, "argument")
        }
        XCTAssertNil(access.requestedType)
    }

    func testSelectSurfacesAStateErrorWhenTheNodeIsNoLongerActive() async {
        let id = await register(FakeAccess(item: ActiveNodeError.staleNode))

        let error = failure(await select(ExternalIdpHostApiImpl(), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.callbackNotFound)
        XCTAssertEqual(error.details as? String, "state")
    }

    func testSelectSurfacesAStateErrorForAnUnknownJourneyId() async {
        let error = failure(await select(ExternalIdpHostApiImpl(), "missing-journey"))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.callbackNotFound)
        XCTAssertEqual(error.details as? String, "state")
        XCTAssertTrue(error.message?.contains("missing-journey") == true)
    }

    func testSelectSurfacesAStateErrorWhenThereIsNoActiveNode() async {
        let id = await register(FakeAccess(item: nil))

        let result = await select(ExternalIdpHostApiImpl(), id)

        XCTAssertEqual(failure(result).details as? String, "state")
    }

    func testSelectSurfacesAStateErrorWhenTheHandleHasNoItemAccess() async {
        let id = await register(PlainHandle())

        let error = failure(await select(ExternalIdpHostApiImpl(), id))

        XCTAssertEqual(error.details as? String, "state")
        XCTAssertTrue(error.message?.contains(id) == true)
    }

    func testSelectSurfacesAnArgumentErrorWhenTheItemIsNotASelectIdpCallback() async {
        let id = await register(FakeAccess(item: IdpCallback()))

        let error = failure(await select(ExternalIdpHostApiImpl(), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.callbackNotFound)
        XCTAssertEqual(error.details as? String, "argument")
    }

    // MARK: - authorize

    func testAuthorizeCompletesWithoutReturningTheProviderToken() async {
        let authorizer = FakeAuthorizer(.signedIn)
        let id = await register(FakeAccess(item: IdpCallback()))

        let result = await authorize(ExternalIdpHostApiImpl(authorizer: authorizer), id)

        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(authorizer.calls, 1)
    }

    func testAuthorizeHandsTheCallbackToTheAuthorizer() async {
        let callback = IdpCallback()
        let authorizer = FakeAuthorizer(.signedIn)
        let id = await register(FakeAccess(item: callback))

        _ = await authorize(ExternalIdpHostApiImpl(authorizer: authorizer), id)

        XCTAssertTrue(authorizer.lastCallback === callback)
    }

    func testAuthorizeAddressesTheIdpCallbackByTypeIndexAndNodeSerial() async {
        let access = FakeAccess(item: IdpCallback())
        let id = await register(access)

        _ = await authorize(ExternalIdpHostApiImpl(authorizer: FakeAuthorizer(.signedIn)), id, index: 1, serial: 7)

        XCTAssertEqual(access.requestedType, "IdPCallback")
        XCTAssertEqual(access.requestedIndex, 1)
        XCTAssertEqual(access.requestedSerial, 7)
    }

    func testAuthorizeAcceptsNoRedirectUriABlankOneOrOneWithAScheme() async {
        let authorizer = FakeAuthorizer(.signedIn)
        let id = await register(FakeAccess(item: IdpCallback()))
        let api = ExternalIdpHostApiImpl(authorizer: authorizer)

        for uri in [nil, "   ", "com.example.app://callback"] {
            let result = await authorize(api, id, redirectUri: uri)

            XCTAssertNoThrow(try result.get(), "\(uri ?? "nil")")
        }
        XCTAssertEqual(authorizer.calls, 3)
    }

    func testAuthorizeRejectsARedirectUriWithoutASchemeBeforeReachingTheProvider() async {
        let authorizer = FakeAuthorizer(.signedIn)
        let id = await register(FakeAccess(item: IdpCallback()))

        let error = failure(await authorize(ExternalIdpHostApiImpl(authorizer: authorizer), id, redirectUri: "callback"))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.configError)
        XCTAssertEqual(error.details as? String, "argument")
        XCTAssertEqual(authorizer.calls, 0)
    }

    func testAuthorizeSurfacesACancelAsACancelledError() async {
        let id = await register(FakeAccess(item: IdpCallback()))

        let error = failure(await authorize(ExternalIdpHostApiImpl(authorizer: FakeAuthorizer(.cancelled)), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.cancelled)
        XCTAssertEqual(error.details as? String, "cancelled")
    }

    func testAuthorizeSurfacesAProviderWithNoHandlerAsUnsupported() async {
        let authorizer = FakeAuthorizer(.failed(.unsupportedIdpException(message: "line-ios")))
        let id = await register(FakeAccess(item: IdpCallback()))

        let error = failure(await authorize(ExternalIdpHostApiImpl(authorizer: authorizer), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.unsupportedProvider)
        XCTAssertEqual(error.details as? String, "unsupported")
    }

    func testAuthorizeSurfacesAnyOtherSignInFailureAsAnAuthorizeError() async {
        let authorizer = FakeAuthorizer(.failed(.illegalStateException(message: "Authorization failed")))
        let id = await register(FakeAccess(item: IdpCallback()))

        let error = failure(await authorize(ExternalIdpHostApiImpl(authorizer: authorizer), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.authorizeError)
        XCTAssertEqual(error.message, "Authorization failed")
    }

    func testAuthorizeSurfacesAStateErrorWhenTheNodeIsNoLongerActive() async {
        let authorizer = FakeAuthorizer(.signedIn)
        let id = await register(FakeAccess(item: ActiveNodeError.staleNode))

        let error = failure(await authorize(ExternalIdpHostApiImpl(authorizer: authorizer), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.callbackNotFound)
        XCTAssertEqual(error.details as? String, "state")
        XCTAssertEqual(authorizer.calls, 0)
    }

    func testAuthorizeSurfacesAnArgumentErrorWhenTheItemIsNotAnIdpCallback() async {
        let id = await register(FakeAccess(item: SelectIdpCallback()))

        let error = failure(await authorize(ExternalIdpHostApiImpl(authorizer: FakeAuthorizer(.signedIn)), id))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.callbackNotFound)
        XCTAssertEqual(error.details as? String, "argument")
    }

    func testACancelledSignInDoesNotStopTheNextAttempt() async {
        let authorizer = FakeAuthorizer(.cancelled, .signedIn)
        let id = await register(FakeAccess(item: IdpCallback()))
        let api = ExternalIdpHostApiImpl(authorizer: authorizer)

        let first = await authorize(api, id)
        let second = await authorize(api, id)

        XCTAssertEqual(failure(first).code, ExternalIdpErrorCodes.cancelled)
        XCTAssertNoThrow(try second.get())
    }
}
