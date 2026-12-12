import 'package:flutter/widgets.dart';

import '../components/desktop.dart';

/// Layout selection only. Navigation is exclusively owned by go_router.
bool usesSplitLayout(BuildContext context) => isSplitChrome(context);
