/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import Foundation
import PingJourney
import PingOidc
import PingOrchestrate
import ping_core

/// Implements the generated `PingJourneyHostApi`: `configureJourney`/`start` build the native
/// `Journey` and cache the current node per `journeyId`; `next()` applies submitted callback
/// values onto the cached `ContinueNode` and advances the flow.
final class JourneyHostApiImpl: PingJourneyHostApi, @unchecked Sendable {
    private let lock = NSLock()

    /// Most recent `ContinueNode` per journeyId, for future callback re-resolution.
    private var continueNodeMap: [String: ContinueNode] = [:]

    /// Serializes `next()` per journeyId so a double-submit can't race two callback applications.
    private let nextSerializer = KeyedSerialExecutor()

    func configureJourney(config: JourneyConfigMessage, completion: @escaping (Result<String, Error>) -> Void) {
        Task {
            do {
                let journeyId = try await JourneyClientFactory.create(config)
                completion(.success(journeyId))
            } catch {
                completion(.failure(JourneyErrorMapper.from(JourneyErrorCodes.configure, error)))
            }
        }
    }

    func start(
        journeyId: String,
        name: String,
        options: StartOptionsMessage,
        completion: @escaping (Result<NodeMessage, Error>) -> Void
    ) {
        Task {
            guard let journey = await resolveJourney(journeyId) else {
                completion(.failure(JourneyErrorMapper.from(
                    JourneyErrorCodes.start, JourneyHostApiError.journeyNotFound(journeyId)
                )))
                return
            }
            let node = await journey.start(name) { startOptions in
                startOptions.forceAuth = options.forceAuth
                startOptions.noSession = options.noSession
            }
            setNode(journeyId: journeyId, node: node)
            completion(.success(JourneyNodeMapper.map(node)))
        }
    }

    func next(
        journeyId: String,
        values: [CallbackValueMessage?],
        completion: @escaping (Result<NodeMessage, Error>) -> Void
    ) {
        Task {
            do {
                let message = try await nextSerializer.run(key: journeyId) { [self] in
                    guard let currentNode = self.activeContinueNode(journeyId) else {
                        throw JourneyHostApiError.stateError(
                            "No active ContinueNode found for journeyId=\(journeyId)"
                        )
                    }
                    try JourneyCallbackValueApplier.apply(currentNode, values: values.compactMap { $0 })
                    let nextNode = await currentNode.next()
                    self.setNode(journeyId: journeyId, node: nextNode)
                    return JourneyNodeMapper.map(nextNode)
                }
                completion(.success(message))
            } catch {
                completion(.failure(JourneyErrorMapper.from(JourneyErrorCodes.next, error)))
            }
        }
    }

    func resume(
        journeyId: String,
        uri: String,
        completion: @escaping (Result<NodeMessage, Error>) -> Void
    ) {
        Task {
            do {
                let message = try await nextSerializer.run(key: journeyId) { [self] in
                    let url = try JourneyResumeUri.validated(uri)
                    guard let journey = await self.resolveJourney(journeyId) else {
                        throw JourneyHostApiError.journeyNotFound(journeyId)
                    }
                    let node = await journey.resume(url)
                    switch node {
                    // A rejected resume (stale/used link) is a failed operation, not a node to
                    // render — surfaced as a typed error. The previously cached node, if any, is
                    // left untouched.
                    case let errorNode as ErrorNode:
                        let reason = errorNode.message.isEmpty
                            ? "The resume link was rejected by the server"
                            : errorNode.message
                        throw PigeonError(code: JourneyErrorCodes.resume, message: reason, details: "exchange")
                    case let failureNode as FailureNode:
                        throw failureNode.cause
                    default:
                        self.setNode(journeyId: journeyId, node: node)
                        return JourneyNodeMapper.map(node)
                    }
                }
                completion(.success(message))
            } catch {
                completion(.failure(JourneyErrorMapper.from(JourneyErrorCodes.resume, error)))
            }
        }
    }

