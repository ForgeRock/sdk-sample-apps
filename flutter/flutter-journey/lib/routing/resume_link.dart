/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

/// The deep link an Email Suspend node's emailed button opens: `<scheme>://resume?suspendedId=…`.
///
/// [scheme] must match the one registered in the Android manifest's intent filter and in the iOS
/// `Info.plist`'s `CFBundleURLTypes` — see the README — and the "return URL" configured on the
/// Email Suspend node in the journey.
abstract final class ResumeLink {
  /// The custom URL scheme this app registers for the link.
  static const scheme = 'com.pingidentity.flutter.journey';

  /// The link's host.
  static const host = 'resume';

  /// The in-app route the link is rewritten to.
  static const path = '/resume';

  /// Whether [uri] is the resume link, however the platform presents it to the router: the full
  /// custom-scheme URI, or just its `/resume` path.
  ///
  /// A link without a `suspendedId` still matches, so a malformed link surfaces as an error on the
  /// resume screen rather than as a "page not found".
  static bool matches(Uri uri) =>
      uri.path == path || (uri.scheme == scheme && uri.host == host);

  /// The `/resume?…` location [uri] is rewritten to, keeping only its query parameters.
  static String location(Uri uri) => Uri(
    path: path,
    queryParameters: uri.queryParameters.isEmpty ? null : uri.queryParameters,
  ).toString();
}
