/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation
import PingOrchestrate
import ping_core

/// The most recent `ContinueNode` of one Journey, plus the lock that serializes work on it.
///
/// Owned by `JourneyHandle`, so its lifetime is the handle's. A double-submitted `next()` can't
/// race two callback applications, and an add-on operation reached through
/// `JourneyHandle.withItem` can't race a `next()`, because both run on the same serializer.
///
/// The lock is not reentrant, and entering it again from inside an operation already running under
/// it would wait on itself forever. Every entry point checks for that and throws
/// `ActiveNodeError.reentrantLock` instead. The check follows the task's task-locals, so it catches
/// a nested call made from the same task (or a child task it started), not a call made from an
/// unrelated task, which simply waits its turn.
///
/// Every `set` also assigns the cached node a new `serial`, which goes to Dart with the node. An
/// add-on's callback hands it back to `withItem`, which rejects a serial that is no longer current,
/// so a callback from an earlier node can't act on a later one that happens to hold a callback of
/// the same type at the same index.
///
/// Kept separate from `JourneyHandle` so it can be unit-tested without building a native `Journey`.
final class ActiveNodeState: @unchecked Sendable {
    /// `KeyedSerialExecutor` serializes per key; a state serves one Journey, so every call uses
    /// this one key.
    private static let serializerKey = "activeNode"

    private let lock = NSLock()
    private var node: ContinueNode?
    private var currentSerial: Int64 = 0
    private let serializer = KeyedSerialExecutor()

    /// The current node, or `nil` if the Journey hasn't started or last returned a terminal node.
    var current: ContinueNode? {
        lock.lock()
        defer { lock.unlock() }
        return node
    }

    /// The serial of the most recently cached node: strictly increasing, starting at 1 for the
    /// first node, so `0` means nothing has been cached yet. Read it from work running on the
    /// serializer if it has to match `current`.
    var serial: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return currentSerial
    }

    /// Caches `next` if it is a `ContinueNode`; any other node type leaves nothing cached. Either
    /// way a new `serial` is assigned, so a caller still holding the previous node's serial is
    /// rejected by `withItem`.
    ///
    /// Does not run on the serializer and does not close the node it replaces. After `next()` that
    /// is already done (the native `Workflow.next` closes the node it advances from); a restart is
    /// different, because the native `start()` doesn't know about the previous node, so `startWith`
    /// closes it itself. Call this only from work already running on the serializer: inside
    /// `withLock`, or through `startWith`.
    func set(_ next: Node) {
        lock.lock()
        defer { lock.unlock() }
        node = next as? ContinueNode
        currentSerial += 1
    }

    /// Drops the cached node, closing it so its `Closeable` actions can release resources.
    ///
    /// Runs on the serializer, so it waits for an in-flight `withItem` or `next()` instead of
    /// closing the node out from under it.
    ///
    /// - Throws: `ActiveNodeError.reentrantLock` if called from inside an operation already holding
    ///   this lock.
    func clear() async throws {
        try await serialized { [self] in
            lock.lock()
            let old = node
            node = nil
            lock.unlock()
            old?.close()
        }
    }

    /// Runs `start` on the serializer and caches the node it returns, so a Journey restart can't
    /// swap the node while an add-on operation or `next()` is using the previous one.
    ///
    /// Once the new node is cached, the node it replaces is closed so its `Closeable` actions can
    /// release resources. The native `start()` doesn't do this (only `next()` closes the node it
    /// advances from), so without it a restart would leave the old node open.
    ///
    /// If `start` throws, nothing is cached or closed and the previous node is left in place, and
    /// the error is rethrown.
    ///
    /// - Throws: whatever `start` throws; `ActiveNodeError.reentrantLock` if called from inside an
    ///   operation already holding this lock.
    func startWith(_ start: @escaping @Sendable () async throws -> Node) async throws -> Node {
        try await startWith(start) { started, _ in started }
    }

    /// Like `startWith(_:)`, but also runs `mapped` with the new node and the serial it was cached
    /// under, still on the serializer, and returns its result. That is how a caller gets a node and
    /// its serial as a consistent pair: reading `serial` after the call returns could see a later
    /// node's.
    func startWith<T: Sendable>(
        _ start: @escaping @Sendable () async throws -> Node,
        mapped: @escaping @Sendable (_ node: Node, _ serial: Int64) -> T
    ) async throws -> T {
        try await serialized { [self] in
            let previous = current
            let started = try await start()
            set(started)
            if let previous, previous !== (started as? ContinueNode) {
                previous.close()
            }
            return mapped(started, serial)
        }
    }

    /// Runs `operation` on the serializer; `next()` runs inside this.
    ///
    /// - Throws: `ActiveNodeError.reentrantLock` if called from inside an operation already holding
    ///   this lock.
    func withLock<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await serialized(operation)
    }

    /// Rejects a caller that means a node other than the current one: it passes only if
    /// `nodeSerial` is the `serial` of the node cached right now.
    ///
    /// This is what stops a second submit of a node that has already been submitted, or a callback
    /// from an earlier node, from being applied to whichever node is current. Used by `withItem`
    /// and by `next()`. Call it from work running on the serializer, so the serial can't move
    /// between the check and the work it guards.
    ///
    /// - Throws: `ActiveNodeError.staleNode` if `nodeSerial` is not the current node's serial.
    func requireSerial(_ nodeSerial: Int64) throws {
        guard nodeSerial == serial else { throw ActiveNodeError.staleNode }
    }

    /// Runs `body` with the callback at `type` / `index` of the node identified by `nodeSerial`, on
    /// the serializer.
    ///
    /// - Throws: `ActiveNodeError.noActiveNode` if there is no current node;
    ///   `ActiveNodeError.staleNode` if `nodeSerial` is not the current node's `serial` (the caller
    ///   means a node that is no longer active);
    ///   `ActiveNodeError.itemNotFound` if the node has no callback at `type` / `index`;
    ///   `ActiveNodeError.reentrantLock` if called from inside an operation already holding this
    ///   lock.
    func withItem<T: Sendable>(
        nodeSerial: Int64,
        type: String,
        index: Int,
        _ body: @escaping @Sendable (_ item: Any) async throws -> T
    ) async throws -> T {
        try await serialized { [self] in
            guard let node = current else { throw ActiveNodeError.noActiveNode }
            try requireSerial(nodeSerial)
            guard let callback = JourneyCallbackLookup.find(in: node, type: type, index: index) else {
                throw ActiveNodeError.itemNotFound(type: type, index: index)
            }
            return try await body(callback)
        }
    }

    /// Runs `operation` on the serializer with this state recorded in a task-local, so a nested
    /// entry from inside `operation` is rejected up front instead of deadlocking on the serializer.
    ///
    /// The task-local is a set rather than a single state, so holding one Journey's lock while
    /// using another's still works, and re-entering the first one is still caught.
    private func serialized<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let id = ObjectIdentifier(self)
        let held = HeldLocks.states
        guard !held.contains(id) else { throw ActiveNodeError.reentrantLock }
        return try await serializer.run(key: Self.serializerKey) {
            try await HeldLocks.$states.withValue(held.union([id])) {
                try await operation()
            }
        }
    }
}

/// The states whose serializer the current task is running under. Task-locals are inherited by the
/// child tasks `KeyedSerialExecutor` creates, so the value set around `operation` is what a nested
/// call from inside it reads.
private enum HeldLocks {
    @TaskLocal static var states: Set<ObjectIdentifier> = []
}
