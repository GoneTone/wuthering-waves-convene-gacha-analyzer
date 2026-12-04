import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/services/android/log_access_platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/android/wireless_blocker_vendor.dart';

/// 回傳固定廠牌的平台替身。
class _Platform extends LogAccessPlatform {
  _Platform(this._manufacturer);

  /// 回傳的 `Build.MANUFACTURER`。
  final String _manufacturer;

  @override
  Future<String> manufacturer() async => _manufacturer;
}

void main() {
  test('samsung in any case or padding maps to samsung', () {
    for (final m in ['samsung', 'Samsung', 'SAMSUNG', ' samsung ']) {
      expect(wirelessBlockerVendorOf(m), WirelessBlockerVendor.samsung);
    }
  });

  test('other or empty manufacturers map to null', () {
    for (final m in ['Google', 'Xiaomi', 'OPPO', '']) {
      expect(wirelessBlockerVendorOf(m), isNull);
    }
  });

  for (final (manufacturer, vendor, show) in [
    ('samsung', WirelessBlockerVendor.samsung, true),
    ('Google', null, false),
    ('', null, false),
  ]) {
    test(
      'manufacturer "$manufacturer" resolves to $vendor, hint $show',
      () async {
        final container = ProviderContainer(
          overrides: [
            logAccessPlatformProvider.overrideWithValue(
              _Platform(manufacturer),
            ),
          ],
        );
        addTearDown(container.dispose);
        expect(container.read(showSamsungAutoBlockerHintProvider), isFalse);
        expect(
          await container.read(wirelessBlockerVendorProvider.future),
          vendor,
        );
        expect(container.read(showSamsungAutoBlockerHintProvider), show);
      },
    );
  }

  test('provider reads the manufacturer from the platform', () async {
    final container = ProviderContainer(
      overrides: [
        logAccessPlatformProvider.overrideWithValue(_Platform('samsung')),
      ],
    );
    addTearDown(container.dispose);
    expect(
      await container.read(wirelessBlockerVendorProvider.future),
      WirelessBlockerVendor.samsung,
    );
  });
}
