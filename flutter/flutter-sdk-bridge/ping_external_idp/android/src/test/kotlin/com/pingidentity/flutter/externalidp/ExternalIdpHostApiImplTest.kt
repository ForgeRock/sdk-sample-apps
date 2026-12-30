/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp

import com.pingidentity.flutter.core.CoreRuntime
import com.pingidentity.flutter.core.node.ActiveNodeAccess
import com.pingidentity.flutter.core.registry.NativeHandle
import com.pingidentity.flutter.externalidp.error.ExternalIdpErrorCodes
import com.pingidentity.idp.IdpCanceledException
import com.pingidentity.idp.IdpResult
import com.pingidentity.idp.journey.IdpCallback
import com.pingidentity.idp.journey.SelectIdpCallback
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineName
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Timeout

/**
 * Unit tests for [ExternalIdpHostApiImpl]: that each call finds the right callback on the right
 * node, applies the provider on the main context, never returns a token, and classifies failures.
 */
class ExternalIdpHostApiImplTest {
    private val registeredIds = mutableListOf<String>()
    private var foregroundActivity = true
    private var authorizer = IdpAuthorizer { _, _ -> Result.success(IdpResult("provider-token")) }

    private fun impl() =
        ExternalIdpHostApiImpl(
            authorizer = { callback, redirectUri -> authorizer.authorize(callback, redirectUri) },
            mainContext = CoroutineName(MAIN_CONTEXT_NAME),
            hasForegroundActivity = { foregroundActivity },
        )

    @AfterTest
    fun cleanUp() {
        registeredIds.forEach { CoreRuntime.journeyRegistry.remove(it) }
    }

    /** Records what the Journey handle was asked for, then hands [item] to the block. */
    private class RecordingAccess(private val item: Any?) : ActiveNodeAccess {
        var requestedSerial: Long? = null
        var requestedType: String? = null
        var requestedIndex: Int? = null

        override suspend fun <T> withItem(
            nodeSerial: Long,
            type: String,
            index: Int,
            block: suspend (item: Any) -> T,
        ): T {
            requestedSerial = nodeSerial
            requestedType = type
            requestedIndex = index
            return when (item) {
                null -> throw IllegalStateException("No active ContinueNode")
                is Throwable -> throw item
                else -> block(item)
            }
        }
    }

    private fun register(handle: NativeHandle): String {
        val id = CoreRuntime.journeyRegistry.register(handle)
        registeredIds += id
        return id
    }

    private fun registerReturning(item: Any?): String = register(RecordingAccess(item))

    private suspend fun awaitSelect(
        impl: ExternalIdpHostApiImpl,
        journeyId: String,
        provider: String = "google-ios",
        callbackIndex: Long = 0,
        nodeSerial: Long = 1,
    ): Result<Unit> {
        val deferred = CompletableDeferred<Result<Unit>>()
        impl.select(journeyId, nodeSerial, callbackIndex, provider) { deferred.complete(it) }
        return deferred.await()
    }

    private suspend fun awaitAuthorize(
        impl: ExternalIdpHostApiImpl,
        journeyId: String,
        redirectUri: String? = null,
        callbackIndex: Long = 0,
        nodeSerial: Long = 1,
    ): Result<Unit> {
        val deferred = CompletableDeferred<Result<Unit>>()
        impl.authorize(journeyId, nodeSerial, callbackIndex, redirectUri) { deferred.complete(it) }
        return deferred.await()
    }

    private fun Result<Unit>.flutterError(): FlutterError = exceptionOrNull() as FlutterError

    // --- select ---------------------------------------------------------------------------------

    @Test
    fun `select sets the provider on the native callback`() = runBlocking {
        val callback = SelectIdpCallback()
        val journeyId = registerReturning(callback)

        val result = awaitSelect(impl(), journeyId, provider = "google-ios")

        assertTrue(result.isSuccess)
        assertEquals("google-ios", callback.value)
    }

    @Test
    fun `select can choose the local authentication path`() = runBlocking {
        val callback = SelectIdpCallback()
        val journeyId = registerReturning(callback)

        awaitSelect(impl(), journeyId, provider = "localAuthentication")

        assertEquals("localAuthentication", callback.value)
    }

    @Test
    fun `select trims the provider name`() = runBlocking {
        val callback = SelectIdpCallback()
        val journeyId = registerReturning(callback)

        awaitSelect(impl(), journeyId, provider = "  apple-ios ")

        assertEquals("apple-ios", callback.value)
    }

    @Test
    fun `select addresses the SelectIdPCallback by type, index and node serial`() = runBlocking {
        val access = RecordingAccess(SelectIdpCallback())
        val journeyId = register(access)

        awaitSelect(impl(), journeyId, callbackIndex = 2, nodeSerial = 9)

        assertEquals("SelectIdPCallback", access.requestedType)
        assertEquals(2, access.requestedIndex)
        assertEquals(9L, access.requestedSerial, "the node serial must reach withItem unchanged")
    }

