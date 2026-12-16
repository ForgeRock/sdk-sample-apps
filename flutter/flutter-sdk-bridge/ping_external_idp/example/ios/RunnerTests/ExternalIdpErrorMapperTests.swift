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

/// Unit tests for ``ExternalIdpErrorMapper``.
final class ExternalIdpErrorMapperTests: XCTestCase {
    private func map(_ error: Error, defaultCode: String = ExternalIdpErrorCodes.authorizeError) -> PigeonError {
        ExternalIdpErrorMapper.from(error, defaultCode: defaultCode)
    }

    private func type(of error: PigeonError) -> String? { error.details as? String }

    func testAPigeonErrorPassesThroughUnchanged() {
        let original = PigeonError(code: "X", message: "already classified", details: "state")

        XCTAssertTrue(map(original) === original)
    }

    func testACancelledSignInIsACancelledError() {
        let error = map(IdpSignInFailure.cancelled)

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.cancelled)
        XCTAssertEqual(type(of: error), "cancelled")
    }

    func testNativeIdpCanceledIsACancelledError() {
        let error = map(IdpSignInFailure.failed(.idpCanceledException(message: "cancelled")))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.cancelled)
        XCTAssertEqual(type(of: error), "cancelled")
    }

    func testAProviderWithNoHandlerIsAnUnsupportedError() {
        let error = map(IdpSignInFailure.failed(.unsupportedIdpException(message: "line-ios")))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.unsupportedProvider)
        XCTAssertEqual(type(of: error), "unsupported")
        XCTAssertEqual(error.message, "line-ios")
    }

    func testAnIllegalArgumentFromTheSignInIsAConfigError() {
        let error = map(IdpSignInFailure.failed(.illegalArgumentException(message: "clientId is missing")))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.configError)
        XCTAssertEqual(type(of: error), "argument")
    }

    func testAnIllegalStateFromTheSignInIsAnAuthorizeErrorWithThePlainMessage() {
        let error = map(IdpSignInFailure.failed(.illegalStateException(message: "Authorization failed")))

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.authorizeError)
        XCTAssertEqual(type(of: error), "unknown")
        // Without the "illegalStateException Idp Exception:" prefix the SDK's errorDescription adds.
        XCTAssertEqual(error.message, "Authorization failed")
    }

    func testAnExceptionWithNoMessageFallsBackToTheSdksOwnDescription() {
        let error = map(IdpSignInFailure.failed(.illegalStateException(message: nil)))

        XCTAssertEqual(error.message, IdpExceptions.illegalStateException(message: nil).errorMessage)
    }

    func testAStaleOrMissingNodeIsACallbackNotFoundStateError() {
        let stale: [Error] = [
            ActiveNodeError.staleNode,
            ActiveNodeError.noActiveNode,
            ActiveNodeError.notFound(id: "journey-1"),
            ActiveNodeError.reentrantLock,
        ]

        for error in stale {
            let mapped = map(error)
            XCTAssertEqual(mapped.code, ExternalIdpErrorCodes.callbackNotFound, "\(error)")
            XCTAssertEqual(type(of: mapped), "state", "\(error)")
        }
    }

    func testANodeWithoutTheCallbackIsACallbackNotFoundArgumentError() {
        let missing: [Error] = [
            ActiveNodeError.itemNotFound(type: "IdPCallback", index: 0),
            ExternalIdpHostApiError.argumentError("Callback at index 0 is not an IdPCallback"),
        ]

        for error in missing {
            let mapped = map(error)
            XCTAssertEqual(mapped.code, ExternalIdpErrorCodes.callbackNotFound, "\(error)")
            XCTAssertEqual(type(of: mapped), "argument", "\(error)")
        }
    }

    func testAnUnrecognisedFailureUsesTheOperationsDefaultCode() {
        struct Boom: Error {}

        let error = map(Boom(), defaultCode: ExternalIdpErrorCodes.configError)

        XCTAssertEqual(error.code, ExternalIdpErrorCodes.configError)
        XCTAssertEqual(type(of: error), "unknown")
    }

    func testAnIllegalStateFromTheSignInIsNotMistakenForAMissingCallback() {
        // The same kind of failure means "node not found" when it comes from the lookup.
        let fromSignIn = map(IdpSignInFailure.failed(.illegalStateException(message: "Authorization failed")))
        let fromLookup = map(ActiveNodeError.staleNode)

        XCTAssertEqual(fromSignIn.code, ExternalIdpErrorCodes.authorizeError)
        XCTAssertEqual(fromLookup.code, ExternalIdpErrorCodes.callbackNotFound)
    }
}
