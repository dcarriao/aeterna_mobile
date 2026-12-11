import 'package:flutter_test/flutter_test.dart';

import 'package:aeterna_mobile/services/apple_storekit_service.dart';

void main() {
  test('M15 mantém o catálogo Apple aprovado sem duplicidades', () {
    expect(AppleStoreKitService.productIds, hasLength(10));
    expect(AppleStoreKitService.productIds.toSet(), hasLength(10));
    expect(AppleStoreKitService.productIds, containsAll(<String>[
      'aeterna_200mb_monthly',
      'aeterna_200mb_yearly',
      'aeterna_500mb_monthly',
      'aeterna_500mb_yearly',
      'aeterna_1gb_monthly',
      'aeterna_1gb_yearly',
      'aeterna_2gb_monthly',
      'aeterna_2gb_yearly',
      'aeterna_unlimited_monthly',
      'aeterna_unlimited_yearly',
    ]));
  });
}
