import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';

Color serviceMessageBackgroundColor(BuildContext context) =>
    glassNoticeColor(context);

Color serviceMessageForegroundColor(BuildContext context) =>
    context.colors.textPrimary;
