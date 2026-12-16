/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package androidx.credentials.exceptions

/**
 * Test stand-in for AndroidX Credential Manager's cancellation exception.
 *
 * `androidx.credentials` is `compileOnly` in the native SDK, so it is not on this module's
 * classpath. The error mapper recognises Google's cancel by this fully qualified class name, and
 * this class lets the tests produce an exception with exactly that name.
 */
class GetCredentialCancellationException(message: String? = null) : Exception(message)
