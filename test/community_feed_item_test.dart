import 'package:flutter_test/flutter_test.dart';
import 'package:aeterna_mobile/models/community_feed_item.dart';

void main() {
  test('decodes feed item with community context', () {
    final item = CommunityFeedItem.fromMap({'memoria_id': 9, 'titulo': 'Encontro', 'conteudo': 'Memória', 'data_criacao': '2026-12-10T12:00:00Z', 'community_id': 3, 'community_name': 'Família', 'source': 'community'});
    expect(item.memoryId, 9);
    expect(item.communityName, 'Família');
    expect(item.source, 'community');
  });
}
