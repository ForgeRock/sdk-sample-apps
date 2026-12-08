/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.journey

import android.util.Log
import com.pingidentity.journey.callback.NameCallback
import com.pingidentity.journey.callback.PasswordCallback
import com.pingidentity.journey.plugin.AbstractCallback
import com.pingidentity.journey.plugin.Callback
import com.pingidentity.orchestrate.Action
import com.pingidentity.orchestrate.ContinueNode
import com.pingidentity.orchestrate.EmptySession
import com.pingidentity.orchestrate.SuccessNode
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.doThrow
import org.mockito.Mockito.mock
import org.mockito.Mockito.mockStatic
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

/**
 * Unit tests for [ActiveNodeState]: callback lookup by `{type, index}`, node replacement and
 * clearing, and that [ActiveNodeState.withItem], [ActiveNodeState.withLock],
 * [ActiveNodeState.clear] and [ActiveNodeState.startWith] all exclude each other, and that
 * entering the lock again from inside it throws instead of deadlocking.
 */
/** The serial Dart sends for a node it built without one; native never assigns it. */
private const val ContinueNodeUnknownSerial = -1L

class ActiveNodeStateTest {

    private fun <T : Callback> T.withType(type: String): T {
        (this as AbstractCallback).init(buildJsonObject { put("type", type) })
        return this
    }

    private fun mockNode(vararg callbacks: Callback): ContinueNode {
        val node = mock(ContinueNode::class.java)
        `when`(node.actions).thenReturn(callbacks.map { it as Action })
        return node
    }

    @Test
    fun `withItem returns the callback at the requested type and index`() = runBlocking {
        val firstName = NameCallback().withType("NameCallback")
        val password = PasswordCallback().withType("PasswordCallback")
        val secondName = NameCallback().withType("NameCallback")
        val state = ActiveNodeState().apply { set(mockNode(firstName, password, secondName)) }

        val first = state.withItem(state.serial, "NameCallback", 0) { it }
        val second = state.withItem(state.serial, "NameCallback", 1) { it }
        val pw = state.withItem(state.serial, "PasswordCallback", 0) { it }

        assertSame(firstName, first)
        assertSame(secondName, second)
        assertSame(password, pw)
    }

    @Test
    fun `withItem returns the block's result`() = runBlocking {
        val state = ActiveNodeState().apply {
            set(mockNode(NameCallback().withType("NameCallback")))
        }

        assertEquals("done", state.withItem(state.serial, "NameCallback", 0) { "done" })
    }

    @Test
    fun `withItem throws IllegalStateException when there is no node`() {
        val state = ActiveNodeState()

        assertFailsWith<IllegalStateException> {
            runBlocking { state.withItem(state.serial, "NameCallback", 0) { it } }
        }
    }

    @Test
    fun `withItem throws IllegalArgumentException for an unknown type or out of range index`() {
        val state = ActiveNodeState().apply {
            set(mockNode(NameCallback().withType("NameCallback")))
        }

        assertFailsWith<IllegalArgumentException> {
            runBlocking { state.withItem(state.serial, "PasswordCallback", 0) { it } }
        }
        assertFailsWith<IllegalArgumentException> {
            runBlocking { state.withItem(state.serial, "NameCallback", 1) { it } }
        }
    }

    @Test
    fun `serial starts at zero and every set assigns a new, increasing one`() {
        val state = ActiveNodeState()
        assertEquals(0L, state.serial)

        state.set(mockNode(NameCallback().withType("NameCallback")))
        val first = state.serial
        state.set(mockNode(NameCallback().withType("NameCallback")))
        val second = state.serial
        // A terminal node caches nothing but still moves the serial on, so a callback from the node
        // before it can't match whatever comes next.
        state.set(SuccessNode(session = EmptySession))
        val third = state.serial

        assertEquals(1L, first)
        assertTrue(second > first)
        assertTrue(third > second)
    }

    @Test
    fun `requireSerial accepts the current serial and rejects any other`() {
        val state = ActiveNodeState()
        state.set(mockNode(NameCallback().withType("NameCallback")))
        val first = state.serial
        state.requireSerial(first) // does not throw

        state.set(mockNode(NameCallback().withType("NameCallback")))

        val stale = assertFailsWith<IllegalStateException> { state.requireSerial(first) }
        assertTrue(stale.message!!.contains("no longer active"))
        state.requireSerial(state.serial)
        assertFailsWith<IllegalStateException> { state.requireSerial(state.serial + 1) }
        assertFailsWith<IllegalStateException> { state.requireSerial(ContinueNodeUnknownSerial) }
    }