    @Test
    fun `select rejects a blank provider without touching the journey`() = runBlocking {
        val access = RecordingAccess(SelectIdpCallback())
        val journeyId = register(access)

        for (blank in listOf("", "   ")) {
            val error = awaitSelect(impl(), journeyId, provider = blank).flutterError()

            assertEquals(ExternalIdpErrorCodes.CONFIG_ERROR, error.code)
            assertEquals("argument", error.details)
        }
        assertNull(access.requestedType)
    }

    @Test
    fun `select surfaces a state error when the node is no longer active`() = runBlocking {
        val journeyId = registerReturning(
            IllegalStateException("The callback belongs to a node that is no longer active")
        )

        val error = awaitSelect(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("state", error.details)
        assertTrue(error.message.orEmpty().contains("no longer active"))
    }

    @Test
    fun `select surfaces a state error for an unknown journey id`() = runBlocking {
        val error = awaitSelect(impl(), "missing-journey").flutterError()

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("state", error.details)
        assertTrue(error.message.orEmpty().contains("missing-journey"))
    }

    @Test
    fun `select surfaces a state error when the handle has no item access`() = runBlocking {
        val id = register(PlainHandle())

        val error = awaitSelect(impl(), id).flutterError()

        assertEquals("state", error.details)
        assertTrue(error.message.orEmpty().contains(id))
    }

    @Test
    fun `select surfaces an argument error when the item is not a SelectIdpCallback`() = runBlocking {
        val journeyId = registerReturning(Any())

        val error = awaitSelect(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("argument", error.details)
    }

    // --- authorize ------------------------------------------------------------------------------

    @Test
    fun `authorize completes without returning the provider token`() = runBlocking {
        val journeyId = registerReturning(IdpCallback())

        val result = awaitAuthorize(impl(), journeyId)

        assertTrue(result.isSuccess)
        assertEquals(Unit, result.getOrNull())
    }

    @Test
    fun `authorize addresses the IdPCallback by type, index and node serial`() = runBlocking {
        val access = RecordingAccess(IdpCallback())
        val journeyId = register(access)

        awaitAuthorize(impl(), journeyId, callbackIndex = 1, nodeSerial = 7)

        assertEquals("IdPCallback", access.requestedType)
        assertEquals(1, access.requestedIndex)
        assertEquals(7L, access.requestedSerial)
    }

    @Test
    fun `authorize hands the callback and a trimmed redirect URI to the native sign-in`() = runBlocking {
        val callback = IdpCallback()
        var seenCallback: IdpCallback? = null
        var seenRedirect: String? = "unset"
        authorizer = IdpAuthorizer { cb, redirect ->
            seenCallback = cb
            seenRedirect = redirect
            Result.success(IdpResult("t"))
        }
        val journeyId = registerReturning(callback)

        awaitAuthorize(impl(), journeyId, redirectUri = " com.example.app://callback ")

        assertTrue(seenCallback === callback)
        assertEquals("com.example.app://callback", seenRedirect)
    }

    @Test
    fun `authorize passes no redirect URI when none or a blank one is given`() = runBlocking {
        val seen = mutableListOf<String?>()
        authorizer = IdpAuthorizer { _, redirect ->
            seen += redirect
            Result.success(IdpResult("t"))
        }
        val journeyId = registerReturning(IdpCallback())

        awaitAuthorize(impl(), journeyId, redirectUri = null)
        awaitAuthorize(impl(), journeyId, redirectUri = "   ")

        assertEquals(listOf<String?>(null, null), seen)
    }

    @Test
    fun `authorize runs the sign-in on the main context`() = runBlocking {
        var contextName: String? = null
        authorizer = IdpAuthorizer { _, _ ->
            contextName = currentCoroutineContext()[CoroutineName]?.name
            Result.success(IdpResult("t"))
        }
        val journeyId = registerReturning(IdpCallback())

        awaitAuthorize(impl(), journeyId)

        assertEquals(MAIN_CONTEXT_NAME, contextName)
    }

    @Test
    fun `authorize rejects a redirect URI without a scheme before reaching native`() = runBlocking {
        var called = false
        authorizer = IdpAuthorizer { _, _ ->
            called = true
            Result.success(IdpResult("t"))
        }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId, redirectUri = "callback").flutterError()

        assertEquals(ExternalIdpErrorCodes.CONFIG_ERROR, error.code)
        assertEquals("argument", error.details)
        assertEquals(false, called)
    }

    @Test
    fun `authorize rejects the call when no foreground activity exists`() = runBlocking {
        foregroundActivity = false
        var called = false
        authorizer = IdpAuthorizer { _, _ ->
            called = true
            Result.success(IdpResult("t"))
        }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.ACTIVITY_UNAVAILABLE, error.code)
        assertEquals("state", error.details)
        assertEquals(false, called)
    }

