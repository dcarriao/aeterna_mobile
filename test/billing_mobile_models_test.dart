import 'package:aeterna_mobile/models/billing_mobile_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('agrupa preços mensais e anuais sem valores duplicados no app', () {
    final plan = BillingPlanOption.fromRows([
      {
        'plan_code': 'fixture_shared',
        'plan_name': 'Plano fixture',
        'capacity_bytes': 200000000,
        'max_members': 10,
        'is_shared': true,
        'billing_interval': 'month',
        'currency': 'BRL',
        'amount_cents': 999,
      },
      {
        'plan_code': 'fixture_shared',
        'plan_name': 'Plano fixture',
        'capacity_bytes': 200000000,
        'max_members': 10,
        'is_shared': true,
        'billing_interval': 'year',
        'currency': 'BRL',
        'amount_cents': 9999,
      },
    ]);

    expect(plan.priceFor('month'), 999);
    expect(plan.priceFor('year'), 9999);
    expect(plan.isShared, isTrue);
    expect(plan.unlimited, isFalse);
  });

  test('representa plano ilimitado e consumo acima da capacidade', () {
    final summary = BillingSpaceSummary.fromMap({
      'space_id': 1,
      'owner_pessoa_id': 2,
      'plan_code': 'unlimited',
      'plan_name': 'Ilimitado',
      'capacity_bytes': null,
      'consumption_bytes': 900000000,
      'reserved_bytes': 100,
      'available_bytes': null,
      'storage_state': 'normal',
      'billing_state': 'active',
      'member_count': 1,
      'member_limit': 10,
      'is_owner': true,
    });

    expect(summary.unlimited, isTrue);
    expect(summary.overCapacity, isFalse);

    final limited = BillingSpaceSummary.fromMap({
      'space_id': 1,
      'owner_pessoa_id': 2,
      'plan_code': 'free',
      'plan_name': 'Gratuito',
      'capacity_bytes': 50000000,
      'consumption_bytes': 60000000,
      'reserved_bytes': 0,
      'available_bytes': 0,
      'storage_state': 'at_limit',
      'billing_state': 'active',
      'member_count': 1,
      'member_limit': 1,
      'is_owner': true,
    });

    expect(limited.overCapacity, isTrue);
  });

  test('convite pendente expira pelo horário recebido do backend', () {
    final invitation = BillingSpaceInvitation.fromMap({
      'id': 1,
      'space_id': 2,
      'invited_pessoa_id': 3,
      'invited_email': null,
      'status': 'pending',
      'expires_at': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
      'created_at': DateTime.now().toIso8601String(),
      'created_by_pessoa_id': 2,
      'token_hash': 'fixture-token',
    });

    expect(invitation.pending, isTrue);
  });

  test('preservação transforma prazo e capacidade do RPC em aviso mobile', () {
    final notice = BillingPreservationNotice.fromMap({
      'case_id': 7,
      'status': 'open',
      'reason': 'cancelation',
      'started_at': '2026-12-01T00:00:00Z',
      'selection_deadline_at': '2027-03-01T00:00:00Z',
      'days_remaining': 80,
      'capacity_bytes': 50000000,
      'consumption_bytes': 60000000,
      'available_bytes': 0,
    });

    expect(notice.status, 'open');
    expect(notice.daysRemaining, 80);
    expect(notice.consumptionBytes, greaterThan(notice.capacityBytes!));
  });

  test('seleção preservada usa tamanho físico e estado do backend', () {
    final memory = PreservedMemoryOption.fromMap({
      'case_id': 4,
      'memoria_id': 9,
      'titulo': 'Memória compartilhada',
      'data_evento': '2024-05-01',
      'physical_bytes': 40000000,
      'selected': true,
    });
    final summary = PreservationSelectionSummary.fromMap({
      'case_id': 4,
      'capacity_bytes': 50000000,
      'consumption_selected_bytes': 40000000,
      'available_bytes': 10000000,
      'days_remaining': 73,
      'selection_deadline_at': '2027-03-01T00:00:00Z',
    });

    expect(memory.selected, isTrue);
    expect(memory.physicalBytes, 40000000);
    expect(summary.availableBytes, 10000000);
    expect(summary.daysRemaining, 73);
  });
}
