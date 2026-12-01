/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.journey

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

/** Unit tests for [JourneyResumeUri.requireSuspendedId]. */
class JourneyResumeUriTest {

    @Test
    fun `returns suspendedId from a custom-scheme link`() {
        val id = JourneyResumeUri.requireSuspendedId(
            "com.pingidentity.flutter.journey://resume?suspendedId=abc123",
        )

        assertEquals("abc123", id)
    }

    @Test
    fun `returns suspendedId from an https link with other parameters`() {
        val id = JourneyResumeUri.requireSuspendedId(
            "https://example.com/am?realm=alpha&suspendedId=xyz&authIndexType=service",
        )

        assertEquals("xyz", id)
    }

    @Test
    fun `url-decodes the suspendedId`() {
        val id = JourneyResumeUri.requireSuspendedId("app://resume?suspendedId=a%2Bb%3D")

        assertEquals("a+b=", id)
    }

    @Test
    fun `rejects an empty uri`() {
        assertFailsWith<IllegalArgumentException> { JourneyResumeUri.requireSuspendedId("  ") }
    }

    @Test
    fun `rejects a malformed uri`() {
        assertFailsWith<IllegalArgumentException> {
            JourneyResumeUri.requireSuspendedId("http://[::1?suspendedId=abc")
        }
    }

    @Test
    fun `rejects a uri with no query string`() {
        assertFailsWith<IllegalArgumentException> {
            JourneyResumeUri.requireSuspendedId("app://resume")
        }
    }

    @Test
    fun `rejects a uri without suspendedId`() {
        assertFailsWith<IllegalArgumentException> {
            JourneyResumeUri.requireSuspendedId("app://resume?other=1")
        }
    }

    @Test
    fun `rejects a blank suspendedId`() {
        assertFailsWith<IllegalArgumentException> {
            JourneyResumeUri.requireSuspendedId("app://resume?suspendedId=")
        }
    }
}
