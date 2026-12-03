/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.journey

import java.net.URI
import java.net.URISyntaxException
import java.net.URLDecoder

/**
 * Validates the resume URI Dart hands to `resume()` before it reaches the native SDK.
 *
 * Native `Journey.resume` silently falls back to an ordinary start when the URI carries no
 * `suspendedId`, so the bridge rejects that case itself, as an [IllegalArgumentException]
 * (classified as `argument` by `JourneyErrorMapper`). Pure `java.net.URI` rather than
 * `android.net.Uri` so it is unit-testable on the JVM.
 */
internal object JourneyResumeUri {
    private const val SUSPENDED_ID = "suspendedId"

    /** Returns the `suspendedId` carried by [raw], or throws [IllegalArgumentException]. */
    fun requireSuspendedId(raw: String): String {
        if (raw.isBlank()) throw IllegalArgumentException("Resume URI is empty")
        val query =
            try {
                URI(raw.trim()).rawQuery
            } catch (e: URISyntaxException) {
                throw IllegalArgumentException("Resume URI is malformed: ${e.reason}")
            } ?: throw IllegalArgumentException("Resume URI has no query string with $SUSPENDED_ID")

        val suspendedId =
            query
                .split('&')
                .map { it.split('=', limit = 2) }
                .firstOrNull { it[0] == SUSPENDED_ID }
                ?.getOrNull(1)
                ?.let { URLDecoder.decode(it, Charsets.UTF_8.name()) }
        if (suspendedId.isNullOrBlank()) {
            throw IllegalArgumentException("Resume URI is missing the $SUSPENDED_ID parameter")
        }
        return suspendedId
    }
}
