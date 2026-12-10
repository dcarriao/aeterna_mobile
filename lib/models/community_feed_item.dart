class CommunityFeedItem {
  const CommunityFeedItem({required this.memoryId, required this.title, required this.content, required this.createdAt, this.communityId, this.communityName, required this.source});
  final int memoryId;
  final String title;
  final String content;
  final DateTime createdAt;
  final int? communityId;
  final String? communityName;
  final String source;
  factory CommunityFeedItem.fromMap(Map<String, dynamic> m) => CommunityFeedItem(memoryId: (m['memoria_id'] as num).toInt(), title: (m['titulo'] as String?) ?? '', content: (m['conteudo'] as String?) ?? '', createdAt: DateTime.parse(m['data_criacao'].toString()), communityId: (m['community_id'] as num?)?.toInt(), communityName: m['community_name'] as String?, source: (m['source'] as String?) ?? 'community');
}
