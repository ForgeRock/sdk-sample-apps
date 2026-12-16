/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp

import android.app.Activity
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`

/**
 * Unit tests for [isUsableActivity]: the check that decides whether the activity the native SDK last
 * saw can still present a provider's sign-in. The native SDK never clears it, so a finished or
 * destroyed activity has to be recognised here.
 */
class UsableActivityTest {
    private fun activity(finishing: Boolean = false, destroyed: Boolean = false): Activity {
        val activity = mock(Activity::class.java)
        `when`(activity.isFinishing).thenReturn(finishing)
        `when`(activity.isDestroyed).thenReturn(destroyed)
        return activity
    }

    @Test
    fun `no activity is not usable`() {
        assertFalse(isUsableActivity(null))
    }

    @Test
    fun `a running activity is usable`() {
        assertTrue(isUsableActivity(activity()))
    }

    @Test
    fun `a finishing activity is not usable`() {
        assertFalse(isUsableActivity(activity(finishing = true)))
    }

    @Test
    fun `a destroyed activity is not usable`() {
        assertFalse(isUsableActivity(activity(destroyed = true)))
    }

    @Test
    fun `an activity that is both finishing and destroyed is not usable`() {
        assertFalse(isUsableActivity(activity(finishing = true, destroyed = true)))
    }
}
