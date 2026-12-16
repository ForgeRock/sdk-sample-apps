/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation
import PingExternalIdP
import ping_core

/// The server-registered type of the Journey callback that offers the provider choice.
let selectIdpCallbackType = "SelectIdPCallback"

/// The server-registered type of the Journey callback that signs the user in with a provider.
let idpCallbackType = "IdPCallback"

/// Implements the generated `PingExternalIdpHostApi`.
///
/// Stateless: the live `SelectIdpCallback` / `IdpCallback` is resolved on every call from the
/// Journey's handle (`ping_core`'s `ActiveNodeAccess`), under the same lock that serializes the
/// Journey's `next()`.
///
/// `authorize` holds that lock for as long as the provider's sign-in is on screen, so a `next()` or
/// restart on the same journey waits until the user finishes or cancels. The sample app blocks its
/// own UI while a request is in flight, which keeps that from being observable.
///
/// The provider's token never leaves the native callback: neither call returns it.
final class ExternalIdpHostApiImpl: PingExternalIdpHostApi, @unchecked Sendable {
    private let authorizer: any IdpAuthorizing

    init(authorizer: any IdpAuthorizing = NativeIdpAuthorizer()) {
        self.authorizer = authorizer
    }

    func select(
        journeyId: String,
        nodeSerial: Int64,
        callbackIndex: Int64,
        provider: String,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let name = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            completion(.failure(PigeonError(
                code: ExternalIdpErrorCodes.configError,
                message: "A provider name is required to select an identity provider.",
                details: "argument"
            )))
            return
        }
        Task {
            do {
                let handle = try await CoreRuntime.journeyRegistry.requireActiveNode(journeyId)
                // `nodeSerial` names the node the Dart callback came from; if the Journey has moved
                // on, `withItem` rejects the call instead of selecting on a different node.
                try await handle.withItem(
                    nodeSerial: nodeSerial,
                    type: selectIdpCallbackType,
                    index: Int(callbackIndex)
                ) { item in
                    guard let selectCallback = item as? SelectIdpCallback else {
                        throw ExternalIdpHostApiError.argumentError(
                            "Callback at index \(callbackIndex) is not a SelectIdPCallback"
                        )
                    }
                    selectCallback.value = name
                }
                completion(.success(()))
            } catch {
                completion(.failure(
                    ExternalIdpErrorMapper.from(error, defaultCode: ExternalIdpErrorCodes.configError)
                ))
            }
        }
    }

    func authorize(
        journeyId: String,
        nodeSerial: Int64,
        callbackIndex: Int64,
        redirectUri: String?,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        // Only the browser-based Apple flow on Android uses a redirect URI; iOS signs in with
        // Apple natively. It is still validated, so a bad value fails the same way on both platforms.
        let uri = redirectUri?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let uri, !uri.isEmpty, uri.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) == nil {
            completion(.failure(PigeonError(
                code: ExternalIdpErrorCodes.configError,
                message: "The redirect URI must include a URI scheme, such as com.example.app://callback.",
                details: "argument"
            )))
            return
        }
        let authorizer = self.authorizer
        Task {
            do {
                let handle = try await CoreRuntime.journeyRegistry.requireActiveNode(journeyId)
                try await handle.withItem(
                    nodeSerial: nodeSerial,
                    type: idpCallbackType,
                    index: Int(callbackIndex)
                ) { item in
                    guard let idpCallback = item as? IdpCallback else {
                        throw ExternalIdpHostApiError.argumentError(
                            "Callback at index \(callbackIndex) is not an IdPCallback"
                        )
                    }
                    switch await authorizer.authorize(idpCallback) {
                    case .signedIn:
                        return
                    case .cancelled:
                        throw IdpSignInFailure.cancelled
                    case .failed(let exception):
                        throw IdpSignInFailure.failed(exception)
                    }
                }
                completion(.success(()))
            } catch {
                completion(.failure(
                    ExternalIdpErrorMapper.from(error, defaultCode: ExternalIdpErrorCodes.authorizeError)
                ))
            }
        }
    }
}
