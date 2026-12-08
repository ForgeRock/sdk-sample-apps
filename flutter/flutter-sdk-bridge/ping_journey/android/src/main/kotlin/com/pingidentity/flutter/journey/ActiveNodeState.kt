/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.journey

import android.util.Log
import com.pingidentity.flutter.journey.callback.JourneyCallbackLookup
import com.pingidentity.orchestrate.ContinueNode
import com.pingidentity.orchestrate.Node
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext

/**
 * The most recent [ContinueNode] of one Journey, plus the lock that serializes work on it.
 *
 * Owned by [JourneyHandle], so its lifetime is the handle's. A double-submitted `next()` can't race
 * two callback applications, and an add-on operation reached through
 * [JourneyHandle.withItem] can't race a `next()`, because both run under the same [Mutex].
 *
 * The lock is not reentrant, and entering it again from inside a block already running under it
 * would wait on itself forever. Every entry point checks for that and throws
 * [IllegalStateException] instead. The check follows the coroutine context, so it catches a nested
 * call made from the same coroutine (or one it launched), not a call made from an unrelated
 * coroutine, which simply waits its turn.
 *
 * Every [set] also assigns the cached node a new [serial], which goes to Dart with the node. An
 * add-on's callback hands it back to [withItem], which rejects a serial that is no longer current,
 * so a callback from an earlier node can't act on a later one that happens to hold a callback of the
 * same type at the same index.
 *
 * Kept separate from [JourneyHandle] so it can be unit-tested without building a native `Journey`.
 */
internal class ActiveNodeState {
    private val mutex = Mutex()

    @Volatile
    private var node: ContinueNode? = null

    @Volatile
    private var currentSerial: Long = 0

    /** The current node, or `null` if the Journey hasn't started or last returned a terminal node. */
    val current: ContinueNode?
        get() = node

    /**
     * The serial of the most recently cached node: strictly increasing, starting at 1 for the first
     * node, so `0` means nothing has been cached yet. Read it while holding the lock if it has to
     * match [current].
     */
    val serial: Long
        get() = currentSerial

    /**
     * Caches [next] if it is a [ContinueNode]; any other node type leaves nothing cached. Either
     * way a new [serial] is assigned, so a caller still holding the previous node's serial is
     * rejected by [withItem].
     *
     * Does not take the lock and does not close the node it replaces. After `next()` that is
     * already done (the native `Workflow.next` closes the node it advances from); a restart is
     * different, because the native `start()` doesn't know about the previous node, so
     * [startWith] closes it itself. Call this only while holding the lock: inside [withLock], or
     * through [startWith].
     */
    fun set(next: Node) {
        node = next as? ContinueNode
        currentSerial++
    }

    /**
     * Drops the cached node, closing it so its `Closeable` actions can release resources.
     *
     * Takes the lock, so it waits for an in-flight [withItem] or `next()` instead of closing the
     * node out from under it.
     */
    suspend fun clear() {
        locked {
            val old = node
            node = null
            if (old != null) closeQuietly(old)
        }
    }

    /**
     * Runs [start] holding the lock and caches the node it returns, so a Journey restart can't swap
     * the node while an add-on operation or `next()` is using the previous one.
     *
     * Once the new node is cached, the node it replaces is closed so its `Closeable` actions can
     * release resources. The native `start()` doesn't do this (only `next()` closes the node it
     * advances from), so without it a restart would leave the old node open.
     *
     * If [start] throws, nothing is cached or closed and the previous node is left in place.
     */
    suspend fun startWith(start: suspend () -> Node): Node = startWith(start) { started, _ -> started }

    /**
     * Like [startWith], but also runs [mapped] with the new node and the serial it was cached under,
     * still holding the lock, and returns its result. That is how a caller gets a node and its
     * serial as a consistent pair: reading [serial] after the call returns could see a later node's.
     */
    suspend fun <T> startWith(
        start: suspend () -> Node,
        mapped: (node: Node, serial: Long) -> T,
    ): T =
        locked {
            val previous = node
            val started = start()
            set(started)
            if (previous != null && previous !== started) closeQuietly(previous)
            mapped(started, currentSerial)
        }

    /** Closes [node], logging instead of throwing: a failed close must not fail the caller. */
    private fun closeQuietly(node: ContinueNode) {
        runCatching { node.close() }
            .onFailure { Log.w(TAG, "Failed to close ContinueNode", it) }
    }

    /**
     * Runs [block] holding the lock; `next()` runs inside this.
     *
     * @throws IllegalStateException if called from inside a block already holding this lock
     */
    suspend fun <T> withLock(block: suspend () -> T): T = locked(block)

    /**
     * Rejects a caller that means a node other than the current one: it passes only if [nodeSerial]
     * is the [serial] of the node cached right now.
     *
     * This is what stops a second submit of a node that has already been submitted, or a callback
     * from an earlier node, from being applied to whichever node is current. Used by [withItem] and
     * by `next()`. Call it while holding the lock, so the serial can't move between the check and
     * the work it guards.
     *
     * @throws IllegalStateException if [nodeSerial] is not the current node's serial
     */
    fun requireSerial(nodeSerial: Long) {
        check(nodeSerial == currentSerial) {
            "The node is no longer active: the Journey has moved on since it was handed out"
        }
    }

    /**
     * Runs [block] with the callback at [type] / [index] of the node identified by [nodeSerial],
     * holding the lock.
     *
     * @throws IllegalStateException if there is no current node, if [nodeSerial] is not the current
     *   node's [serial] (the caller means a node that is no longer active), or if called from inside
     *   a block already holding this lock
     * @throws IllegalArgumentException if the node has no callback at [type] / [index]
     */
    suspend fun <T> withItem(
        nodeSerial: Long,
        type: String,
        index: Int,
        block: suspend (item: Any) -> T,
    ): T =
        locked {
            val current = node ?: throw IllegalStateException("No active ContinueNode")
            requireSerial(nodeSerial)
            val callback =
                JourneyCallbackLookup.find(current, type, index)
                    ?: throw IllegalArgumentException(
                        "No active callback found for type $type at index $index"
                    )
            block(callback)
        }

    /**
     * Takes the lock and runs [block] with this state recorded in the coroutine context, so a
     * nested entry from inside [block] is rejected up front instead of deadlocking on [mutex].
     */
    private suspend fun <T> locked(block: suspend () -> T): T {
        val held = currentCoroutineContext()[HeldLocks]?.states.orEmpty()
        check(this !in held) {
            "ActiveNodeState's lock is not reentrant: it was entered again from inside a block " +
                "already holding it"
        }
        return mutex.withLock { withContext(HeldLocks(held + this)) { block() } }
    }

    /**
     * Context element naming the states whose lock the current coroutine holds. A set rather than
     * a single state, so holding one Journey's lock while using another's still works, and
     * re-entering the first one is still caught.
     */
    private class HeldLocks(val states: Set<ActiveNodeState>) :
        AbstractCoroutineContextElement(HeldLocks) {
        companion object Key : CoroutineContext.Key<HeldLocks>
    }

    private companion object {
        const val TAG = "ActiveNodeState"
    }
}