    @Test
    fun `withItem rejects a serial that is no longer current`() = runBlocking<Unit> {
        val state = ActiveNodeState()
        state.set(mockNode(NameCallback().withType("NameCallback")))
        val staleSerial = state.serial
        // The Journey moves on: a later node holds a callback of the same type at the same index.
        val later = NameCallback().withType("NameCallback")
        state.set(mockNode(later))

        val error = assertFailsWith<IllegalStateException> {
            state.withItem(staleSerial, "NameCallback", 0) { it }
        }

        assertTrue(error.message!!.contains("no longer active"))
        // The current node is still reachable with its own serial.
        assertSame(later, state.withItem(state.serial, "NameCallback", 0) { it })
    }

    @Test
    fun `a stale serial is reported as state even when the item would not be found`() = runBlocking<Unit> {
        val state = ActiveNodeState()
        state.set(mockNode(NameCallback().withType("NameCallback")))
        val staleSerial = state.serial
        state.set(mockNode(NameCallback().withType("NameCallback")))

        // Not IllegalArgumentException: which node the caller means is checked before the item.
        assertFailsWith<IllegalStateException> {
            state.withItem(staleSerial, "PasswordCallback", 3) { it }
        }
    }

    @Test
    fun `startWith moves the serial on, so callbacks from before a restart are rejected`() =
        runBlocking<Unit> {
            val state = ActiveNodeState()
            state.set(mockNode(NameCallback().withType("NameCallback")))
            val beforeRestart = state.serial

            state.startWith { mockNode(NameCallback().withType("NameCallback")) }

            assertTrue(state.serial > beforeRestart)
            assertFailsWith<IllegalStateException> {
                state.withItem(beforeRestart, "NameCallback", 0) { it }
            }
        }

    @Test
    fun `startWith hands back the node together with the serial it was cached under`() =
        runBlocking<Unit> {
            val state = ActiveNodeState()
            val started = mockNode(NameCallback().withType("NameCallback"))

            val pair = state.startWith(start = { started }, mapped = { node, serial -> node to serial })

            assertSame(started, pair.first)
            assertEquals(state.serial, pair.second)
            assertSame(started, state.withItem(pair.second, "NameCallback", 0) { state.current })
        }

    @Test
    fun `a call queued behind next() is judged against the node next() produced`() = runBlocking<Unit> {
        // The add-on call arrives while a next() is in flight. The call's serial was valid when it
        // was made, but by the time it gets the lock the node has moved on, so it must be rejected
        // rather than run on the new node. This is the race a Dart-side check can't close.
        val state = ActiveNodeState()
        state.set(mockNode(NameCallback().withType("NameCallback")))
        val serialOfCaller = state.serial
        val nextHoldsLock = CompletableDeferred<Unit>()
        val finishNext = CompletableDeferred<Unit>()

        val next = launch {
            state.withLock {
                nextHoldsLock.complete(Unit)
                finishNext.await()
                state.set(mockNode(NameCallback().withType("NameCallback")))
            }
        }
        nextHoldsLock.await()
        var ranOnAnyNode = false
        val queued = async {
            runCatching {
                state.withItem(serialOfCaller, "NameCallback", 0) { ranOnAnyNode = true }
            }
        }

        delay(50)
        assertTrue(!queued.isCompleted, "the call waits for the lock next() holds")
        finishNext.complete(Unit)
        next.join()

        val outcome = withTimeout(2_000) { queued.await() }
        assertTrue(outcome.exceptionOrNull() is IllegalStateException)
        assertTrue(!ranOnAnyNode, "the block must not run on the node next() produced")
    }

    @Test
    fun `withItem skips a sibling callback that has no type instead of failing the lookup`() =
        runBlocking<Unit> {
            val name = NameCallback().withType("NameCallback")
            val typeless = PasswordCallback().apply {
                // Initialized, but its JSON carries no "type" to address it by.
                (this as AbstractCallback).init(buildJsonObject { put("other", "value") })
            }
            val state = ActiveNodeState().apply { set(mockNode(typeless, name)) }

            assertSame(name, state.withItem(state.serial, "NameCallback", 0) { it })
            // The typeless callback matches no type, so an index past the typed ones is still
            // reported as a bad type/index pair, not as an IllegalStateException.
            assertFailsWith<IllegalArgumentException> {
                state.withItem(state.serial, "PasswordCallback", 0) { it }
            }
        }

    @Test
    fun `set replaces the node so lookups see the new one`() = runBlocking {
        val oldCallback = NameCallback().withType("NameCallback")
        val newCallback = NameCallback().withType("NameCallback")
        val state = ActiveNodeState()

        state.set(mockNode(oldCallback))
        state.set(mockNode(newCallback))

        assertSame(newCallback, state.withItem(state.serial, "NameCallback", 0) { it })
    }

