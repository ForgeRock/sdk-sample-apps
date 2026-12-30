/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp.error

import android.content.ActivityNotFoundException
import com.pingidentity.browser.BrowserCanceledException
import com.pingidentity.flutter.externalidp.FlutterError
import com.pingidentity.idp.IdpCanceledException
import com.pingidentity.idp.UnsupportedIdPException

/**
 * Marks a failure of the provider's own sign-in, as opposed to a failure to find the callback.
 *
 * Both surface as the same JVM types (`IllegalStateException`, `IllegalArgumentException`), so the
 * caller wraps whatever the sign-in threw, and [ExternalIdpErrorMapper] classifies the cause.
 */
internal class IdpAuthorizeException(cause: Throwable) : Exception(cause.message, cause)

/**
 * Classifies a native failure into a Pigeon [FlutterError] carrying a stable per-operation
 * [FlutterError.code] plus a small `type` classification in [FlutterError.details], surfaced to
 * Dart as `PingException.type`. Mirrors the sibling modules' mappers.
 *
 * Two kinds of failure reach it. A failure to find the callback (an unknown journey, a node the
 * journey has moved on from, no callback at the index) maps to `EXTERNAL_IDP_CALLBACK_NOT_FOUND`.
 * A failure of the sign-in itself, wrapped in [IdpAuthorizeException], maps by what the provider's
 * SDK threw.
 */
internal object ExternalIdpErrorMapper {
    /**
     * Wraps a caught [Throwable] as a classified [FlutterError], unless it already is one.
     *
     * [defaultCode] is the code for a failure that matches nothing more specific.
     */
    fun fromThrowable(throwable: Throwable, defaultCode: String): FlutterError {
        if (throwable is FlutterError) return throwable
        if (throwable is IdpAuthorizeException) return fromAuthorize(throwable.cause ?: throwable)
        return fromLookup(throwable, defaultCode)
    }

    private fun fromLookup(throwable: Throwable, defaultCode: String): FlutterError =
        when (throwable) {
            is IllegalStateException ->
                FlutterError(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, messageOf(throwable), "state")
            is IllegalArgumentException ->
                FlutterError(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, messageOf(throwable), "argument")
            else -> FlutterError(defaultCode, messageOf(throwable), "unknown")
        }

    private fun fromAuthorize(cause: Throwable): FlutterError {
        val chain = generateSequence(cause) { it.cause }.take(MAX_CAUSE_DEPTH).toList()
        val message = messageOf(cause)
        return when {
            chain.any(::isCancellation) ->
                FlutterError(ExternalIdpErrorCodes.CANCELLED, message, "cancelled")
            chain.any(::isUnsupported) ->
                FlutterError(ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER, message, "unsupported")
            cause is ActivityNotFoundException ->
                FlutterError(ExternalIdpErrorCodes.ACTIVITY_UNAVAILABLE, message, "state")
            cause is IllegalArgumentException ->
                FlutterError(ExternalIdpErrorCodes.CONFIG_ERROR, message, "argument")
            else -> FlutterError(ExternalIdpErrorCodes.AUTHORIZE_ERROR, message, "unknown")
        }
    }

    /**
     * Whether [throwable] means the user dismissed the sign-in: the native SDK's own cancel
     * exceptions (Facebook, and Apple's browser), or Android Credential Manager's, which Google
     * sign-in uses. That one is resolved with a literal `Class.forName` because `androidx.credentials`
     * is `compileOnly` in the native SDK and so is not on this module's compile classpath. Do not
     * compare `javaClass.name` to a string instead: R8 renames the class in a release build, so the
     * comparison would silently stop matching and a cancel would be reported as a failure.
     */
    private fun isCancellation(throwable: Throwable): Boolean =
        throwable is IdpCanceledException ||
            throwable is BrowserCanceledException ||
            credentialCancellation?.isInstance(throwable) == true

    /**
     * Whether [throwable] means no handler can serve the provider: the native SDK's own signal for
     * a provider SDK that is not linked, a class that is missing at runtime, or the callback's
     * "no handler for this provider name" failure.
     */
    private fun isUnsupported(throwable: Throwable): Boolean =
        throwable is UnsupportedIdPException ||
            throwable is ClassNotFoundException ||
            throwable is NoClassDefFoundError ||
            (throwable is IllegalArgumentException &&
                throwable.message?.startsWith(UNSUPPORTED_PROVIDER_PREFIX) == true)

    private fun messageOf(throwable: Throwable): String = throwable.message ?: throwable.toString()

    private const val MAX_CAUSE_DEPTH = 16

    /** Credential Manager's cancel exception, or `null` when the app does not bundle it. */
    private val credentialCancellation: Class<*>? =
        try {
            Class.forName("androidx.credentials.exceptions.GetCredentialCancellationException")
        } catch (_: ClassNotFoundException) {
            null
        }

    /** The text native `IdpCallback.authorize` fails with when no handler matches the provider. */
    private const val UNSUPPORTED_PROVIDER_PREFIX = "Unsupported provider"
}
