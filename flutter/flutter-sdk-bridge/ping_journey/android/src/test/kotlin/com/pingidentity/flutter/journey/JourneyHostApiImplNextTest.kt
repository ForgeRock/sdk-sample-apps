/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.journey

import com.pingidentity.flutter.core.CoreRuntime
import com.pingidentity.journey.Journey
import com.pingidentity.orchestrate.ContinueNode
import com.pingidentity.orchestrate.EmptySession
import com.pingidentity.orchestrate.Node
import com.pingidentity.orchestrate.SuccessNode
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.buildJsonObject
import org.mockito.Mockito.mock
import org.mockito.kotlin.never
import org.mockito.kotlin.verifyBlocking
import org.mockito.kotlin.whenever
import org.mockito.kotlin.wheneverBlocking

/**
 * Tests [JourneyHostApiImpl.next] through the real entry point: a registered [JourneyHandle] with
 * mocked native nodes. They pin that a submit is applied to the node it was collected for, and to
 * no other — in particular that a double submit of one node is rejected instead of skipping the
 * page that followed.
 */
class JourneyHostApiImplNextTest {

    private val impl = JourneyHostApiImpl()

    private val registeredIds = mutableListOf<String>()

    @AfterTest
    fun cleanUp() {
        registeredIds.forEach { CoreRuntime.journeyRegistry.remove(it) }
    }

    private fun registerHandle(): Pair<String, JourneyHandle> {
        val handle = JourneyHandle(mock(Journey::class.java), hasOidc = false)
        val id = CoreRuntime.journeyRegistry.register(handle)
        registeredIds += id
        return id to handle
    }

    /** A native node with no callbacks, whose `next()` returns [following]. */
    private fun continueNode(following: Node? = null): ContinueNode {
        val node = mock(ContinueNode::class.java)
        whenever(node.input).thenReturn(buildJsonObject {})
        whenever(node.actions).thenReturn(emptyList())
        if (following != null) wheneverBlocking { node.next() }.thenReturn(following)
        return node
    }

    private suspend fun awaitNext(journeyId: String, nodeSerial: Long): Result<NodeMessage> {
        val deferred = CompletableDeferred<Result<NodeMessage>>()
        impl.next(journeyId, nodeSerial, emptyList()) { deferred.complete(it) }
        return deferred.await()
    }

    @Test
    fun `a second submit of the same node is rejected and does not advance the Journey again`() =
        runBlocking<Unit> {
            val (id, handle) = registerHandle()
            val nodeB = continueNode(following = SuccessNode(session = EmptySession))
            val nodeA = continueNode(following = nodeB)
            handle.activeNode.set(nodeA)
            val serialOfA = handle.activeNode.serial

            // A double tap: the same node is submitted twice.
            val first = awaitNext(id, serialOfA)
            val second = awaitNext(id, serialOfA)

            val advanced = first.getOrThrow()
            assertEquals(NodeType.CONTINUE_NODE, advanced.type)
            assertNotNull(advanced.nodeSerial)
            assertTrue(advanced.nodeSerial!! > serialOfA, "B carries a newer serial than A")
            val error = second.exceptionOrNull() as FlutterError
            assertEquals("state", error.details)
            assertTrue(error.message.orEmpty().contains("no longer active"))
            // The second submit neither advanced B nor replaced it: B is still the current node.
            verifyBlocking(nodeB, never()) { next() }
            assertSame(nodeB, handle.activeNode.current)
        }

    @Test
    fun `the node a submit returns can itself be submitted`() = runBlocking<Unit> {
        val (id, handle) = registerHandle()
        val nodeB = continueNode(following = SuccessNode(session = EmptySession))
        val nodeA = continueNode(following = nodeB)
        handle.activeNode.set(nodeA)

        val advanced = awaitNext(id, handle.activeNode.serial).getOrThrow()
        val finished = awaitNext(id, advanced.nodeSerial!!).getOrThrow()

        assertEquals(NodeType.SUCCESS_NODE, finished.type)
        assertNull(finished.nodeSerial, "only a continue node carries a serial")
    }

    @Test
    fun `a submit for a node from before a restart is rejected`() = runBlocking<Unit> {
        val (id, handle) = registerHandle()
        handle.activeNode.set(continueNode())
        val serialBeforeRestart = handle.activeNode.serial
        val restarted = continueNode(following = SuccessNode(session = EmptySession))
        handle.activeNode.startWith { restarted }

        val error = awaitNext(id, serialBeforeRestart).exceptionOrNull() as FlutterError

        assertEquals("state", error.details)
        verifyBlocking(restarted, never()) { next() }
        assertSame(restarted, handle.activeNode.current)
    }

    @Test
    fun `a submit that fails leaves its node submittable, so a retry still works`() = runBlocking<Unit> {
        val (id, handle) = registerHandle()
        val nodeB = continueNode()
        val nodeA = continueNode()
        // The first attempt fails on the network; the retry gets through.
        wheneverBlocking { nodeA.next() }
            .thenThrow(RuntimeException("network down"))
            .thenReturn(nodeB)
        handle.activeNode.set(nodeA)
        val serialOfA = handle.activeNode.serial

        val failed = awaitNext(id, serialOfA)
        val retried = awaitNext(id, serialOfA)

        // A failed submit did not move the serial, so the same node is not "stale".
        assertEquals(serialOfA, handle.activeNode.serial - 1, "only the retry moved the serial on")
        val failure = failed.exceptionOrNull() as FlutterError
        assertTrue(!failure.message.orEmpty().contains("no longer active"))
        assertEquals(NodeType.CONTINUE_NODE, retried.getOrThrow().type)
    }

    @Test
    fun `a submit with no active node still reports that, not a stale node`() = runBlocking<Unit> {
        val (id, _) = registerHandle()

        val error = awaitNext(id, 1).exceptionOrNull() as FlutterError

        assertEquals("state", error.details)
        assertTrue(error.message.orEmpty().contains("No active ContinueNode"))
    }
}
