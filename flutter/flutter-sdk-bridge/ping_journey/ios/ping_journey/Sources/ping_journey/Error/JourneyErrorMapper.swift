/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation
import PingJourney
import PingOidc
import ping_core

/// Classifies a native failure into a Pigeon `FlutterError` carrying a stable per-operation
/// `code` plus a small `type` classification in `details`, surfaced to Dart as
/// `PingException.type` (see `JourneyClient._guard`).
///
/// Native `Journey.start()`/`ContinueNode.next()` never throw — failure is always a returned
/// `FailureNode`/`ErrorNode`, already handled by `JourneyNodeMapper` — so this mapper only needs
/// to classify `OidcError` (from `getSession`'s `Result.failure`) and the handful of error types
/// the bridge itself throws (`JourneyHostApiError`).
enum JourneyErrorMapper {
    /// Wraps any caught `Error` as a classified `PigeonError`, unless it already is one.
    ///
    /// `PigeonError` (Pigeon's own `Error`-conforming type, defined in `Messages.g.swift`) is used
    /// here rather than Flutter's `FlutterError` — the latter is an Objective-C bridged class that
    /// does not conform to Swift's `Error` protocol, so it cannot satisfy `Result<T, Error>`.
    /// Pigeon's generated `wrapError` recognizes `PigeonError` and forwards its
    /// `code`/`message`/`details` to Dart identically to `FlutterError`.
    static func from(_ code: String, _ error: Error) -> PigeonError {
        if let pigeonError = error as? PigeonError { return pigeonError }
        if let oidcError = error as? OidcError { return from(code, oidcError) }
        let type: String
        switch error {
        // `staleNode`: a submit (or add-on call) for a node the Journey has already moved on from.
        // Kotlin reports the same case as an IllegalStateException -> "state".
        case JourneyHostApiError.journeyNotFound, JourneyHostApiError.stateError,
             ActiveNodeError.staleNode:
            type = "state"
        case JourneyHostApiError.callbackApply, JourneyHostApiError.argument:
            type = "argument"
        case JourneyHostApiError.unsupported:
            // Matches Kotlin's UnsupportedOperationException -> "unsupported" mapping for the
            // same logical case (an unmapped callback type reaching value application).
            type = "unsupported"
        default:
            type = "unknown"
        }
        return PigeonError(code: code, message: plainErrorMessage(for: error), details: type)
    }

    /// Classifies an `OidcError` value (not caught via `throws` — returned via `Result.failure`).
    static func from(_ code: String, _ error: OidcError) -> PigeonError {
        let type: String
        switch error {
        case .authorizeError: type = "auth"
        case .networkError: type = "network"
        case .apiError: type = "exchange"
        // Neither a usable `discoveryEndpoint` nor `openId`: a caller error.
        case .configurationError: type = "argument"
        case .unknown: type = "unknown"
        }
        return PigeonError(code: code, message: error.errorMessage, details: type)
    }
}

/// Plain message text for an arbitrary caught `Error`, preferring `LocalizedError.errorDescription`
/// (e.g. the native SDK's `ApiError`) and `CustomStringConvertible.description` (e.g.
/// `JourneyHostApiError`'s own plain-message case payload) over `String(describing:)` — which for a
/// Swift enum with associated values dumps the case/argument reflection (e.g.
/// `stateError("No active ContinueNode found...")`) rather than clean text — and over
/// `localizedDescription`, which for a plain custom `Error` falls back to a generic bridged
/// `NSError` description rather than anything the error type itself provides.
func plainErrorMessage(for error: Error) -> String {
    if let localizedError = error as? LocalizedError, let description = localizedError.errorDescription {
        return description
    }
    if let describable = error as? CustomStringConvertible {
        return describable.description
    }
    return error.localizedDescription
}
