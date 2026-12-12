/// Serializes duplicate store callbacks for the same transaction. Completion
/// happens only after verified entitlement delivery; failures remain retryable.
class PlusPurchaseDelivery {
  final Map<String, Future<void>> _pending = {};
  Future<void> run(
    String key, {
    required Future<Map<String, dynamic>> Function() verify,
    required Future<void> Function(Map<String, dynamic>) grant,
    required Future<void> Function() complete,
  }) => _pending[key] ??=
      (() async {
        final entitlement = await verify();
        await grant(entitlement);
        await complete();
      })().whenComplete(() {
        _pending.remove(key);
      });
}
