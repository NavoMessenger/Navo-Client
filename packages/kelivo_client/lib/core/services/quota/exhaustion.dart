// Kelivo 00870b9. Keep ordinary rate limits distinct from exhausted plans.
import '../../models/provider_oauth.dart';
import '../api/chat_api_helpers.dart' show UsageLimitException;
import '../api/retry_policy.dart' show httpStatusFromError;

final _emptyBalance = RegExp(
  r'insufficient[_ ](?:account[_ ])?(?:balance|credits)|credit balance is too low|余额不足',
  caseSensitive: false,
);
final _emptyQuota = RegExp(
  r'GoUsageLimitError|usage_limit_reached|insufficient_quota|quota_exceeded|(?:weekly|monthly|5[ -]hour|subscription|usage) (?:usage )?limit (?:has been )?(?:reached|exceeded)|额度已用完',
  caseSensitive: false,
);

/// An ordinary HTTP 429 can be transient and must retain normal retry policy.
bool knownQuotaFailure(Object error) {
  if (error is UsageLimitException) return true;
  if (error is ProviderOAuthException) {
    return error.kind == ProviderOAuthFailure.quotaExceeded;
  }
  final status = httpStatusFromError(error);
  if (status != null && !const {400, 402, 403, 429}.contains(status)) {
    return false;
  }
  final text = error.toString();
  return status == 402 ||
      _emptyQuota.hasMatch(text) ||
      _emptyBalance.hasMatch(text);
}
