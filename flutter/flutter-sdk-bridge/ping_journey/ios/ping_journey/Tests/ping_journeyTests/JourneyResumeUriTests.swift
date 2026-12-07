/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import XCTest
@testable import ping_journey

/// Unit tests for `JourneyResumeUri.validated`.
final class JourneyResumeUriTests: XCTestCase {

    func testAcceptsCustomSchemeLinkWithSuspendedId() throws {
        let url = try JourneyResumeUri.validated("com.pingidentity.flutter.journey://resume?suspendedId=abc123")

        XCTAssertEqual(url.scheme, "com.pingidentity.flutter.journey")
    }

    func testAcceptsHttpsLinkWithOtherParameters() throws {
        XCTAssertNoThrow(
            try JourneyResumeUri.validated("https://example.com/am?realm=alpha&suspendedId=xyz&authIndexType=service")
        )
    }

    func testRejectsEmptyUri() {
        assertArgumentError("   ")
    }

    func testRejectsMalformedUri() {
        assertArgumentError("http://[::1?suspendedId=abc")
    }

    func testRejectsUriWithNoQueryString() {
        assertArgumentError("app://resume")
    }

    func testRejectsUriWithoutSuspendedId() {
        assertArgumentError("app://resume?other=1")
    }

    func testRejectsBlankSuspendedId() {
        assertArgumentError("app://resume?suspendedId=")
    }

    private func assertArgumentError(_ raw: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try JourneyResumeUri.validated(raw), file: file, line: line) { error in
            guard case JourneyHostApiError.argument = error else {
                return XCTFail("Expected .argument, got \(error)", file: file, line: line)
            }
        }
    }
}
