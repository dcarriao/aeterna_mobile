class BillingPlanOption {
  const BillingPlanOption({
    required this.code,
    required this.name,
    required this.capacityBytes,
    required this.maxMembers,
    required this.isShared,
    required this.prices,
  });

  factory BillingPlanOption.fromRows(List<Map<String, dynamic>> rows) {
    final first = rows.first;
    final prices = <String, int>{};
    for (final row in rows) {
      final interval = row['billing_interval'] as String?;
      final cents = (row['amount_cents'] as num?)?.toInt();
      if (interval != null && cents != null) prices[interval] = cents;
    }
    return BillingPlanOption(
      code: first['plan_code'] as String,
      name: first['plan_name'] as String,
      capacityBytes: (first['capacity_bytes'] as num?)?.toInt(),
      maxMembers: (first['max_members'] as num?)?.toInt() ?? 1,
      isShared: first['is_shared'] == true,
      prices: prices,
    );
  }

  final String code;
  final String name;
  final int? capacityBytes;
  final int maxMembers;
  final bool isShared;
  final Map<String, int> prices;

  int? priceFor(String interval) => prices[interval];
  bool get unlimited => capacityBytes == null;
}

class BillingSpaceSummary {
  const BillingSpaceSummary({
    required this.spaceId,
    required this.ownerPessoaId,
    required this.planCode,
    required this.planName,
    required this.capacityBytes,
    required this.consumptionBytes,
    required this.reservedBytes,
    required this.availableBytes,
    required this.storageState,
    required this.billingState,
    required this.memberCount,
    required this.memberLimit,
    required this.isOwner,
  });

  factory BillingSpaceSummary.fromMap(Map<String, dynamic> map) {
    return BillingSpaceSummary(
      spaceId: (map['space_id'] as num).toInt(),
      ownerPessoaId: (map['owner_pessoa_id'] as num).toInt(),
      planCode: map['plan_code'] as String,
      planName: map['plan_name'] as String,
      capacityBytes: (map['capacity_bytes'] as num?)?.toInt(),
      consumptionBytes: (map['consumption_bytes'] as num?)?.toInt() ?? 0,
      reservedBytes: (map['reserved_bytes'] as num?)?.toInt() ?? 0,
      availableBytes: (map['available_bytes'] as num?)?.toInt(),
      storageState: map['storage_state'] as String? ?? 'normal',
      billingState: map['billing_state'] as String? ?? 'active',
      memberCount: (map['member_count'] as num?)?.toInt() ?? 0,
      memberLimit: (map['member_limit'] as num?)?.toInt() ?? 1,
      isOwner: map['is_owner'] == true,
    );
  }

  final int spaceId;
  final int ownerPessoaId;
  final String planCode;
  final String planName;
  final int? capacityBytes;
  final int consumptionBytes;
  final int reservedBytes;
  final int? availableBytes;
  final String storageState;
  final String billingState;
  final int memberCount;
  final int memberLimit;
  final bool isOwner;

  bool get unlimited => capacityBytes == null;
  bool get overCapacity => capacityBytes != null && consumptionBytes > capacityBytes!;
}

class BillingSpaceMember {
  const BillingSpaceMember({
    required this.spaceId,
    required this.pessoaId,
    required this.name,
    required this.email,
    required this.role,
    required this.status,
    required this.individualBytes,
    required this.individualReservedBytes,
    required this.spaceConsumptionBytes,
    required this.spaceCapacityBytes,
  });

  factory BillingSpaceMember.fromMap(Map<String, dynamic> map) {
    return BillingSpaceMember(
      spaceId: (map['space_id'] as num).toInt(),
      pessoaId: (map['pessoa_id'] as num).toInt(),
      name: map['nome'] as String? ?? 'Participante',
      email: map['email'] as String? ?? '',
      role: map['role'] as String? ?? 'member',
      status: map['status'] as String? ?? 'active',
      individualBytes: (map['individual_bytes'] as num?)?.toInt() ?? 0,
      individualReservedBytes: (map['individual_reserved_bytes'] as num?)?.toInt() ?? 0,
      spaceConsumptionBytes: (map['space_consumption_bytes'] as num?)?.toInt() ?? 0,
      spaceCapacityBytes: (map['space_capacity_bytes'] as num?)?.toInt(),
    );
  }

  final int spaceId;
  final int pessoaId;
  final String name;
  final String email;
  final String role;
  final String status;
  final int individualBytes;
  final int individualReservedBytes;
  final int spaceConsumptionBytes;
  final int? spaceCapacityBytes;

  bool get isOwner => role == 'owner';
}