    @Test
    fun `set with a terminal node leaves nothing cached`() {
        val state = ActiveNodeState().apply { set(mockNode(NameCallback().withType("NameCallback"))) }

        state.set(SuccessNode(session = EmptySession))

        assertNull(state.current)
    }

    @Test
    fun `clear closes the node and drops it`() = runBlocking {
        val node = mockNode(NameCallback().withType("NameCallback"))
        val state = ActiveNodeState().apply { set(node) }

        state.clear()

        verify(node).close()
        assertNull(state.current)
        assertFailsWith<IllegalStateException> {
            state.withItem(state.serial, "NameCallback", 0) { it }
        }
        Unit
    }

    @Test
    fun `clear waits for an in-flight withItem before closing the node`() = runBlocking {
        val node = mockNode(NameCallback().withType("NameCallback"))
        val state = ActiveNodeState().apply { set(node) }
        val order = CopyOnWriteArrayList<String>()
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()

        val holder = launch {
            state.withItem(state.serial, "NameCallback", 0) {
                order += "item-start"
                entered.complete(Unit)
                release.await()
                order += "item-end"
            }
        }
        entered.await()
        val waiter = launch {
            state.clear()
            order += "cleared"
        }

        delay(50)
        assertEquals(listOf("item-start"), order.toList())
        assertSame(node, state.current)
        verify(node, never()).close()

        release.complete(Unit)
        holder.join()
        waiter.join()
        assertEquals(listOf("item-start", "item-end", "cleared"), order.toList())
        verify(node).close()
        assertNull(state.current)
    }

    @Test
    fun `startWith caches the node it returns`() = runBlocking {
        val state = ActiveNodeState()
        val started = mockNode(NameCallback().withType("NameCallback"))

        val result = state.startWith { started }

        assertSame(started, result)
        assertSame(started, state.current)
    }

    @Test
    fun `startWith keeps the previous node when start throws`() = runBlocking {
        val previous = mockNode(NameCallback().withType("NameCallback"))
        val state = ActiveNodeState().apply { set(previous) }

        assertFailsWith<IllegalStateException> {
            state.startWith { throw IllegalStateException("network down") }
        }

        assertSame(previous, state.current)
        // A failed restart leaves the previous node in use, so it must not be closed.
        verify(previous, never()).close()
    }

    @Test
    fun `startWith closes the node it replaces, after start has returned`() = runBlocking {
        val previous = mockNode(NameCallback().withType("NameCallback"))
        val started = mockNode(NameCallback().withType("NameCallback"))
        val state = ActiveNodeState().apply { set(previous) }

        val result = state.startWith {
            // Still in use while the native start() is running.
            verify(previous, never()).close()
            started
        }

        assertSame(started, result)
        assertSame(started, state.current)
        verify(previous).close()
        verify(started, never()).close()
    }

    @Test
    fun `startWith still caches and returns the new node when closing the old one fails`() =
        // `android.util.Log` isn't available on the JVM, so stand in for it while the failure is
        // logged. The mock is thread-local; runBlocking keeps everything on this thread.
        mockStatic(Log::class.java).use { log ->
            runBlocking<Unit> {
                val previous = mockNode(NameCallback().withType("NameCallback"))
                doThrow(RuntimeException("close failed")).`when`(previous).close()
                val started = mockNode(NameCallback().withType("NameCallback"))
                val state = ActiveNodeState().apply { set(previous) }

                val result = state.startWith { started }

                assertSame(started, result)
                assertSame(started, state.current)
                verify(previous).close()
                log.verify { Log.w(anyString(), anyString(), any(Throwable::class.java)) }
            }
        }

    @Test
    fun `startWith does not close the new node when start returns the cached one`() = runBlocking {
        val node = mockNode(NameCallback().withType("NameCallback"))
        val state = ActiveNodeState().apply { set(node) }

        state.startWith { node }

        verify(node, never()).close()
        assertSame(node, state.current)
    }

