class ContentReport {
  const ContentReport({required this.id, required this.targetType, required this.targetId, required this.reason, required this.status, required this.createdAt});
  final int id; final String targetType; final int targetId; final String reason; final String status; final DateTime createdAt;
  factory ContentReport.fromMap(Map<String,dynamic> m)=>ContentReport(id:(m['id'] as num).toInt(),targetType:m['target_type'] as String,targetId:(m['target_id'] as num).toInt(),reason:m['reason'] as String,status:m['status'] as String,createdAt:DateTime.parse(m['created_at'].toString()));
}
