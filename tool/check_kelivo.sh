#!/usr/bin/env bash
# Host + embedded client offline regression. Run flutter pub get once first.
set -euo pipefail
cd "$(dirname "$0")/.."
unset NAVO_NVIDIA_LIVE NAVO_SUMMARY_LIVE_EVAL NAVO_TEST_PERSONAL_API_KEY
options=(--no-pub --concurrency=2)
if [[ -n "${NAVO_UI_PREVIEW_DIR:-}" ]]; then
  options+=("--dart-define=NAVO_UI_PREVIEW_DIR=$NAVO_UI_PREVIEW_DIR")
fi
flutter test "${options[@]}" \
  test/{telegram_ai_migration,telegram_direct,telegram_fixed_reply,ai_assistant_view,ai_selection_menu,ai_client,ai_subscription,chatgpt_plan_images,ai_client_widget,ai_workspace,kelivo_coverage,kelivo_compatibility,kelivo_interaction,kelivo_modules,kelivo_schedule,kelivo_device_contract,kelivo_loopback}_test.dart \
  test/{navo_router,chat_tools,chat_tools_preview,ai_parse,ai_gateway_resource_contract}_test.dart \
  test/{summary_controller_defaults,summary_quality_regression,summary_share_render}_test.dart \
  test/{chat_history_export,chat_input_glass,chat_input_panel_restore,chat_input_send_permissions,chat_summary_projection}_test.dart \
  test/{draft_text_parse,draft_session_store,remote_draft_sync,account_backup_lifecycle_source,icloud_account_backup}_test.dart \
  test/{composer_text_layout,composer_panel_focus_policy,composer_update_isolation,adaptive_workspace,release_account_safety}_test.dart \
  test/{notification_open_dispatch,notification_open_intent,notification_platform_contract,notification_quick_action}_test.dart \
  test/{notification_message_target,notification_open_coordinator,notification_behavior,notification_duplicate_delivery}_test.dart \
  test/{liquid_glass_best_practices,navigation_row_architecture,community_badge_pricing,badge_nft_transfer}_test.dart
