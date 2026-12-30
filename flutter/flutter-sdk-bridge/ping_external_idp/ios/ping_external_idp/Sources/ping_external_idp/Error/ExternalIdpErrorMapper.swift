/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation
import PingExternalIdP
import ping_core

/// Errors the bridge itself throws, before ever reaching a provider's sign-in.
enum ExternalIdpHostApiError: Error, CustomStringConvertible {
    case argumentError(String)

    /// Plain message text, rather than Swift's default enum-case reflection.
    var description: String {
        switch self {
        case .argumentError(let message):
            return message
        }
    }
}

/// How a provider's sign-in ended when it did not succeed, thrown out of the node lock so the
/// mapper can tell it apart from a failure to find the callback.
enum IdpSignInFailure: Error {
    /// The user dismissed the provider's sign-in.
    case cancelled
    /// The sign-in failed. [IdpExceptions] is what the native callback reports.
    case failed(IdpExceptions)
}

/// Classifies a native failure into a Pigeon `PigeonError` carrying a stable per-operation `code`
/// plus a small `type` classification in `details`, surfaced to Dart as `PingException.type`.
/// Mirrors the Android mapper and the sibling modules' mappers.
///
/// Two kinds of failure reach it. A failure to find the callback (an unknown journey, a node the
/// journey has moved on from, no callback at the index) maps to `EXTERNAL_IDP_CALLBACK_NOT_FOUND`.
/// A failure of the sign-in itself, thrown as ``IdpSignInFailure``, maps by what the native
/// callback reported.
enum ExternalIdpErrorMapper {
    /// Wraps any caught `Error` as a classified `PigeonError`, unless it already is one.
    ///
    /// `defaultCode` is the code for a failure that matches nothing more specific.
    static func from(_ error: Error, defaultCode: String) -> PigeonError {
        if let pigeonError = error as? PigeonError { return pigeonError }
        switch error {
        case IdpSignInFailure.cancelled:
            return cancelledError(message: "The user cancelled the provider's sign-in.")
        case IdpSignInFailure.failed(let exception):
            return from(exception)
        case ActiveNodeError.noActiveNode, ActiveNodeError.staleNode, ActiveNodeError.notFound,
             ActiveNodeError.reentrantLock:
            return PigeonError(
                code: ExternalIdpErrorCodes.callbackNotFound,
                message: plainErrorMessage(for: error),
                details: "state"
            )
        case ActiveNodeError.itemNotFound, ExternalIdpHostApiError.argumentError:
            return PigeonError(
                code: ExternalIdpErrorCodes.callbackNotFound,
                message: plainErrorMessage(for: error),
                details: "argument"
            )
        default:
            return PigeonError(code: defaultCode, message: plainErrorMessage(for: error), details: "unknown")
        }
    }

    /// Classifies what the native `IdpCallback.authorize` reported.
    static func from(_ exception: IdpExceptions) -> PigeonError {
        let message = messageOf(exception)
        switch exception {
        case .idpCanceledException:
            return cancelledError(message: message)
        case .unsupportedIdpException:
            return PigeonError(code: ExternalIdpErrorCodes.unsupportedProvider, message: message, details: "unsupported")
        case .illegalArgumentException:
            return PigeonError(code: ExternalIdpErrorCodes.configError, message: message, details: "argument")
        case .illegalStateException:
            return PigeonError(code: ExternalIdpErrorCodes.authorizeError, message: message, details: "unknown")
        }
    }

    private static func cancelledError(message: String) -> PigeonError {
        PigeonError(code: ExternalIdpErrorCodes.cancelled, message: message, details: "cancelled")
    }

    /// The exception's own message, without the case-name prefix its `errorDescription` adds.
    static func messageOf(_ exception: IdpExceptions) -> String {
        switch exception {
        case .unsupportedIdpException(let message),
             .illegalArgumentException(let message),
             .illegalStateException(let message),
             .idpCanceledException(let message):
            if let message, !message.isEmpty { return message }
            return exception.errorMessage
        }
    }
}

/// Plain message text for an arbitrary caught `Error`, preferring `LocalizedError.errorDescription`
/// over `String(describing:)` — which for a Swift enum with associated values dumps the
/// case/argument reflection rather than clean text.
///
/// An error that conforms to `CustomStringConvertible` uses its own `description`; any other falls
/// back to `localizedDescription`.
func plainErrorMessage(for error: Error) -> String {
    if let localizedError = error as? LocalizedError, let description = localizedError.errorDescription {
        return description
    }
    if let described = error as? CustomStringConvertible {
        return described.description
    }
    return error.localizedDescription
}
