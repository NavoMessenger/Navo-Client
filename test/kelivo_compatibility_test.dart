// Run the pinned upstream behavioral contracts in the host dependency graph.
import '../packages/kelivo_client/test/ask_user_interaction_service_test.dart'
    as c0;
import '../packages/kelivo_client/test/core/models/assistant_memory_fields_test.dart'
    as c1;
import '../packages/kelivo_client/test/core/models/assistant_reasoning_test.dart'
    as c2;
import '../packages/kelivo_client/test/core/models/assistant_workspace_fields_test.dart'
    as c3;
import '../packages/kelivo_client/test/core/models/conversation_mcp_settings_test.dart'
    as c4;
import '../packages/kelivo_client/test/core/models/model_spec_test.dart' as c5;
import '../packages/kelivo_client/test/core/models/scheduled_task_test.dart'
    as c6;
import '../packages/kelivo_client/test/core/models/skill_record_test.dart'
    as c7;
import '../packages/kelivo_client/test/core/models/token_usage_test.dart' as c8;
import '../packages/kelivo_client/test/core/services/api/stream/stream_chunk_decoder_test.dart'
    as c9;
import '../packages/kelivo_client/test/core/services/api/stream/stream_chunk_emit_test.dart'
    as c10;
import '../packages/kelivo_client/test/core/services/api/stream/stream_chunk_handler_test.dart'
    as c11;
import '../packages/kelivo_client/test/core/services/api/stream/stream_chunk_ids_test.dart'
    as c12;
import '../packages/kelivo_client/test/core/services/api/tool_call_cancellation_test.dart'
    as c13;
import '../packages/kelivo_client/test/core/services/scheduled_task_schedule_test.dart'
    as c14;
import '../packages/kelivo_client/test/features/home/services/tool_approval_service_test.dart'
    as c15;

void main() {
  c0.main();
  c1.main();
  c2.main();
  c3.main();
  c4.main();
  c5.main();
  c6.main();
  c7.main();
  c8.main();
  c9.main();
  c10.main();
  c11.main();
  c12.main();
  c13.main();
  c14.main();
  c15.main();
}
