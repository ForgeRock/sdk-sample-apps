/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation

/// A `NativeHandle` that lets an add-on plugin (device profile, binding, FIDO, ...) reach an item of
/// the handle's current node — a Journey callback or a DaVinci collector — without depending on the
/// module that owns the handle or on its SDK types.
///
/// Declared here, in `ping_core`, for the same reason as `OidcConfigHandle`: the contract uses only
/// primitives and `Any`. The owning module's handle (`ping_journey`'s `JourneyHandle`, ...)
/// conforms to it; an add-on resolves the handle by id from the matching `CoreRuntime` registry,
/// casts it to this protocol, and casts the item to the native type it owns.
public protocol ActiveNodeAccess: NativeHandle {
    /// Runs `body` with the item identified by `type` and `index` of the node identified by
    /// `nodeSerial`, while holding the same lock that serializes `next()` for this handle. An
    /// operation in progress therefore can't race a submit on the same item.
    ///
    /// `nodeSerial` is how a caller says *which* node it means. The handle assigns a new serial each
    /// time it caches a node and sends it to Dart with the node, so an add-on's callback can hand it
    /// back here. If the handle has moved on since (a `next()` or a restart), the call is rejected
    /// instead of being applied to whichever node is current now. The check happens under the lock,
    /// so it also catches a `next()` that was already in flight.
    ///
    /// The item is only valid inside `body`: every `next()` replaces the node, so never keep a
    /// reference to it. The lock is not reentrant: calling `withItem` on the same handle from
    /// inside `body` throws `ActiveNodeError.reentrantLock` instead of deadlocking. `body` must
    /// also not wait on `next()` for the same handle: that runs separately, waits for the lock
    /// `body` holds, and can't be detected as reentry.
    ///
    /// - Parameters:
    ///   - nodeSerial: the serial the handle sent with the node the item belongs to.
    ///   - type: the server-registered type string, as sent in the wire message's `type`.
    ///   - index: the item's 0-based index, as the owning module put it on the wire. What it counts
    ///     is that module's convention: a Journey counts among callbacks of the same `type`, while
    ///     DaVinci's collector index counts across the whole node regardless of type.
    /// - Throws: `ActiveNodeError.noActiveNode` if the handle has no active node;
    ///   `ActiveNodeError.staleNode` if `nodeSerial` is not the active node's serial;
    ///   `ActiveNodeError.itemNotFound` if the node has no item at `type` / `index`;
    ///   `ActiveNodeError.reentrantLock` if called from inside an operation already holding the lock.
    func withItem<T: Sendable>(
        nodeSerial: Int64,
        type: String,
        index: Int,
        _ body: @escaping @Sendable (_ item: Any) async throws -> T
    ) async throws -> T
}

/// Failures of `ActiveNodeAccess` and its lookup. Defined here so an add-on can classify them
/// without depending on the module that owns the handle.
public enum ActiveNodeError: Error, CustomStringConvertible {
    /// No handle with an `ActiveNodeAccess` conformance is registered under the id.
    case notFound(id: String)
    /// The handle has no current node.
    case noActiveNode
    /// The caller means a node that is no longer the active one: the handle has moved on (a
    /// `next()` or a restart) since it handed out that node's serial. Raised for an add-on call
    /// from a callback of an earlier node, and for a second submit of a node that was already
    /// submitted.
    case staleNode
    /// The current node has no item at the requested type and index.
    case itemNotFound(type: String, index: Int)
    /// The lock was entered again from inside an operation already holding it, which would wait on
    /// itself forever.
    case reentrantLock

    public var description: String {
        switch self {
        case .notFound(let id):
            return "Active node instance not found for id=\(id)"
        case .noActiveNode:
            return "No active ContinueNode"
        case .staleNode:
            return "The node is no longer active: the Journey has moved on since it was handed out"
        case .itemNotFound(let type, let index):
            return "No active item found for type \(type) at index \(index)"
        case .reentrantLock:
            return "The active node's lock is not reentrant: it was entered again from inside an "
                + "operation already holding it"
        }
    }
}

extension Registry {
    /// Resolves `id` to an `ActiveNodeAccess`, or throws `ActiveNodeError.notFound` when it is
    /// unknown or its handle doesn't support item access — the same failure an add-on would see if
    /// the owning module weren't installed.
    public func requireActiveNode(_ id: String) async throws -> ActiveNodeAccess {
        guard let access = await resolve(id) as? ActiveNodeAccess else {
            throw ActiveNodeError.notFound(id: id)
        }
        return access
    }
}
