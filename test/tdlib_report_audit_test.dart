import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_read_cache.dart';
import '../tool/audit_tdlib_reports.dart' as audit;

void main() {
  test('report commands can never be cached or failure latched', () {
    expect(
      audit.reportMethods.intersection({
        ...TdReadCache.methods,
        ...TdReadCache.transientMethods,
      }),
      isEmpty,
    );
  });
  test('report audit rejects command routed through read cache', () {
    const source =
        "void read(){ readCache.read(1, {'@type': 'viewMessages'}, fetch); }";
    final result = audit.ReportAudit('lib/example.dart', source);
    parseString(content: source).unit.accept(result);
    expect(result.rows.single['method'], 'viewMessages');
    expect(result.violations, isNotEmpty);
  });
  test(
    'report audit includes backend events and dynamic transport entry points',
    () {
      const source =
          "void observe(){ reports.send(id, request); ResourceApi.reportEvent(entryDbId:3); }";
      final result = audit.ReportAudit('lib/example.dart', source);
      parseString(content: source).unit.accept(result);
      expect(
        result.rows.map((r) => r['kind']),
        containsAll(['dynamic-transport-review', 'backend-or-sdk-report']),
      );
    },
  );
}
