import 'package:flutter_test/flutter_test.dart';

import 'package:aeterna_mobile/services/google_play_billing_service.dart';

void main() {
  test('M16 mantém os cinco produtos Google sem duplicidades', () {
    expect(GooglePlayBillingService.productIds, hasLength(5));
    expect(GooglePlayBillingService.productIds.toSet(), hasLength(5));
    expect(GooglePlayBillingService.productIds, containsAll(<String>[
      'aeterna_200mb',
      'aeterna_500mb',
      'aeterna_1gb',
      'aeterna_2gb',
      'aeterna_unlimited',
    ]));
  });
}
