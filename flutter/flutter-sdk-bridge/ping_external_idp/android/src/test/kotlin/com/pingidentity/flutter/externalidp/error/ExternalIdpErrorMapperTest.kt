/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp.error

import androidx.credentials.exceptions.GetCredentialCancellationException
import com.pingidentity.browser.BrowserCanceledException
import com.pingidentity.flutter.externalidp.FlutterError
import com.pingidentity.idp.IdpCanceledException
import com.pingidentity.idp.UnsupportedIdPException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertSame

/** Unit tests for [ExternalIdpErrorMapper.fromThrowable]. */
class ExternalIdpErrorMapperTest {
    private fun authorizeFailure(cause: Throwable) =
        ExternalIdpErrorMapper.fromThrowable(IdpAuthorizeException(cause), ExternalIdpErrorCodes.AUTHORIZE_ERROR)

    private fun lookupFailure(cause: Throwable, defaultCode: String = ExternalIdpErrorCodes.AUTHORIZE_ERROR) =
        ExternalIdpErrorMapper.fromThrowable(cause, defaultCode)

    @Test
    fun `a FlutterError passes through unchanged`() {
        val original = FlutterError("X", "already classified", "state")

        assertSame(original, ExternalIdpErrorMapper.fromThrowable(original, ExternalIdpErrorCodes.AUTHORIZE_ERROR))
    }

    @Test
    fun `a stale or missing node is a callback-not-found state error`() {
        val error = lookupFailure(IllegalStateException("The callback belongs to a node that is no longer active"))

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("state", error.details)
        assertEquals("The callback belongs to a node that is no longer active", error.message)
    }

    @Test
    fun `a node without the callback is a callback-not-found argument error`() {
        val error = lookupFailure(IllegalArgumentException("No item at SelectIdPCallback 0"))

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("argument", error.details)
    }

    @Test
    fun `an unrecognised lookup failure uses the operation's default code`() {
        val error = lookupFailure(RuntimeException("boom"), ExternalIdpErrorCodes.CONFIG_ERROR)

        assertEquals(ExternalIdpErrorCodes.CONFIG_ERROR, error.code)
        assertEquals("unknown", error.details)
        assertEquals("boom", error.message)
    }

    @Test
    fun `Facebook's cancel is a cancelled error`() {
        val error = authorizeFailure(IdpCanceledException())

        assertEquals(ExternalIdpErrorCodes.CANCELLED, error.code)
        assertEquals("cancelled", error.details)
    }

    @Test
    fun `Apple's browser cancel is a cancelled error`() {
        val error = authorizeFailure(BrowserCanceledException())

        assertEquals(ExternalIdpErrorCodes.CANCELLED, error.code)
        assertEquals("cancelled", error.details)
    }

    @Test
    fun `Google's Credential Manager cancel is a cancelled error`() {
        val error = authorizeFailure(GetCredentialCancellationException("dismissed"))

        assertEquals(ExternalIdpErrorCodes.CANCELLED, error.code)
        assertEquals("cancelled", error.details)
    }

    @Test
    fun `a cancel anywhere in the cause chain is still a cancel`() {
        val error = authorizeFailure(RuntimeException("wrapped", GetCredentialCancellationException()))

        assertEquals(ExternalIdpErrorCodes.CANCELLED, error.code)
    }

    @Test
    fun `a provider SDK that is not linked is an unsupported error`() {
        val error = authorizeFailure(UnsupportedIdPException("Google SDK is not available."))

        assertEquals(ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER, error.code)
        assertEquals("unsupported", error.details)
        assertEquals("Google SDK is not available.", error.message)
    }

    @Test
    fun `a class missing at runtime is an unsupported error`() {
        assertEquals(
            ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER,
            authorizeFailure(NoClassDefFoundError("com/facebook/login/LoginManager")).code,
        )
        assertEquals(
            ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER,
            authorizeFailure(ClassNotFoundException("com.facebook.login.LoginManager")).code,
        )
    }

    @Test
    fun `a provider name with no handler is an unsupported error, not a config error`() {
        // What native IdpCallback.authorize fails with when the provider matches no handler.
        val error = authorizeFailure(IllegalArgumentException("Unsupported provider: line-ios"))

        assertEquals(ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER, error.code)
        assertEquals("unsupported", error.details)
    }

    @Test
    fun `any other illegal argument from the sign-in is a config error`() {
        // For example Google's handler when the server sends no client id.
        val error = authorizeFailure(IllegalArgumentException("Client ID is required."))

        assertEquals(ExternalIdpErrorCodes.CONFIG_ERROR, error.code)
        assertEquals("argument", error.details)
    }

    @Test
    fun `an unrecognised sign-in failure is an authorize error`() {
        val error = authorizeFailure(IllegalStateException("Authorization failed"))

        assertEquals(ExternalIdpErrorCodes.AUTHORIZE_ERROR, error.code)
        assertEquals("unknown", error.details)
        assertEquals("Authorization failed", error.message)
    }

    @Test
    fun `an illegal state from the sign-in is not mistaken for a missing callback`() {
        // The same JVM type means "node not found" when it comes from the lookup.
        val fromSignIn = authorizeFailure(IllegalStateException("Authorization failed"))
        val fromLookup = lookupFailure(IllegalStateException("Authorization failed"))

        assertEquals(ExternalIdpErrorCodes.AUTHORIZE_ERROR, fromSignIn.code)
        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, fromLookup.code)
    }

    @Test
    fun `falls back to toString when the exception has no message`() {
        val error = authorizeFailure(IllegalStateException())

        assertEquals("java.lang.IllegalStateException", error.message)
    }
}
