import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/constants.dart';

void main() {
  group('ApiConstants', () {
    test('uses configured API_BASE_URL when provided', () {
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: false,
          configuredBaseUrl: ' https://api.example.com ',
        ),
        'https://api.example.com',
      );
    });

    test('release accepts a usable HTTPS service base URL', () {
      for (final value in [
        'http://example.test',
        'https:/missing-host',
        'local',
        'https://stage.example.test:65536',
        'https://stage.example.test:0',
        'https://stage.example.test:bad',
        'https://user:password@stage.example.test',
        'https://stage.example.test/api?debug=true',
        'https://stage.example.test/api#base',
        'https://stage example.test',
      ]) {
        expect(
          () => ApiConstants.resolveBaseUrl(
            isProductionBuild: true,
            configuredBaseUrl: value,
          ),
          throwsStateError,
        );
      }
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: true,
          configuredBaseUrl: 'https://stage.example.test:8443/api',
        ),
        'https://stage.example.test:8443/api',
      );
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: false,
          configuredBaseUrl: 'http://localhost:8000',
        ),
        'http://localhost:8000',
      );
    });

    test('uses production backend for production builds without override', () {
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: true,
          configuredBaseUrl: '',
        ),
        'https://pickstarpet.kkqin.com',
      );
    });

    test('uses local backend for development builds without override', () {
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: false,
          configuredBaseUrl: '',
        ),
        'http://10.0.2.2:8000',
      );
    });
  });
}
