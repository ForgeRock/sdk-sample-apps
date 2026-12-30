/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

package com.pingidentity.flutter.externalidp

import io.flutter.embedding.engine.plugins.FlutterPlugin

/** Registers the generated [PingExternalIdpHostApi] Pigeon channel. */
class PingExternalIdpPlugin : FlutterPlugin {
    private var api: ExternalIdpHostApiImpl? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        api = ExternalIdpHostApiImpl()
        PingExternalIdpHostApi.setUp(binding.binaryMessenger, api)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        PingExternalIdpHostApi.setUp(binding.binaryMessenger, null)
        api?.shutdown()
        api = null
    }
}