class BillingSpaceInvitation {
  const BillingSpaceInvitation({
    required this.id,
    required this.spaceId,
    required this.invitedPessoaId,
    required this.invitedEmail,
    required this.status,
    required this.expiresAt,
    required this.createdAt,
    required this.createdByPessoaId,
    required this.tokenHash,
  });

  factory BillingSpaceInvitation.fromMap(Map<String, dynamic> map) {
    return BillingSpaceInvitation(
      id: (map['id'] as num).toInt(),
      spaceId: (map['space_id'] as num).toInt(),
      invitedPessoaId: (map['invited_pessoa_id'] as num?)?.toInt(),
      invitedEmail: map['invited_email'] as String?,
      status: map['status'] as String? ?? 'pending',
      expiresAt: DateTime.tryParse(map['expires_at'] as String? ?? '') ?? DateTime.now(),
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ?? DateTime.now(),
      createdByPessoaId: (map['created_by_pessoa_id'] as num?)?.toInt(),
      tokenHash: map['token_hash'] as String? ?? '',
    );
  }

  final int id;
  final int spaceId;
  final int? invitedPessoaId;
  final String? invitedEmail;
  final String status;
  final DateTime expiresAt;
  final DateTime createdAt;
  final int? createdByPessoaId;
  final String tokenHash;

  bool get pending => status == 'pending' && expiresAt.isAfter(DateTime.now());
}

class BillingMobileSnapshot {
  const BillingMobileSnapshot({
    required this.space,
    required this.members,
    required this.invitations,
    required this.preservation,
  });

  final BillingSpaceSummary? space;
  final List<BillingSpaceMember> members;
  final List<BillingSpaceInvitation> invitations;
  final BillingPreservationNotice? preservation;
}

class BillingPreservationNotice {
  const BillingPreservationNotice({
    required this.caseId,
    required this.status,
    required this.reason,
    required this.startedAt,
    required this.selectionDeadline,
    required this.daysRemaining,
    required this.capacityBytes,
    required this.consumptionBytes,
    required this.availableBytes,
  });

  factory BillingPreservationNotice.fromMap(Map<String, dynamic> map) {
    return BillingPreservationNotice(
      caseId: (map['case_id'] as num).toInt(),
      status: map['status'] as String,
      reason: map['reason'] as String,
      startedAt: DateTime.parse(map['started_at'] as String),
      selectionDeadline: DateTime.parse(map['selection_deadline_at'] as String),
      daysRemaining: (map['days_remaining'] as num).toInt(),
      capacityBytes: (map['capacity_bytes'] as num?)?.toInt(),
      consumptionBytes: (map['consumption_bytes'] as num).toInt(),
      availableBytes: (map['available_bytes'] as num?)?.toInt(),
    );
  }

  final int caseId;
  final String status;
  final String reason;
  final DateTime startedAt;
  final DateTime selectionDeadline;
  final int daysRemaining;
  final int? capacityBytes;
  final int consumptionBytes;
  final int? availableBytes;
}

class PreservedMemoryOption {
  const PreservedMemoryOption({
    required this.memoryId,
    required this.title,
    required this.eventDate,
    required this.physicalBytes,
    required this.selected,
  });

  factory PreservedMemoryOption.fromMap(Map<String, dynamic> map) {
    return PreservedMemoryOption(
      memoryId: (map['memoria_id'] as num).toInt(),
      title: map['titulo'] as String? ?? 'Memória sem título',
      eventDate: DateTime.tryParse(map['data_evento'] as String? ?? ''),
      physicalBytes: (map['physical_bytes'] as num?)?.toInt() ?? 0,
      selected: map['selected'] == true,
    );
  }

  final int memoryId;
  final String title;
  final DateTime? eventDate;
  final int physicalBytes;
  final bool selected;
}

class PreservationSelectionSummary {
  const PreservationSelectionSummary({
    required this.caseId,
    required this.capacityBytes,
    required this.selectedBytes,
    required this.availableBytes,
    required this.daysRemaining,
    required this.deadline,
  });

  factory PreservationSelectionSummary.fromMap(Map<String, dynamic> map) {
    return PreservationSelectionSummary(
      caseId: (map['case_id'] as num).toInt(),
      capacityBytes: (map['capacity_bytes'] as num?)?.toInt(),
      selectedBytes: (map['consumption_selected_bytes'] as num?)?.toInt() ?? 0,
      availableBytes: (map['available_bytes'] as num?)?.toInt(),
      daysRemaining: (map['days_remaining'] as num?)?.toInt() ?? 0,
      deadline: DateTime.parse(map['selection_deadline_at'] as String),
    );
  }

  final int caseId;
  final int? capacityBytes;
  final int selectedBytes;
  final int? availableBytes;
  final int daysRemaining;
  final DateTime deadline;

  bool get unlimited => capacityBytes == null;
}
