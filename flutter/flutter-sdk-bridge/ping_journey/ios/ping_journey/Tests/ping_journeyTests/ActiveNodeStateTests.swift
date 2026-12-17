/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import XCTest
import PingJourney
import PingJourneyPlugin
import PingOrchestrate
import ping_core
@testable import ping_journey

/// Unit tests for `ActiveNodeState`: callback lookup by `{type, index}`, node replacement and
/// clearing, that `withItem`, `withLock`, `clear` and `startWith` all exclude each other, and that
/// entering the lock again from inside it throws instead of deadlocking.
final class ActiveNodeStateTests: XCTestCase {

    func testWithItemReturnsTheCallbackAtTheRequestedTypeAndIndex() async throws {
        let firstName = await makeCallback(NameCallback(), type: "NameCallback")
        let password = await makeCallback(PasswordCallback(), type: "PasswordCallback")
        let secondName = await makeCallback(NameCallback(), type: "NameCallback")
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [firstName, password, secondName]))

        let first = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { $0 as AnyObject }
        let second = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 1) { $0 as AnyObject }
        let pw = try await state.withItem(nodeSerial: state.serial, type: "PasswordCallback", index: 0) { $0 as AnyObject }

        XCTAssertTrue(first === firstName)
        XCTAssertTrue(second === secondName)
        XCTAssertTrue(pw === password)
    }

    func testWithItemReturnsTheBlocksResult() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        let result = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in "done" }

        XCTAssertEqual(result, "done")
    }

    func testWithItemThrowsNoActiveNodeWhenThereIsNoNode() async {
        let state = ActiveNodeState()

        do {
            _ = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in 0 }
            XCTFail("expected ActiveNodeError.noActiveNode")
        } catch ActiveNodeError.noActiveNode {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testWithItemThrowsItemNotFoundForAnUnknownTypeOrOutOfRangeIndex() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        for (type, index) in [("PasswordCallback", 0), ("NameCallback", 1), ("NameCallback", -1)] {
            do {
                _ = try await state.withItem(nodeSerial: state.serial, type: type, index: index) { _ in 0 }
                XCTFail("expected ActiveNodeError.itemNotFound for \(type) at \(index)")
            } catch ActiveNodeError.itemNotFound(let errorType, let errorIndex) {
                XCTAssertEqual(errorType, type)
                XCTAssertEqual(errorIndex, index)
            } catch {
                XCTFail("unexpected error: \(error)")
            }
        }
    }

    func testWithItemSkipsASiblingCallbackThatHasNoTypeInsteadOfFailingTheLookup() async throws {
        let name = await makeCallback(NameCallback(), type: "NameCallback")
        // Never initialized, so its JSON has no "type" to address it by.
        let untyped = PasswordCallback()
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [untyped, name]))

        let found = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { item in
            (item as? NameCallback) === name
        }
        XCTAssertTrue(found)

        // The typeless callback matches no type, so this is still a bad type/index pair.
        do {
            _ = try await state.withItem(nodeSerial: state.serial, type: "PasswordCallback", index: 0) { _ in 0 }
            XCTFail("expected ActiveNodeError.itemNotFound")
        } catch ActiveNodeError.itemNotFound {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testSetReplacesTheNodeSoLookupsSeeTheNewOne() async throws {
        let oldCallback = await makeCallback(NameCallback(), type: "NameCallback")
        let newCallback = await makeCallback(NameCallback(), type: "NameCallback")
        let state = ActiveNodeState()

        state.set(makeContinueNode(actions: [oldCallback]))
        state.set(makeContinueNode(actions: [newCallback]))

        let found = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { $0 as AnyObject }
        XCTAssertTrue(found === newCallback)
    }

    func testSetWithATerminalNodeLeavesNothingCached() async {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        state.set(SuccessNode(session: EmptySession()))

        XCTAssertNil(state.current)
    }

    func testClearDropsTheNode() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        try await state.clear()

        XCTAssertNil(state.current)
        do {
            _ = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in 0 }
            XCTFail("expected ActiveNodeError.noActiveNode")
        } catch ActiveNodeError.noActiveNode {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testClearWaitsForAnInFlightWithItemBeforeDroppingTheNode() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let recorder = Recorder()
        let entered = Gate()
        let release = Gate()

        let holder = Task {
            try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in
                await recorder.add("item-start")
                await entered.open()
                await release.wait()
                await recorder.add("item-end")
            }
        }
        await entered.wait()
        let waiter = Task {
            try await state.clear()
            await recorder.add("cleared")
        }

        try await Task.sleep(nanoseconds: 50_000_000)
        let whileHeld = await recorder.events
        XCTAssertEqual(whileHeld, ["item-start"])
        XCTAssertNotNil(state.current)

        await release.open()
        try await holder.value
        try await waiter.value
        let afterwards = await recorder.events
        XCTAssertEqual(afterwards, ["item-start", "item-end", "cleared"])
        XCTAssertNil(state.current)
    }

    func testStartWithCachesTheNodeItReturns() async throws {
        let state = ActiveNodeState()
        let started = makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")])

        let result = try await state.startWith { started }

        XCTAssertTrue((result as AnyObject) === started)
        XCTAssertTrue(state.current === started)
    }

    func testStartWithClosesTheNodeItReplacesAfterStartReturns() async throws {
        let previousCloses = CloseRecorder()
        let startedCloses = CloseRecorder()
        let previous = makeContinueNode(actions: [previousCloses])
        let started = makeContinueNode(actions: [startedCloses])
        let state = ActiveNodeState()
        state.set(previous)
        let events = Recorder()

        let result = try await state.startWith {
            // Still in use while the native start() is running.
            await events.add("closes-during-start=\(previousCloses.closeCount)")
            return started
        }

        XCTAssertTrue((result as AnyObject) === started)
        XCTAssertTrue(state.current === started)
        let recorded = await events.events
        XCTAssertEqual(recorded, ["closes-during-start=0"])
        XCTAssertEqual(previousCloses.closeCount, 1)
        XCTAssertEqual(startedCloses.closeCount, 0)
    }

    func testStartWithDoesNotCloseTheNodeWhenStartReturnsTheCachedOne() async throws {
        let closes = CloseRecorder()
        let node = makeContinueNode(actions: [closes])
        let state = ActiveNodeState()
        state.set(node)

        _ = try await state.startWith { node }

        XCTAssertEqual(closes.closeCount, 0)
        XCTAssertTrue(state.current === node)
    }

    func testStartWithRethrowsAndKeepsThePreviousNodeOpenWhenStartThrows() async throws {
        struct StartFailed: Error {}
        let closes = CloseRecorder()
        let previous = makeContinueNode(actions: [closes])
        let state = ActiveNodeState()
        state.set(previous)

        do {
            _ = try await state.startWith { throw StartFailed() }
            XCTFail("expected startWith to rethrow")
        } catch is StartFailed {
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        // A rejected resume or a failed start leaves the previous node in use, so it isn't closed.
        XCTAssertTrue(state.current === previous)
        XCTAssertEqual(closes.closeCount, 0)
    }

    func testStartWithWaitsForAnInFlightWithItemBeforeReplacingTheNode() async throws {
        let oldCallback = await makeCallback(NameCallback(), type: "NameCallback")
        let newNode = makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")])
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [oldCallback]))
        let recorder = Recorder()
        let entered = Gate()
        let release = Gate()

        let holder = Task {
            try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { item in
                await recorder.add("item-start")
                await entered.open()
                await release.wait()
                // Still the old callback: the restart hasn't replaced the node under us.
                XCTAssertTrue((item as AnyObject) === oldCallback)
                await recorder.add("item-end")
            }
        }
        await entered.wait()
        let waiter = Task {
            try await state.startWith {
                await recorder.add("start")
                return newNode
            }
        }

        try await Task.sleep(nanoseconds: 50_000_000)
        let whileHeld = await recorder.events
        XCTAssertEqual(whileHeld, ["item-start"])

        await release.open()
        try await holder.value
        _ = try await waiter.value
        let afterwards = await recorder.events
        XCTAssertEqual(afterwards, ["item-start", "item-end", "start"])
        XCTAssertTrue(state.current === newNode)
    }

    func testWithItemExcludesAConcurrentWithLockUntilTheBlockFinishes() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let recorder = Recorder()
        let entered = Gate()
        let release = Gate()

        let holder = Task {
            try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in
                await recorder.add("item-start")
                await entered.open()
                await release.wait()
                await recorder.add("item-end")
            }
        }
        await entered.wait()
        let waiter = Task {
            try await state.withLock { await recorder.add("lock") }
        }

        try await Task.sleep(nanoseconds: 50_000_000)
        let whileHeld = await recorder.events
        XCTAssertEqual(whileHeld, ["item-start"])

        await release.open()
        try await holder.value
        try await waiter.value
        let afterwards = await recorder.events
        XCTAssertEqual(afterwards, ["item-start", "item-end", "lock"])
    }

    // --- Node serial -------------------------------------------------------------------------

    func testSerialStartsAtZeroAndEverySetAssignsANewIncreasingOne() async throws {
        let state = ActiveNodeState()
        XCTAssertEqual(state.serial, 0)

        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let first = state.serial
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let second = state.serial
        // A terminal node caches nothing but still moves the serial on, so a callback from the node
        // before it can't match whatever comes next.
        state.set(SuccessNode(session: EmptySession()))
        let third = state.serial

        XCTAssertEqual(first, 1)
        XCTAssertGreaterThan(second, first)
        XCTAssertGreaterThan(third, second)
    }

    func testRequireSerialAcceptsTheCurrentSerialAndRejectsAnyOther() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let first = state.serial
        try state.requireSerial(first)

        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        // The serial Dart sends for a node it built without one is -1; native never assigns it.
        for stale in [first, state.serial + 1, -1] {
            XCTAssertThrowsError(try state.requireSerial(stale)) { error in
                guard case ActiveNodeError.staleNode = error else {
                    return XCTFail("expected ActiveNodeError.staleNode, got \(error)")
                }
            }
        }
        XCTAssertNoThrow(try state.requireSerial(state.serial))
    }

    func testWithItemRejectsASerialThatIsNoLongerCurrent() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let staleSerial = state.serial
        // The Journey moves on: a later node holds a callback of the same type at the same index.
        let later = await makeCallback(NameCallback(), type: "NameCallback")
        state.set(makeContinueNode(actions: [later]))

        do {
            _ = try await state.withItem(nodeSerial: staleSerial, type: "NameCallback", index: 0) { _ in 0 }
            XCTFail("expected ActiveNodeError.staleNode")
        } catch ActiveNodeError.staleNode {
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        // The current node is still reachable with its own serial.
        let found = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { $0 as AnyObject }
        XCTAssertTrue(found === later)
    }

    func testAStaleSerialIsReportedAsStaleEvenWhenTheItemWouldNotBeFound() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let staleSerial = state.serial
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        do {
            _ = try await state.withItem(nodeSerial: staleSerial, type: "PasswordCallback", index: 3) { _ in 0 }
            XCTFail("expected ActiveNodeError.staleNode")
        } catch ActiveNodeError.staleNode {
            // Not itemNotFound: which node the caller means is checked before the item.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testStartWithMovesTheSerialOnSoCallbacksFromBeforeARestartAreRejected() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let beforeRestart = state.serial
        let restarted = makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")])

        _ = try await state.startWith { restarted }

        XCTAssertGreaterThan(state.serial, beforeRestart)
        do {
            _ = try await state.withItem(nodeSerial: beforeRestart, type: "NameCallback", index: 0) { _ in 0 }
            XCTFail("expected ActiveNodeError.staleNode")
        } catch ActiveNodeError.staleNode {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testStartWithHandsBackTheNodeTogetherWithTheSerialItWasCachedUnder() async throws {
        let state = ActiveNodeState()
        let started = makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")])

        let (node, serial) = try await state.startWith({ started }, mapped: { node, serial in
            (node as AnyObject, serial)
        })

        XCTAssertTrue(node === started)
        XCTAssertEqual(serial, state.serial)
        let found = try await state.withItem(nodeSerial: serial, type: "NameCallback", index: 0) { _ in "reached" }
        XCTAssertEqual(found, "reached")
    }

    func testACallQueuedBehindNextIsJudgedAgainstTheNodeNextProduced() async throws {
        // The add-on call arrives while a next() is in flight. Its serial was valid when the call
        // was made, but by the time it gets the lock the node has moved on, so it must be rejected
        // rather than run on the new node. This is the race a Dart-side check can't close.
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let serialOfCaller = state.serial
        let successor = makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")])
        let nextHoldsLock = Gate()
        let finishNext = Gate()
        let recorder = Recorder()

        let next = Task {
            try await state.withLock {
                await nextHoldsLock.open()
                await finishNext.wait()
                state.set(successor)
            }
        }
        await nextHoldsLock.wait()
        let queued = Task { () -> Error? in
            do {
                _ = try await state.withItem(nodeSerial: serialOfCaller, type: "NameCallback", index: 0) { _ in
                    await recorder.add("ran-on-a-node")
                }
                return nil
            } catch {
                return error
            }
        }

        try await Task.sleep(nanoseconds: 50_000_000)
        let whileHeld = await recorder.events
        XCTAssertEqual(whileHeld, [], "the call waits for the lock next() holds")

        await finishNext.open()
        try await next.value
        let outcome = await queued.value
        guard case ActiveNodeError.staleNode? = outcome else {
            return XCTFail("expected ActiveNodeError.staleNode, got \(String(describing: outcome))")
        }
        let afterwards = await recorder.events
        XCTAssertEqual(afterwards, [], "the block must not run on the node next() produced")
    }

    // --- Reentrancy --------------------------------------------------------------------------

    func testWithItemInsideWithItemThrowsInsteadOfDeadlocking() async throws {
        try await assertReentryRejected { state in
            _ = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in 0 }
        }
    }

    func testWithLockInsideWithItemThrowsInsteadOfDeadlocking() async throws {
        try await assertReentryRejected { state in
            try await state.withLock { 0 }
        }
    }

    func testClearInsideWithItemThrowsInsteadOfDeadlocking() async throws {
        try await assertReentryRejected { state in
            try await state.clear()
        }
    }

    func testStartWithInsideWithItemThrowsInsteadOfDeadlocking() async throws {
        let spare = makeContinueNode(actions: [])
        try await assertReentryRejected { state in
            _ = try await state.startWith { spare }
        }
    }

    func testWithItemInsideWithLockThrowsInsteadOfDeadlocking() async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        do {
            _ = try await state.withLock {
                try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in 0 }
            }
            XCTFail("expected ActiveNodeError.reentrantLock")
        } catch ActiveNodeError.reentrantLock {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testHoldingOneStatesLockDoesNotBlockUsingAnothers() async throws {
        let first = ActiveNodeState()
        first.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let second = ActiveNodeState()
        second.set(makeContinueNode(actions: [await makeCallback(PasswordCallback(), type: "PasswordCallback")]))

        let result = try await first.withItem(nodeSerial: first.serial, type: "NameCallback", index: 0) { _ in
            try await second.withItem(nodeSerial: second.serial, type: "PasswordCallback", index: 0) { _ in "both" }
        }

        XCTAssertEqual(result, "both")
    }

    func testReEnteringTheFirstStateIsStillCaughtWhileHoldingTwo() async throws {
        let first = ActiveNodeState()
        first.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))
        let second = ActiveNodeState()
        second.set(makeContinueNode(actions: [await makeCallback(PasswordCallback(), type: "PasswordCallback")]))

        do {
            _ = try await first.withItem(nodeSerial: first.serial, type: "NameCallback", index: 0) { _ in
                try await second.withItem(nodeSerial: second.serial, type: "PasswordCallback", index: 0) { _ in
                    try await first.withItem(nodeSerial: first.serial, type: "NameCallback", index: 0) { _ in 0 }
                }
            }
            XCTFail("expected ActiveNodeError.reentrantLock")
        } catch ActiveNodeError.reentrantLock {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    /// Runs `reenter` from inside a `withItem` body on a fresh state and asserts it is rejected
    /// with `reentrantLock`, then that the lock still works afterwards.
    private func assertReentryRejected(
        _ reenter: @escaping @Sendable (ActiveNodeState) async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let state = ActiveNodeState()
        state.set(makeContinueNode(actions: [await makeCallback(NameCallback(), type: "NameCallback")]))

        do {
            try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in try await reenter(state) }
            XCTFail("expected ActiveNodeError.reentrantLock", file: file, line: line)
        } catch ActiveNodeError.reentrantLock {
            // expected
        } catch {
            XCTFail("unexpected error: \(error)", file: file, line: line)
        }

        // The rejected call must not have wedged the lock.
        let ok = try await state.withItem(nodeSerial: state.serial, type: "NameCallback", index: 0) { _ in "ok" }
        XCTAssertEqual(ok, "ok", file: file, line: line)
    }

    // --- Helpers -----------------------------------------------------------------------------

    private func makeContinueNode(actions: [any Action]) -> ContinueNode {
        let workflow = Workflow.createWorkflow()
        let context = FlowContext(flowContext: SharedContext())
        return ContinueNode(context: context, workflow: workflow, input: [:], actions: actions)
    }

    private func makeCallback<T: AbstractCallback>(_ callback: T, type: String) async -> T {
        _ = await callback.initialize(with: ["type": type])
        return callback
    }
}

/// A `Closeable` action that counts how often it was closed, so a test can observe
/// `ContinueNode.close()`, which closes every `Closeable` action of the node.
private final class CloseRecorder: Action, Closeable, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var closeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func close() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private actor Recorder {
    private(set) var events: [String] = []

    func add(_ event: String) {
        events.append(event)
    }
}

private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}
