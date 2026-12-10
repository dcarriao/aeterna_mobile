class CommunityType {
  const CommunityType({required this.id, required this.label});
  final String id;
  final String label;
  factory CommunityType.fromMap(Map<String, dynamic> m) => CommunityType(id: m['id'] as String, label: m['label'] as String);
}

class Community {
  const Community({required this.id, required this.typeId, required this.name, this.description, this.role, this.membershipState});
  final int id;
  final String typeId;
  final String name;
  final String? description;
  final String? role;
  final String? membershipState;
  factory Community.fromMap(Map<String, dynamic> m) => Community(id: (m['id'] as num).toInt(), typeId: m['type_id'] as String, name: m['name'] as String, description: m['description'] as String?, role: m['role'] as String?, membershipState: m['membership_state'] as String?);
}