    @Test
    fun `startWith waits for an in-flight withItem before replacing the node`() = runBlocking {
        val oldCallback = NameCallback().withType("NameCallback")
        val newCallback = NameCallback().withType("NameCallback")
        val state = ActiveNodeState().apply { set(mockNode(oldCallback)) }
        val newNode = mockNode(newCallback)
        val order = CopyOnWriteArrayList<String>()
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()

        val holder = launch {
            state.withItem(state.serial, "NameCallback", 0) { item ->
                order += "item-start"
                entered.complete(Unit)
                release.await()
                // Still the old callback: the restart hasn't replaced the node under us.
                assertSame(oldCallback, item)
                order += "item-end"
            }
        }
        entered.await()
        val waiter = launch {
            state.startWith {
                order += "start"
                newNode
            }
        }

        delay(50)
        assertEquals(listOf("item-start"), order.toList())

        release.complete(Unit)
        holder.join()
        waiter.join()
        assertEquals(listOf("item-start", "item-end", "start"), order.toList())
        assertSame(newNode, state.current)
    }

    @Test
    fun `withItem excludes a concurrent withLock until the block finishes`() = runBlocking {
        val state = ActiveNodeState().apply {
            set(mockNode(NameCallback().withType("NameCallback")))
        }
        val order = CopyOnWriteArrayList<String>()
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()

        val holder = launch {
            state.withItem(state.serial, "NameCallback", 0) {
                order += "item-start"
                entered.complete(Unit)
                release.await()
                order += "item-end"
            }
        }
        entered.await()
        val waiter = launch { state.withLock { order += "lock" } }

        delay(50)
        assertEquals(listOf("item-start"), order.toList())

        release.complete(Unit)
        holder.join()
        waiter.join()
        assertEquals(listOf("item-start", "item-end", "lock"), order.toList())
    }

    // --- Reentrancy --------------------------------------------------------------------------

    /**
     * Runs [reenter] from inside a `withItem` block on a fresh state and asserts it is rejected
     * with the reentrancy error rather than hanging. The timeout turns a regression (a real
     * deadlock) into a failure; its own exception is also an `IllegalStateException`, so the
     * message is checked too.
     */
    private fun assertReentryRejected(reenter: suspend (ActiveNodeState) -> Unit) = runBlocking {
        val state = ActiveNodeState().apply {
            set(mockNode(NameCallback().withType("NameCallback")))
        }

        val error = assertFailsWith<IllegalStateException> {
            withTimeout(2_000) {
                state.withItem(state.serial, "NameCallback", 0) { reenter(state) }
            }
        }

        assertTrue(error.message.orEmpty().contains("not reentrant"), "unexpected: ${error.message}")
        // The rejected call must not have wedged the lock.
        assertEquals("ok", state.withItem(state.serial, "NameCallback", 0) { "ok" })
    }

    @Test
    fun `withItem inside withItem throws instead of deadlocking`() = assertReentryRejected {
        it.withItem(it.serial, "NameCallback", 0) { }
    }

    @Test
    fun `withLock inside withItem throws instead of deadlocking`() = assertReentryRejected {
        it.withLock { }
    }

    @Test
    fun `clear inside withItem throws instead of deadlocking`() = assertReentryRejected {
        it.clear()
    }

    @Test
    fun `startWith inside withItem throws instead of deadlocking`() = assertReentryRejected {
        it.startWith { mockNode() }
    }

    @Test
    fun `withItem inside withLock throws instead of deadlocking`() = runBlocking {
        val state = ActiveNodeState().apply {
            set(mockNode(NameCallback().withType("NameCallback")))
        }

        val error = assertFailsWith<IllegalStateException> {
            withTimeout(2_000) { state.withLock { state.withItem(state.serial, "NameCallback", 0) { } } }
        }

        assertTrue(error.message.orEmpty().contains("not reentrant"), "unexpected: ${error.message}")
    }

    @Test
    fun `holding one state's lock does not block using another's`() = runBlocking {
        val a = ActiveNodeState().apply { set(mockNode(NameCallback().withType("NameCallback"))) }
        val b = ActiveNodeState().apply { set(mockNode(PasswordCallback().withType("PasswordCallback"))) }

        val result = withTimeout(2_000) {
            a.withItem(a.serial, "NameCallback", 0) { b.withItem(b.serial, "PasswordCallback", 0) { "both" } }
        }

        assertEquals("both", result)
    }

    @Test
    fun `re-entering the first state is still caught while holding two`() = runBlocking {
        val a = ActiveNodeState().apply { set(mockNode(NameCallback().withType("NameCallback"))) }
        val b = ActiveNodeState().apply { set(mockNode(PasswordCallback().withType("PasswordCallback"))) }

        val error = assertFailsWith<IllegalStateException> {
            withTimeout(2_000) {
                a.withItem(a.serial, "NameCallback", 0) {
                    b.withItem(b.serial, "PasswordCallback", 0) { a.withItem(a.serial, "NameCallback", 0) { } }
                }
            }
        }

        assertTrue(error.message.orEmpty().contains("not reentrant"), "unexpected: ${error.message}")
    }
}