    @Test
    fun `authorize surfaces a cancel as a cancelled error`() = runBlocking {
        authorizer = IdpAuthorizer { _, _ -> Result.failure(IdpCanceledException()) }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.CANCELLED, error.code)
        assertEquals("cancelled", error.details)
    }

    @Test
    fun `a bare CancellationException from the sign-in is a failure, not a hang`() = runBlocking {
        // On the JVM a CancellationException is also the plain task-cancellation type, so provider
        // code can throw one without the coroutine being cancelled. The reply must still reach
        // Dart: suppressing it would leave the future pending for ever.
        authorizer = IdpAuthorizer { _, _ ->
            throw java.util.concurrent.CancellationException("Task was canceled")
        }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.AUTHORIZE_ERROR, error.code)
        assertEquals("unknown", error.details)
        assertTrue(error.message.orEmpty().contains("Task was canceled"))
    }

    @Test
    @Timeout(10) // seconds: a future regression fails fast instead of hanging the build
    fun `no reply is sent when the plugin detaches mid-sign-in`() = runBlocking {
        // The real detach path: the scope is cancelled while the sign-in is suspended, the
        // coroutine ends as cancelled, and there is no channel left to reply on. The authorizer
        // observes the cancellation (its await throws), which is what proves the sign-in coroutine
        // was cancelled; the impl's own reply to the dead channel is unreachable from a test.
        val started = CompletableDeferred<Unit>()
        val detached = CompletableDeferred<Throwable?>()
        authorizer = IdpAuthorizer { _, _ ->
            try {
                started.complete(Unit) // signal that the sign-in is about to suspend
                awaitCancellation()
                Result.success(IdpResult("t"))
            } catch (e: java.util.concurrent.CancellationException) {
                detached.complete(null) // cancelled while suspended: the detach behaviour
                throw e
            } catch (t: Throwable) {
                detached.complete(t)
                throw t
            }
        }
        val impl = impl()
        val journeyId = registerReturning(IdpCallback())
        var replied = false
        val call = launch(Dispatchers.Unconfined) {
            impl.authorize(journeyId, 1, 0, null) { replied = true }
        }
        // The sign-in runs on another dispatcher, so wait for its signal rather than yielding:
        // shutting down before it suspends would cancel it before the authorizer ever ran.
        started.await()
        impl.shutdown()
        call.join()

        assertEquals(null, detached.await(), "the sign-in must be cancelled by shutdown, not fail")
        assertFalse(replied, "a detached engine must not receive a reply")
    }

    @Test
    fun `authorize surfaces a provider with no handler as unsupported`() = runBlocking {
        authorizer = IdpAuthorizer { _, _ -> Result.failure(IllegalArgumentException("Unsupported provider: line-ios")) }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER, error.code)
        assertEquals("unsupported", error.details)
    }

    @Test
    fun `authorize surfaces a provider SDK that is missing at runtime as unsupported`() = runBlocking {
        // A NoClassDefFoundError is an Error, not an Exception: it escapes the native callback.
        authorizer = IdpAuthorizer { _, _ -> throw NoClassDefFoundError("com/facebook/login/LoginManager") }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.UNSUPPORTED_PROVIDER, error.code)
    }

    @Test
    fun `authorize surfaces any other sign-in failure as an authorize error`() = runBlocking {
        authorizer = IdpAuthorizer { _, _ -> Result.failure(IllegalStateException("Authorization failed")) }
        val journeyId = registerReturning(IdpCallback())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.AUTHORIZE_ERROR, error.code)
        assertEquals("unknown", error.details)
        assertEquals("Authorization failed", error.message)
    }

    @Test
    fun `authorize surfaces a state error when the node is no longer active`() = runBlocking {
        val journeyId = registerReturning(IllegalStateException("The callback belongs to a node that is no longer active"))

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("state", error.details)
    }

    @Test
    fun `authorize surfaces an argument error when the item is not an IdpCallback`() = runBlocking {
        val journeyId = registerReturning(Any())

        val error = awaitAuthorize(impl(), journeyId).flutterError()

        assertEquals(ExternalIdpErrorCodes.CALLBACK_NOT_FOUND, error.code)
        assertEquals("argument", error.details)
    }

    @Test
    fun `a cancelled sign-in does not stop the next attempt`() = runBlocking {
        var attempts = 0
        authorizer = IdpAuthorizer { _, _ ->
            attempts++
            if (attempts == 1) Result.failure(IdpCanceledException()) else Result.success(IdpResult("t"))
        }
        val journeyId = registerReturning(IdpCallback())

        val first = awaitAuthorize(impl(), journeyId)
        val second = awaitAuthorize(impl(), journeyId)

        assertEquals(ExternalIdpErrorCodes.CANCELLED, first.flutterError().code)
        assertTrue(second.isSuccess)
    }

    /** A registered handle without item access — the shape of a Journey from before the seam. */
    private class PlainHandle : NativeHandle

    private companion object {
        const val MAIN_CONTEXT_NAME = "fake-main"
    }
}
