//
//  td_flood_guard.dart
//
//  统一识别 TDLib 限流（429 / FLOOD_WAIT）并解析等待秒数。
//  所有可能触发限流的高频查询（searchPublicChat / searchPublicChats /
//  searchMessages / joinChat 等）在 catch 中用它给出明确提示，
//  避免静默吞错让用户以为“没结果 / 打不开”。
//

import 'td_client.dart';

/// 是否 TDLib 限流错误（429 Too Many Requests / FLOOD_WAIT）。
bool isRateLimited(Object err) => err is TdError && err.code == 429;

/// 解析 429 的等待秒数（clamp 到 1..30），解析失败回退 3 秒。
int floodWaitSeconds(Object err) {
  if (err is TdError && err.code == 429) {
    final m = RegExp(r'\d+').firstMatch(err.message);
    if (m != null) {
      final v = int.tryParse(m.group(0)!);
      if (v != null && v > 0) return v.clamp(1, 30);
    }
  }
  return 3;
}
