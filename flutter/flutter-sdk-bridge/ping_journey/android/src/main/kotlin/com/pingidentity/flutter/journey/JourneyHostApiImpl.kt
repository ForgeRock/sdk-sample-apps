/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.journey

import com.pingidentity.flutter.core.CoreRuntime
import com.pingidentity.flutter.core.mapper.JsonBridgeMapper
import com.pingidentity.flutter.journey.callback.JourneyCallbackValueApplier
import com.pingidentity.flutter.journey.error.JourneyErrorCodes
import com.pingidentity.flutter.journey.error.JourneyErrorMapper
import com.pingidentity.flutter.journey.error.classifyError
import com.pingidentity.flutter.journey.mapper.JourneyNodeMapper
import com.pingidentity.journey.resume
import com.pingidentity.journey.start
import com.pingidentity.journey.user
import com.pingidentity.oidc.Token
import android.net.Uri
import android.util.Log
import com.pingidentity.orchestrate.ErrorNode
import com.pingidentity.orchestrate.FailureNode
import com.pingidentity.utils.Result as PingResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Implements the generated [PingJourneyHostApi]: `configureJourney`/`start` build the native
 * `Journey` and cache the current node on its [JourneyHandle]; `next()` applies submitted callback
 * values onto that cached node and advances the flow.
 */
class JourneyHostApiImpl : PingJourneyHostApi {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun configureJourney(
        config: JourneyConfigMessage,
        callback: (Result<String>) -> Unit
    ) {
        callback(
            runCatching { JourneyClientFactory.create(config) }
                .classifyError(JourneyErrorCodes.CONFIGURE)
        )
    }

    override fun start(
        journeyId: String,
        name: String,
        options: StartOptionsMessage,
        callback: (Result<NodeMessage>) -> Unit
    ) {
        scope.launch {
            val result = runCatching {
                val handle = resolveHandle(journeyId)
                // Under the same lock as next() and an add-on's withItem, so a restart can't swap
                // the node while either is still using the previous one.
                handle.activeNode.startWith(
                    start = {
                        handle.journey.start(name) {
                            forceAuth = options.forceAuth
                            noSession = options.noSession
                        }
                    },
                    mapped = { node, serial -> JourneyNodeMapper.map(node, serial) },
                )
            }
            callback(result.classifyError(JourneyErrorCodes.START))
        }
    }

    override fun next(
        journeyId: String,
        nodeSerial: Long,
        values: List<CallbackValueMessage?>,
        callback: (Result<NodeMessage>) -> Unit
    ) {
        scope.launch {
            val result = runCatching {
                val handle = resolveHandle(journeyId)
                // Same lock an add-on's withItem takes, so a double-submit can't race two callback
                // applications and a collect can't race a submit.
                handle.activeNode.withLock {
                    val currentNode =
                        handle.activeNode.current
                            ?: throw IllegalStateException(
                                "No active ContinueNode found for journeyId=$journeyId"
                            )
                    // The values were collected for the node carrying nodeSerial. If an earlier
                    // submit of that node already advanced the Journey (a double tap), they must
                    // not be applied to the node that is current now, nor advance it again. The
                    // check is under the lock, so it also catches a submit queued behind another.
                    handle.activeNode.requireSerial(nodeSerial)
                    JourneyCallbackValueApplier.apply(currentNode, values.filterNotNull())
                    val nextNode = currentNode.next()
                    handle.activeNode.set(nextNode)
                    // Read under the lock, right after set(), so it is the serial of this node.
                    JourneyNodeMapper.map(nextNode, handle.activeNode.serial)
                }
            }
            callback(result.classifyError(JourneyErrorCodes.NEXT))
        }
    }

    override fun resume(
        journeyId: String,
        uri: String,
        callback: (Result<NodeMessage>) -> Unit
    ) {
        scope.launch {
            val result = runCatching {
                JourneyResumeUri.requireSuspendedId(uri)
                val handle = resolveHandle(journeyId)
                // Like start(), a resume replaces the active node: it runs under the same lock as
                // next() and an add-on's withItem, and the node it replaces is closed once the new
                // one is cached. A rejected resume throws inside the block, so the previously
                // cached node, if any, is left untouched.
                handle.activeNode.startWith(
                    start = {
                        when (val resumed = handle.journey.resume(Uri.parse(uri.trim()))) {
                            // A rejected resume (stale/used link) is a failed operation, not a
                            // node to render — surfaced as a typed error.
                            is ErrorNode ->
                                throw FlutterError(
                                    JourneyErrorCodes.RESUME,
                                    resumed.message.ifBlank {
                                        "The resume link was rejected by the server"
                                    },
                                    "exchange",
                                )
                            is FailureNode -> throw resumed.cause
                            else -> resumed
                        }
                    },
                    mapped = { node, serial -> JourneyNodeMapper.map(node, serial) },
                )
            }
            callback(result.classifyError(JourneyErrorCodes.RESUME))
        }
    }

