/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation
import PingJourney
import PingJourneyPlugin
import PingOrchestrate

/// How a native callback is addressed on the wire: by its server-registered `"type"` and its
/// 0-based position among callbacks of that same type in the node. Shared by the value applier and
/// the active-node lookup, so the two can't drift.
enum JourneyCallbackLookup {
    /// The server-registered `"type"` string from `AbstractCallback.json`, stable across
    /// release-build symbol stripping — unlike `String(describing: type(of:))`, which reflects the
    /// Swift runtime type name and isn't a wire-format guarantee.
    static func callbackType(_ callback: any Callback) throws -> String {
        guard let type = callbackTypeOrNil(callback) else {
            throw JourneyHostApiError.callbackApply("Callback is missing a \"type\" field: \(callback)")
        }
        return type
    }

    /// Like `callbackType`, but `nil` instead of throwing when the callback has no `"type"`.
    private static func callbackTypeOrNil(_ callback: any Callback) -> String? {
        (callback as? AbstractCallback)?.json[JourneyConstants.type] as? String
    }

    /// The `index`th callback of `type` in `node`, or `nil` if there is none.
    ///
    /// A sibling callback with no `"type"` can't match any `type`, so it is skipped rather than
    /// failing the lookup for unrelated callbacks. (The node mapper rejects such a node before Dart
    /// ever sees it, so this only matters if one is already cached.)
    static func find(in node: ContinueNode, type: String, index: Int) -> (any Callback)? {
        let matching = node.callbacks.filter { callbackTypeOrNil($0) == type }
        guard index >= 0, index < matching.count else { return nil }
        return matching[index]
    }
}
