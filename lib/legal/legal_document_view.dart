//
//  legal_document_view.dart
//
//  In-app reader for bundled legal markdown (privacy / terms / licenses).
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:flutter/services.dart';

import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'legal_urls.dart';
import 'package:navo/app/navo_router.dart';

enum LegalDocument { privacy, terms, licenses }

extension LegalDocumentX on LegalDocument {
  String get assetPath => switch (this) {
    LegalDocument.privacy => LegalUrls.privacyAsset,
    LegalDocument.terms => LegalUrls.termsAsset,
    LegalDocument.licenses => LegalUrls.licensesAsset,
  };

  String get hostedUrl => switch (this) {
    LegalDocument.privacy => LegalUrls.privacyPolicy,
    LegalDocument.terms => LegalUrls.termsOfService,
    LegalDocument.licenses => LegalUrls.website,
  };

  String get titleKey => switch (this) {
    LegalDocument.privacy => AppStringKeys.aboutPrivacyPolicy,
    LegalDocument.terms => AppStringKeys.aboutTermsOfService,
    LegalDocument.licenses => AppStringKeys.aboutOpenSourceLicenses,
  };
}

class LegalDocumentView extends StatefulWidget {
  const LegalDocumentView({super.key, required this.document});

  final LegalDocument document;

  static Future<void> open(BuildContext context, LegalDocument document) {
    return NavoRouter.pushPage<void>(
      context,
      LegalDocumentView(document: document),
    );
  }

  @override
  State<LegalDocumentView> createState() => _LegalDocumentViewState();
}

class _LegalDocumentViewState extends State<LegalDocumentView> {
  late final Future<String> _load = rootBundle.loadString(
    widget.document.assetPath,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(widget.document.titleKey),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: NavoPageContent(
                child: FutureBuilder<String>(
                  future: _load,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            snapshot.error.toString(),
                            style: AppTextStyle.footnote(c.textSecondary),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return Center(
                        child: SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation(
                              context.colors.action,
                            ),
                          ),
                        ),
                      );
                    }
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      child: SelectableText(
                        snapshot.data!,
                        style: AppTextStyle.callout(
                          c.textPrimary,
                        ).copyWith(height: 1.45),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
