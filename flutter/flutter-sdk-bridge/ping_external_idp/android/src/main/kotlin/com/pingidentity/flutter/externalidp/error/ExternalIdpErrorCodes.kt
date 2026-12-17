/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp.error

/**
 * Stable error codes surfaced to Dart as `PingException.code`. Keep in step with the Dart
 * `ExternalIdpErrorCodes` and the iOS `ExternalIdpErrorCodes`.
 */
internal object ExternalIdpErrorCodes {
    /** The provider's sign-in failed for a reason other than the ones below. */
    const val AUTHORIZE_ERROR = "EXTERNAL_IDP_AUTHORIZE_ERROR"

    /** The user cancelled the provider's sign-in. */
    const val CANCELLED = "EXTERNAL_IDP_CANCELLED"

    /** No handler is linked for the callback's provider. */
    const val UNSUPPORTED_PROVIDER = "EXTERNAL_IDP_UNSUPPORTED_PROVIDER"

    /** The journey has no active node, has moved on, or the node holds no such callback. */
    const val CALLBACK_NOT_FOUND = "EXTERNAL_IDP_CALLBACK_NOT_FOUND"

    /** An argument is invalid, such as a blank provider name or a redirect URI without a scheme. */
    const val CONFIG_ERROR = "EXTERNAL_IDP_CONFIG_ERROR"

    /** No foreground activity was available to present the provider's sign-in. */
    const val ACTIVITY_UNAVAILABLE = "EXTERNAL_IDP_ACTIVITY_UNAVAILABLE"
}