    override fun getSession(journeyId: String, callback: (Result<SessionMessage?>) -> Unit) {
        scope.launch {
            val result = runCatching {
                val handle = resolveHandle(journeyId)
                if (!handle.hasOidc) {
                    null
                } else {
                    val user = handle.journey.user()
                    if (user == null) {
                        null
                    } else {
                        when (val tokenResult = user.token()) {
                            is PingResult.Success -> {
                                val token = tokenResult.value as? Token
                                    ?: throw IllegalStateException("Invalid token payload type")
                                val userInfo = when (val uiResult = user.userinfo(false)) {
                                    is PingResult.Success -> {
                                        @Suppress("UNCHECKED_CAST")
                                        JsonBridgeMapper.encodeJsonElement(uiResult.value) as? Map<String?, Any?>
                                    }
                                    is PingResult.Failure -> {
                                        Log.w(
                                            TAG,
                                            "userinfo() failed for journeyId=$journeyId: ${uiResult.value}",
                                        )
                                        null
                                    }
                                }
                                SessionMessage(
                                    accessToken = token.accessToken,
                                    refreshToken = token.refreshToken,
                                    idToken = token.idToken,
                                    tokenType = token.tokenType,
                                    scope = token.scope,
                                    expiresIn = token.expiresIn,
                                    userInfo = userInfo,
                                )
                            }
                            is PingResult.Failure ->
                                throw JourneyErrorMapper.fromOidcError(
                                    JourneyErrorCodes.GET_SESSION,
                                    tokenResult.value
                                )
                        }
                    }
                }
            }
            callback(result.classifyError(JourneyErrorCodes.GET_SESSION))
        }
    }

    override fun refreshToken(journeyId: String, callback: (Result<SessionMessage>) -> Unit) {
        scope.launch {
            val result = runCatching {
                val user = requireOidcUser(journeyId, operation = "refreshToken")
                when (val refreshResult = user.refresh()) {
                    is PingResult.Success -> {
                        val token = refreshResult.value as? Token
                            ?: throw IllegalStateException("Invalid token payload type")
                        // userInfo is deliberately null here — claims are fetched separately
                        // via getUserInfo, so callers keep whatever they already loaded.
                        SessionMessage(
                            accessToken = token.accessToken,
                            refreshToken = token.refreshToken,
                            idToken = token.idToken,
                            tokenType = token.tokenType,
                            scope = token.scope,
                            expiresIn = token.expiresIn,
                        )
                    }
                    is PingResult.Failure ->
                        throw JourneyErrorMapper.fromOidcError(
                            JourneyErrorCodes.REFRESH,
                            refreshResult.value
                        )
                }
            }
            callback(result.classifyError(JourneyErrorCodes.REFRESH))
        }
    }

    override fun revokeToken(journeyId: String, callback: (Result<Unit>) -> Unit) {
        scope.launch {
            val result = runCatching {
                val user = requireOidcUser(journeyId, operation = "revokeToken")
                // Native swallows server-side revocation errors, matching ping_oidc's revoke.
                user.revoke()
            }
            callback(result.classifyError(JourneyErrorCodes.REVOKE))
        }
    }

    override fun getUserInfo(
        journeyId: String,
        cache: Boolean,
        callback: (Result<Map<String?, Any?>>) -> Unit
    ) {
        scope.launch {
            val result = runCatching {
                val user = requireOidcUser(journeyId, operation = "getUserInfo")
                // cache is always passed explicitly — the native SDKs' own defaults differ
                // (Android false, iOS true).
                when (val uiResult = user.userinfo(cache)) {
                    is PingResult.Success ->
                        @Suppress("UNCHECKED_CAST")
                        (JsonBridgeMapper.encodeJsonElement(uiResult.value)
                            as? Map<String?, Any?>) ?: emptyMap<String?, Any?>()
                    is PingResult.Failure ->
                        throw JourneyErrorMapper.fromOidcError(
                            JourneyErrorCodes.USERINFO,
                            uiResult.value
                        )
                }
            }
            callback(result.classifyError(JourneyErrorCodes.USERINFO))
        }
    }

    /**
     * Resolves the OIDC user for the token-command methods, throwing a typed
     * state error when the Journey has no OIDC configuration or no user
     * session — unlike [getSession], which is a query and returns null instead
     * (null = "nothing to show"; a command must fail loudly).
     */
    private suspend fun requireOidcUser(journeyId: String, operation: String) =
        run {
            val handle = resolveHandle(journeyId)
            if (!handle.hasOidc) {
                throw IllegalStateException(
                    "$operation requires OIDC configuration; this Journey has none (journeyId=$journeyId)"
                )
            }
            handle
        }.let { handle ->
            handle.journey.user()
                ?: throw IllegalStateException(
                    "No user session for journeyId=$journeyId — complete the Journey first"
                )
        }

    override fun signOff(journeyId: String, callback: (Result<Boolean>) -> Unit) {
        scope.launch {
            val result = runCatching {
                val handle = resolveHandle(journeyId)
                handle.journey.signOff().getOrThrow()
                if (handle.hasOidc) {
                    handle.journey.user()?.logout()
                }
                handle.activeNode.clear()
                true
            }
            callback(result.classifyError(JourneyErrorCodes.SIGN_OFF))
        }
    }

    override fun dispose(journeyId: String, callback: (Result<Unit>) -> Unit) {
        scope.launch {
            val result = runCatching { removeJourney(journeyId) }
            callback(result.classifyError(JourneyErrorCodes.DISPOSE))
        }
    }

    private fun resolveHandle(journeyId: String): JourneyHandle =
        (CoreRuntime.journeyRegistry.resolve(journeyId) as? JourneyHandle)
            ?: throw IllegalStateException("Journey instance not found for id=$journeyId")

    /**
     * Unregisters the Journey first, so no new add-on call can resolve it, then closes its node.
     * [ActiveNodeState.clear] waits for an operation still running on that node.
     */
    private suspend fun removeJourney(journeyId: String) {
        val handle = CoreRuntime.journeyRegistry.resolve(journeyId) as? JourneyHandle
        CoreRuntime.journeyRegistry.remove(journeyId)
        handle?.activeNode?.clear()
    }

    private companion object {
        const val TAG = "JourneyHostApiImpl"
    }

    /** Cancels all in-flight coroutines. Called from [PingJourneyPlugin.onDetachedFromEngine]. */
    fun shutdown() {
        scope.cancel()
    }
}
