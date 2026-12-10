import 'package:flutter_test/flutter_test.dart';
import 'package:aeterna_mobile/models/community.dart';

void main() {
  test('decodes community membership and lifecycle fields', () {
    final community = Community.fromMap({
      'id': 42,
      'type_id': 'family',
      'name': 'Família',
      'description': 'Privada',
      'role': 'administrator',
      'membership_state': 'active',
    });
    expect(community.id, 42);
    expect(community.role, 'administrator');
    expect(community.membershipState, 'active');
  });

  test('decodes community type', () {
    final type = CommunityType.fromMap({'id': 'club', 'label': 'Clube'});
    expect(type.id, 'club');
    expect(type.label, 'Clube');
  });
}
