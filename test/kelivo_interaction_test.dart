// Behavioral checks for assistant state, context assembly and rendering.
import 'package:flutter_test/flutter_test.dart';

import '../packages/kelivo_client/test/core/models/assistant_gradient_background_test.dart'
    as c0;
import '../packages/kelivo_client/test/core/models/context_operation_test.dart'
    as c1;
import '../packages/kelivo_client/test/core/models/conversation_test.dart'
    as c2;
import '../packages/kelivo_client/test/core/models/image_context_test.dart'
    as c3;
import '../packages/kelivo_client/test/core/services/memory/memory_block_builder_test.dart'
    as c4;
import '../packages/kelivo_client/test/core/services/memory/memory_entry_test.dart'
    as c5;
import '../packages/kelivo_client/test/core/services/memory/memory_extractor_test.dart'
    as c6;
import '../packages/kelivo_client/test/core/services/memory/memory_gatekeeper_test.dart'
    as c7;
import '../packages/kelivo_client/test/core/services/memory/memory_tokenizer_test.dart'
    as c8;
import '../packages/kelivo_client/test/core/services/skills/skill_frontmatter_test.dart'
    as c9;
import '../packages/kelivo_client/test/core/services/skills/skills_binding_test.dart'
    as c10;
import '../packages/kelivo_client/test/core/services/skills/skills_prompt_test.dart'
    as c11;
import '../packages/kelivo_client/test/core/services/world_book_activation_test.dart'
    as c12;
import '../packages/kelivo_client/test/features/home/services/context_assembly_test.dart'
    as c13;
import '../packages/kelivo_client/test/features/home/widgets/mini_map_find_entry_test.dart'
    as c14;
import '../packages/kelivo_client/test/features/world_book/world_book_import_test.dart'
    as c15;
import '../packages/kelivo_client/test/features/world_book/world_book_keywords_test.dart'
    as c16;
import '../packages/kelivo_client/test/shared/markdown/diagram_render_queue_test.dart'
    as c17;
import '../packages/kelivo_client/test/shared/markdown/highlight_adapter_test.dart'
    as c18;
import '../packages/kelivo_client/test/shared/markdown/markdown_comment_contrast_test.dart'
    as c19;
import '../packages/kelivo_client/test/shared/widgets/context_usage_details_test.dart'
    as c20;
import '../packages/kelivo_client/test/shared/widgets/context_usage_ring_test.dart'
    as c21;
import '../packages/kelivo_client/test/theme/app_font_weights_test.dart' as c22;
import '../packages/kelivo_client/test/theme/chat_bubble_style_test.dart'
    as c23;
import '../packages/kelivo_client/test/theme/theme_factory_test.dart' as c24;
import '../packages/kelivo_client/test/shared/markdown/math_adapter_test.dart'
    as c25;

void main() {
  group('assistant_gradient_background', c0.main);
  group('context_operation', c1.main);
  group('conversation', c2.main);
  group('image_context', c3.main);
  group('memory_block_builder', c4.main);
  group('memory_entry', c5.main);
  group('memory_extractor', c6.main);
  group('memory_gatekeeper', c7.main);
  group('memory_tokenizer', c8.main);
  group('skill_frontmatter', c9.main);
  group('skills_binding', c10.main);
  group('skills_prompt', c11.main);
  group('world_book_activation', c12.main);
  group('context_assembly', c13.main);
  group('mini_map_find_entry', c14.main);
  group('world_book_import', c15.main);
  group('world_book_keywords', c16.main);
  group('diagram_render_queue', c17.main);
  group('highlight_adapter', c18.main);
  // This upstream entry point is async void and registers all cases inline.
  group('markdown_comment_contrast', () {
    c19.main();
  });
  group('context_usage_details', c20.main);
  group('context_usage_ring', c21.main);
  group('app_font_weights', c22.main);
  group('chat_bubble_style', c23.main);
  group('theme_factory', c24.main);
  group('math_adapter', c25.main);
}
