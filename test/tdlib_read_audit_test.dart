import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';
import '../tool/audit_tdlib_reads.dart';

ReadAudit audit(String source) {
  final result = ReadAudit('lib/example.dart', source);
  parseString(content: source, throwIfDiagnostics: false).unit.accept(result);
  return result;
}

void main() {
  test('rejects automatic current-state snapshots', () {
    expect(
      audit(
        "void _onUpdate(){ td.query({'@type':'getCurrentState'}); }",
      ).violations,
      isNotEmpty,
    );
    expect(
      audit(
        "void refreshUnreadCounts(){ td.query({'@type':'getCurrentState'}); }",
      ).violations,
      isEmpty,
    );
  });
  test('rejects polling reads and unconditional full-info forces', () {
    expect(
      audit(
        "void start(){Timer.periodic(duration,(_){td.query({'@type':'getChat','chat_id':1});});}",
      ).violations,
      isNotEmpty,
    );
    expect(
      audit('void load(){store.getUserFullInfo(1,force:true);}').violations,
      isNotEmpty,
    );
    expect(
      audit('void retry(){store.getUserFullInfo(1,force:true);}').violations,
      isEmpty,
    );
  });
  test('includes wrapped actions and dynamic request entrypoints', () {
    final result = audit(
      "void load(){action('getGroupCallStreams');td.query(request);}",
    );
    expect(
      result.records.map((r) => r['method']),
      containsAll(['getGroupCallStreams', 'query']),
    );
  });
}