    func getSession(journeyId: String, completion: @escaping (Result<SessionMessage?, Error>) -> Void) {
        Task {
            guard let handle = await resolveHandle(journeyId) else {
                completion(.failure(JourneyErrorMapper.from(
                    JourneyErrorCodes.getSession, JourneyHostApiError.journeyNotFound(journeyId)
                )))
                return
            }
            guard handle.hasOidc, let user = await handle.journey.journeyUser() else {
                completion(.success(nil))
                return
            }
            let tokenResult = await user.token()
            switch tokenResult {
            case .success(let token):
                var userInfoMap: [String?: Any?]? = nil
                let uiResult = await user.userinfo(cache: false)
                switch uiResult {
                case .success(let userInfo):
                    userInfoMap = userInfo as? [String?: Any?]
                case .failure(let error):
                    NSLog("JourneyHostApiImpl: userinfo() failed for journeyId=%@: %@", journeyId, "\(error)")
                }
                let session = SessionMessage(
                    accessToken: token.accessToken,
                    refreshToken: token.refreshToken,
                    idToken: token.idToken,
                    tokenType: token.tokenType,
                    scope: token.scope,
                    expiresIn: token.expiresIn,
                    userInfo: userInfoMap
                )
                completion(.success(session))
            case .failure(let error):
                completion(.failure(JourneyErrorMapper.from(JourneyErrorCodes.getSession, error)))
            }
        }
    }

    func refreshToken(journeyId: String, completion: @escaping (Result<SessionMessage, Error>) -> Void) {
        Task {
            switch await requireOidcUser(journeyId, operation: "refreshToken", code: JourneyErrorCodes.refreshToken) {
            case .failure(let error):
                completion(.failure(error))
                return
            case .success(let user):
                let refreshResult = await user.refresh()
                switch refreshResult {
                case .success(let token):
                    // userInfo is deliberately nil here — claims are fetched separately
                    // via getUserInfo, so callers keep whatever they already loaded.
                    let session = SessionMessage(
                        accessToken: token.accessToken,
                        refreshToken: token.refreshToken,
                        idToken: token.idToken,
                        tokenType: token.tokenType,
                        scope: token.scope,
                        expiresIn: token.expiresIn
                    )
                    completion(.success(session))
                case .failure(let error):
                    completion(.failure(JourneyErrorMapper.from(
                        JourneyErrorCodes.refreshToken, error
                    )))
                }
            }
        }
    }

    func revokeToken(journeyId: String, completion: @escaping (Result<Void, Error>) -> Void) {
        Task {
            switch await requireOidcUser(journeyId, operation: "revokeToken", code: JourneyErrorCodes.revokeToken) {
            case .failure(let error):
                completion(.failure(error))
                return
            case .success(let user):
                // Native swallows server-side revocation errors, matching ping_oidc's revoke.
                await user.revoke()
                completion(.success(()))
            }
        }
    }

    func getUserInfo(journeyId: String, cache: Bool, completion: @escaping (Result<[String?: Any?], Error>) -> Void) {
        Task {
            switch await requireOidcUser(journeyId, operation: "getUserInfo", code: JourneyErrorCodes.getUserInfo) {
            case .failure(let error):
                completion(.failure(error))
                return
            case .success(let user):
                // cache is always passed explicitly — the native SDKs' own defaults differ
                // (Android false, iOS true).
                let uiResult = await user.userinfo(cache: cache)
                switch uiResult {
                case .success(let userInfo):
                    completion(.success(userInfo as? [String?: Any?] ?? [:]))
                case .failure(let error):
                    completion(.failure(JourneyErrorMapper.from(
                        JourneyErrorCodes.getUserInfo, error
                    )))
                }
            }
        }
    }

