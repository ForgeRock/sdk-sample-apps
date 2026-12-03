/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation

/// Validates the resume URI Dart hands to `resume()` before it reaches the native SDK, so a
/// malformed link fails with a typed `argument` error on both platforms instead of whatever the
/// native SDK happens to do with it (Android silently starts a normal request).
enum JourneyResumeUri {
    private static let suspendedId = "suspendedId"

    /// Returns the parsed URL, or throws `JourneyHostApiError.argument` if [raw] is empty,
    /// malformed, or carries no `suspendedId` query parameter.
    static func validated(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw JourneyHostApiError.argument("Resume URI is empty")
        }
        guard let url = URL(string: trimmed),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw JourneyHostApiError.argument("Resume URI is malformed")
        }
        let id = components.queryItems?.first(where: { $0.name == suspendedId })?.value
        guard let id, !id.isEmpty else {
            throw JourneyHostApiError.argument("Resume URI is missing the \(suspendedId) parameter")
        }
        return url
    }
}
