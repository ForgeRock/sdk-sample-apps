/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Flutter
import PingExternalIdPFacebook
import PingExternalIdPGoogle
import UIKit

/// Registers the generated `PingExternalIdpHostApi` Pigeon channel, and routes the URLs Google and
/// Facebook sign-in return through to those SDKs, so an app needs no `AppDelegate` code for them.
public class PingExternalIdpPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
    private var api: ExternalIdpHostApiImpl?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = PingExternalIdpPlugin()
        let api = ExternalIdpHostApiImpl()
        instance.api = api
        PingExternalIdpHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: api)
        // An app on the UIScene lifecycle receives URLs on its scene delegate, one on the classic
        // lifecycle on its application delegate; Flutter calls the matching one.
        registrar.addApplicationDelegate(instance)
        registrar.addSceneDelegate(instance)
        registrar.publish(instance)
    }

    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        PingExternalIdpHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
        api = nil
    }

    public func application(
        _ application: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        MainActor.assumeIsolated {
            ProviderUrlHandler.handle(url, application: application, options: options)
        }
    }

    public func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
        MainActor.assumeIsolated {
            var handled = false
            for context in URLContexts {
                let result = ProviderUrlHandler.handle(context.url, application: UIApplication.shared, options: nil)
                handled = result || handled
            }
            return handled
        }
    }
}

/// Hands a URL to the provider SDK it belongs to.
///
/// Flutter asks plugins in turn until one handles a URL, so this must answer truthfully: claiming a
/// URL that is not its own would keep it from the app's own deep links.
@MainActor
enum ProviderUrlHandler {
    /// Whether [url] is a Facebook login return: its scheme is exactly the one Facebook registers for
    /// the app, `fb<FacebookAppID>` followed by `FacebookUrlSchemeSuffix` when the app sets one, both
    /// read from [infoDictionary] (the app's `Info.plist`). Schemes compare case-insensitively.
    ///
    /// `FacebookHandler.handleOpenURL` answers `true` for any URL, so it is only called for these. A
    /// looser test, such as any scheme starting with `fb`, would swallow the app's own links (`fbpromo://`
    /// or a Journey resume link that happens to start that way). An app with no `FacebookAppID` cannot
    /// sign in with Facebook, so nothing is claimed for it.
    nonisolated static func isFacebookUrl(
        _ url: URL,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary
    ) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let appId = (infoDictionary?["FacebookAppID"] as? String)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !appId.isEmpty
        else { return false }
        let suffix = (infoDictionary?["FacebookUrlSchemeSuffix"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return scheme == "fb\(appId)\(suffix)".lowercased()
    }

    /// Routes [url] to Google and, when it looks like Facebook's, to Facebook. Returns whether either
    /// took it.
    static func handle(
        _ url: URL,
        application: UIApplication,
        options: [UIApplication.OpenURLOptionsKey: Any]?
    ) -> Bool {
        var handled = GoogleHandler.handleOpenURL(application, url: url, options: options)
        if isFacebookUrl(url) {
            handled = FacebookHandler.handleOpenURL(application, url: url, options: options) || handled
        }
        return handled
    }
}