    /// Resolves the OIDC user for the token-command methods, returning a typed
    /// failure when the Journey has no OIDC configuration or no user session —
    /// unlike `getSession`, which is a query and returns nil instead (nil =
    /// "nothing to show"; a command must fail loudly). The caller completes
    /// with the returned error, if any.
    private func requireOidcUser(
        _ journeyId: String,
        operation: String,
        code: String
    ) async -> Result<any User, Error> {
        guard let handle = await resolveHandle(journeyId) else {
            return .failure(JourneyErrorMapper.from(
                code, JourneyHostApiError.journeyNotFound(journeyId)
            ))
        }
        if !handle.hasOidc {
            return .failure(JourneyErrorMapper.from(
                code,
                JourneyHostApiError.stateError(
                    "\(operation) requires OIDC configuration; this Journey has none (journeyId=\(journeyId))"
                )
            ))
        }
        guard let user = await handle.journey.journeyUser() else {
            return .failure(JourneyErrorMapper.from(
                code,
                JourneyHostApiError.stateError(
                    "No user session for journeyId=\(journeyId) — complete the Journey first"
                )
            ))
        }
        return .success(user)
    }

    func signOff(journeyId: String, completion: @escaping (Result<Bool, Error>) -> Void) {
        Task {
            guard let handle = await resolveHandle(journeyId) else {
                completion(.failure(JourneyErrorMapper.from(
                    JourneyErrorCodes.signOff, JourneyHostApiError.journeyNotFound(journeyId)
                )))
                return
            }
            let signOffResult = await handle.journey.signOff()
            if case .failure(let error) = signOffResult {
                completion(.failure(JourneyErrorMapper.from(JourneyErrorCodes.signOff, error)))
                return
            }
            if handle.hasOidc {
                let user = await handle.journey.journeyUser()
                await user?.logout()
            }
            clearNodeState(journeyId: journeyId)
            completion(.success(true))
        }
    }

    func dispose(journeyId: String, completion: @escaping (Result<Void, Error>) -> Void) {
        Task {
            clearNodeState(journeyId: journeyId)
            await nextSerializer.remove(key: journeyId)
            await CoreRuntime.journeyRegistry.remove(journeyId)
            completion(.success(()))
        }
    }

    private func resolveJourney(_ journeyId: String) async -> Journey? {
        await resolveHandle(journeyId)?.journey
    }

    private func resolveHandle(_ journeyId: String) async -> JourneyHandle? {
        await CoreRuntime.journeyRegistry.resolve(journeyId) as? JourneyHandle
    }

    private func activeContinueNode(_ journeyId: String) -> ContinueNode? {
        lock.lock()
        defer { lock.unlock() }
        return continueNodeMap[journeyId]
    }

    private func setNode(journeyId: String, node: Node) {
        lock.lock()
        defer { lock.unlock() }
        if let continueNode = node as? ContinueNode {
            continueNodeMap[journeyId] = continueNode
        } else {
            continueNodeMap.removeValue(forKey: journeyId)
        }
    }

    /// Closes the cached `ContinueNode` (mirrors Android's `removeJourney()`) before dropping it,
    /// so any `Closeable` actions on the last node get a chance to release resources.
    private func clearNodeState(journeyId: String) {
        lock.lock()
        defer { lock.unlock() }
        continueNodeMap.removeValue(forKey: journeyId)?.close()
    }
}

enum JourneyHostApiError: Error, CustomStringConvertible {
    case journeyNotFound(String)
    case unsupported(String)
    case stateError(String)
    case callbackApply(String)
    case argument(String)

    /// Plain message text, matching Kotlin's `IllegalStateException.message`/etc. shape rather
    /// than Swift's default enum-case reflection (e.g. `stateError("...")`).
    var description: String {
        switch self {
        case .journeyNotFound(let message),
             .unsupported(let message),
             .stateError(let message),
             .callbackApply(let message),
             .argument(let message):
            return message
        }
    }
}
