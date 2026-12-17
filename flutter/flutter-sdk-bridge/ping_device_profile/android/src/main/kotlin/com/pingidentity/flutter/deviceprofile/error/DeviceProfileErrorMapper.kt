/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.deviceprofile.error

import com.pingidentity.flutter.deviceprofile.FlutterError

/**
 * Classifies a native failure into a Pigeon [FlutterError] carrying a stable per-operation
 * [FlutterError.code] plus a small `type` classification in [FlutterError.details], surfaced to
 * Dart as `PingException.type`. Mirrors the sibling modules' mappers.
 *
 * The [SecurityException] -> `permission` branch is defensive only: the native `device-profile`
 * SDK (2.2.0) never throws it for a denied location permission. It catches every exception in the
 * location step and completes the collection with location omitted, so a denial reaches Dart as a
 * successful `collect()`, not as an error.
 */
internal object DeviceProfileErrorMapper {
    /** Wraps a caught [Throwable] as a classified [FlutterError], unless it already is one. */
    fun fromThrowable(code: String, throwable: Throwable): FlutterError {
        if (throwable is FlutterError) return throwable
        val type =
            when (throwable) {
                is IllegalArgumentException -> "argument"
                is IllegalStateException -> "state"
                is SecurityException -> "permission"
                is UnsupportedOperationException -> "unsupported"
                else -> "unknown"
            }
        return FlutterError(code, throwable.message ?: throwable.toString(), type)
    }
}

/** Classifies this [Result]'s failure, if any, via [DeviceProfileErrorMapper.fromThrowable]. */
internal fun <T> Result<T>.classifyError(code: String): Result<T> {
    val error = exceptionOrNull() ?: return this
    return Result.failure(DeviceProfileErrorMapper.fromThrowable(code, error))
}
