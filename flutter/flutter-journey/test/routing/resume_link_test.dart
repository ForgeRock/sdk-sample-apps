/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter_journey/routing/resume_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ResumeLink.matches', () {
    test('matches the custom-scheme link', () {
      expect(
        ResumeLink.matches(
          Uri.parse(
            'com.pingidentity.flutter.journey://resume?suspendedId=abc',
          ),
        ),
        isTrue,
      );
    });

    test('matches the bare /resume path', () {
      expect(ResumeLink.matches(Uri.parse('/resume?suspendedId=abc')), isTrue);
    });

    test('matches a link with no suspendedId, so it can surface an error', () {
      expect(
        ResumeLink.matches(
          Uri.parse('com.pingidentity.flutter.journey://resume'),
        ),
        isTrue,
      );
    });

    test('ignores other routes and other schemes', () {
      expect(ResumeLink.matches(Uri.parse('/journey')), isFalse);
      expect(ResumeLink.matches(Uri.parse('/success')), isFalse);
      expect(ResumeLink.matches(Uri.parse('other.app://resume?x=1')), isFalse);
    });
  });

  group('ResumeLink.location', () {
    test('keeps only the query parameters', () {
      expect(
        ResumeLink.location(
          Uri.parse(
            'com.pingidentity.flutter.journey://resume?suspendedId=a%2Bb',
          ),
        ),
        '/resume?suspendedId=a%2Bb',
      );
    });

    test('has no query when the link has none', () {
      expect(
        ResumeLink.location(
          Uri.parse('com.pingidentity.flutter.journey://resume'),
        ),
        '/resume',
      );
    });
  });
}
