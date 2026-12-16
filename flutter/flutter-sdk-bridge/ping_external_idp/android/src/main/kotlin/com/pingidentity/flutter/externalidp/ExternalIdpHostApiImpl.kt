/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp

import android.app.Activity
import com.pingidentity.android.ContextProvider
import com.pingidentity.flutter.core.CoreRuntime
import com.pingidentity.flutter.core.node.requireActiveNode
import com.pingidentity.flutter.externalidp.error.ExternalIdpErrorCodes
import com.pingidentity.flutter.externalidp.error.ExternalIdpErrorMapper
import com.pingidentity.flutter.externalidp.error.IdpAuthorizeException
import com.pingidentity.idp.journey.IdpCallback
import com.pingidentity.idp.journey.SelectIdpCallback
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The server-registered type of the Journey callback that offers the provider choice. */
internal const val SELECT_IDP_CALLBACK_TYPE = "SelectIdPCallback"

/** The server-registered type of the Journey callback that signs the user in with a provider. */
internal const val IDP_CALLBACK_TYPE = "IdPCallback"

/** Matches a URI that starts with a scheme, such as `com.example.app://callback`. */
private val URI_SCHEME = Regex("^[A-Za-z][A-Za-z0-9+.-]*:")

/**
 * Implements the generated [PingExternalIdpHostApi].
 *
 * Stateless: the live `SelectIdpCallback` / `IdpCallback` is resolved on every call from the
 * Journey's handle (`ping_core`'s `ActiveNodeAccess`), under the same lock that serializes the
 * Journey's `next()`.
 *
 * [authorize] holds that lock for as long as the provider's sign-in is on screen, so a `next()` or
 * restart on the same journey waits until the user finishes or cancels. The sample app blocks its
 * own UI while a request is in flight, which keeps that from being observable.
 *
 * The provider's token never leaves the native callback: neither call returns it.
 */
