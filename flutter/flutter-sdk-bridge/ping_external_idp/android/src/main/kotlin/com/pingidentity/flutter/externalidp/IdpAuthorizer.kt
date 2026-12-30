/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp

import android.net.Uri
import com.pingidentity.idp.IdpResult
import com.pingidentity.idp.journey.IdpCallback

/**
 * Runs the provider's sign-in on a native [IdpCallback].
 *
 * A seam so the host API's logic can be unit tested on the JVM: the native call builds an
 * `android.net.Uri` for its default arguments, which does not exist off-device.
 */
internal fun interface IdpAuthorizer {
    /**
     * Signs in with the callback's provider and returns the native result. The native callback
     * keeps the provider's token on itself, so callers have no reason to read the [IdpResult].
     */
    suspend fun authorize(callback: IdpCallback, redirectUri: String?): Result<IdpResult>
}

/** The production [IdpAuthorizer]: calls `IdpCallback.authorize`. */
internal object NativeIdpAuthorizer : IdpAuthorizer {
    override suspend fun authorize(callback: IdpCallback, redirectUri: String?): Result<IdpResult> =
        // Rely on the native defaults rather than passing a handler: leaving the handler out is what
        // makes the callback resolve Google, Facebook or Apple from its provider name.
        if (redirectUri.isNullOrEmpty()) {
            callback.authorize()
        } else {
            callback.authorize(redirectUri = Uri.parse(redirectUri))
        }
}
