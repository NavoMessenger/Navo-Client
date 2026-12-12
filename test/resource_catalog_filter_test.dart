import 'package:flutter_test/flutter_test.dart';
import 'package:navo/resource/resource_catalog.dart';
import 'package:navo/resource/resource_controller.dart';

ResourceEntry _entry({
  required String id,
  required String title,
  String username = 'uname',
  ResourceKind kind = ResourceKind.channel,
  required String category,
  String description = '',
  String language = 'all',
  bool recommended = false,
  int promoScore = 0,
}) {
  return ResourceEntry(
    id: id,
    title: title,
    username: username,
    kind: kind,
    category: category,
    description: description,
    language: language,
    recommended: recommended,
    promoScore: promoScore,
  );
}

void main() {
  final catalog = [
    _entry(id: 'a', title: 'Alpha', category: 'tech', recommended: true, promoScore: 30),
    _entry(id: 'b', title: 'Beta', category: 'tech', promoScore: 90),
    _entry(id: 'c', title: 'Gamma', category: 'news', recommended: true, promoScore: 10),
    _entry(
      id: 'd',
      title: 'Delta',
      category: 'tech',
      recommended: true,
      promoScore: 50,
      language: 'zh',
    ),
  ];

  group('ResourceController.filterCatalog', () {
    test('recommendedOnly returns only recommended entries', () {
      final out = ResourceController.filterCatalog(
        catalog,
        recommendedOnly: true,
      );
      expect(out.map((e) => e.id), ['d', 'a', 'c']); // 得分 50/30/10 降序
      expect(out.every((e) => e.recommended), isTrue);
    });

    test('default returns all entries sorted by score', () {
      final out = ResourceController.filterCatalog(catalog);
      expect(out.map((e) => e.id), ['b', 'd', 'a', 'c']);
    });

    test('category filter combines with recommendedOnly', () {
      final out = ResourceController.filterCatalog(
        catalog,
        category: 'tech',
        recommendedOnly: true,
      );
      expect(out.map((e) => e.id), ['d', 'a']);
    });

    test('query filter combines with recommendedOnly', () {
      final out = ResourceController.filterCatalog(
        catalog,
        query: 'alp',
        recommendedOnly: true,
      );
      expect(out.map((e) => e.id), ['a']);
    });

    test('language filter combines with recommendedOnly', () {
      final out = ResourceController.filterCatalog(
        catalog,
        language: 'zh',
        recommendedOnly: true,
      );
      expect(out.map((e) => e.id), ['d']);
    });

    test('recommendedFirst pins recommended entries first', () {
      final out = ResourceController.filterCatalog(
        catalog,
        category: 'tech',
        recommendedFirst: true,
      );
      expect(out.take(2).map((e) => e.id), ['d', 'a']);
      expect(out.last.id, 'b');
    });
  });
}
