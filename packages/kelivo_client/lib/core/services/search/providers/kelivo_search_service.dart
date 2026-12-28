import 'package:flutter/material.dart';

import '../search_service.dart';

class KelivoSearchService extends SearchService<KelivoOptions> {
  KelivoSearchService({super.client});

  @override
  String get name => '–';

  @override
  Widget description(BuildContext context) => const SizedBox.shrink();

  @override
  Future<SearchResult> search({
    required String query,
    required SearchCommonOptions commonOptions,
    required KelivoOptions serviceOptions,
  }) async {
    throw StateError('This legacy search service is unavailable.');
  }
}