class ExternalIdpHostApiImpl internal constructor(
    private val authorizer: IdpAuthorizer,
    private val mainContext: CoroutineContext,
    private val hasForegroundActivity: () -> Boolean,
) : PingExternalIdpHostApi {
    /** Creates the production implementation. */
    constructor() : this(NativeIdpAuthorizer, Dispatchers.Main, ::foregroundActivityAvailable)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun select(
        journeyId: String,
        nodeSerial: Long,
        callbackIndex: Long,
        provider: String,
        callback: (Result<Unit>) -> Unit
    ) {
        val name = provider.trim()
        if (name.isEmpty()) {
            callback(
                Result.failure(
                    FlutterError(
                        ExternalIdpErrorCodes.CONFIG_ERROR,
                        "A provider name is required to select an identity provider.",
                        "argument",
                    )
                )
            )
            return
        }
        scope.launch {
            val result =
                runCatching {
                    val handle = CoreRuntime.journeyRegistry.requireActiveNode(journeyId)
                    // nodeSerial names the node the Dart callback came from; if the Journey has
                    // moved on, withItem rejects the call instead of selecting on a different node.
                    handle.withItem(nodeSerial, SELECT_IDP_CALLBACK_TYPE, callbackIndex.toInt()) { item ->
                        val selectCallback =
                            item as? SelectIdpCallback
                                ?: throw IllegalArgumentException(
                                    "Callback at index $callbackIndex is not a SelectIdPCallback"
                                )
                        selectCallback.value = name
                    }
                }
            reply(result, ExternalIdpErrorCodes.CONFIG_ERROR, callback)
        }
    }

    override fun authorize(
        journeyId: String,
        nodeSerial: Long,
        callbackIndex: Long,
        redirectUri: String?,
        callback: (Result<Unit>) -> Unit
    ) {
        val uri = redirectUri?.trim()?.takeIf { it.isNotEmpty() }
        if (uri != null && !URI_SCHEME.containsMatchIn(uri)) {
            callback(
                Result.failure(
                    FlutterError(
                        ExternalIdpErrorCodes.CONFIG_ERROR,
                        "The redirect URI must include a URI scheme, such as com.example.app://callback.",
                        "argument",
                    )
                )
            )
            return
        }
        if (!hasForegroundActivity()) {
            callback(
                Result.failure(
                    FlutterError(
                        ExternalIdpErrorCodes.ACTIVITY_UNAVAILABLE,
                        "No foreground activity is available to present the provider's sign-in.",
                        "state",
                    )
                )
            )
            return
        }
        scope.launch {
            val result =
                runCatching {
                    val handle = CoreRuntime.journeyRegistry.requireActiveNode(journeyId)
                    handle.withItem(nodeSerial, IDP_CALLBACK_TYPE, callbackIndex.toInt()) { item ->
                        val idpCallback =
                            item as? IdpCallback
                                ?: throw IllegalArgumentException(
                                    "Callback at index $callbackIndex is not an IdPCallback"
                                )
                        // Provider sign-in launches activities and sheets, which need the main
                        // thread. The native callback stores the token on itself; it is not read.
                        withContext(mainContext) { signIn(idpCallback, uri) }
                    }
                }
            reply(result, ExternalIdpErrorCodes.AUTHORIZE_ERROR, callback)
        }
    }

    /**
     * Runs the provider's sign-in, wrapping any failure in [IdpAuthorizeException] so it can be
     * told apart from a failure to find the callback.
     */
    private suspend fun signIn(idpCallback: IdpCallback, redirectUri: String?) {
        val outcome =
            try {
                authorizer.authorize(idpCallback, redirectUri)
            } catch (e: CancellationException) {
                // On the JVM this type is shared with plain task cancellation, so a bare one from
                // the provider's code would otherwise be swallowed by [reply] and leave Dart's
                // future pending for ever (a spinner with no error and no way out). Rethrow it only
                // when this coroutine really is being cancelled — the plugin detaching from its
                // engine; anything else is a sign-in failure and gets a normal error reply.
                currentCoroutineContext().ensureActive()
                throw IdpAuthorizeException(e)
            } catch (e: Throwable) {
                // Not only Exceptions: a provider SDK that is missing at runtime throws a
                // NoClassDefFoundError, which the native callback does not catch.
                throw IdpAuthorizeException(e)
            }
        outcome.onFailure { throw IdpAuthorizeException(it) }
    }

    /**
     * Completes [callback] with [result], classifying a failure. A cancelled coroutine (the plugin
     * detaching from its engine) gets no reply: there is no longer a channel to reply on.
     */
    private fun reply(result: Result<Unit>, defaultCode: String, callback: (Result<Unit>) -> Unit) {
        val error = result.exceptionOrNull()
        when {
            error == null -> callback(Result.success(Unit))
            error is CancellationException -> Unit
            else -> callback(Result.failure(ExternalIdpErrorMapper.fromThrowable(error, defaultCode)))
        }
    }

    /** Cancels all in-flight coroutines. Called from [PingExternalIdpPlugin.onDetachedFromEngine]. */
    fun shutdown() {
        scope.cancel()
    }
}

/**
 * Whether there is an activity to present sign-in from: the one the native SDK last saw, as long as
 * it is still usable. The SDK tracks it through an AndroidX Startup initializer, so it needs no
 * wiring in this plugin. The property throws until the first activity exists, and the SDK never
 * clears it afterwards, so an activity that has since finished or been destroyed is still handed
 * out; see [isUsableActivity].
 */
private fun foregroundActivityAvailable(): Boolean =
    isUsableActivity(runCatching { ContextProvider.currentActivity }.getOrNull())

/**
 * Whether [activity] can still present UI: it exists and is neither finishing nor destroyed.
 * Presenting from one that is fails inside the provider's SDK as a generic error, so it is turned
 * away first, with the more useful `EXTERNAL_IDP_ACTIVITY_UNAVAILABLE`.
 */
internal fun isUsableActivity(activity: Activity?): Boolean =
    activity != null && !activity.isFinishing && !activity.isDestroyed
