import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import '../components/photo_avatar.dart';
import '../components/viewport_visibility.dart';
import '../theme/app_theme.dart';
import 'bot_description.dart';
import 'inline_animation_view.dart';
import 'link_handler.dart';

class BotDescriptionCard extends StatefulWidget {
  const BotDescriptionCard({super.key, required this.description});
  final BotDescription description;
  @override
  State<BotDescriptionCard> createState() => _BotDescriptionCardState();
}

class _BotDescriptionCardState extends State<BotDescriptionCard>
    with WidgetsBindingObserver {
  bool _foreground = true;
  final _links = <TapGestureRecognizer>[];
  void _clearLinks() {
    for (final link in _links) { link.dispose(); }
    _links.clear();
  }
  List<InlineSpan> _text(BuildContext context) {
    _clearLinks();
    final text = widget.description.text;
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final match in RegExp(r'https?://[^\s]+').allMatches(text)) {
      spans.add(TextSpan(text: text.substring(offset, match.start)));
      final url = match.group(0)!;
      final recognizer = TapGestureRecognizer()..onTap = () => openLink(context, url);
      _links.add(recognizer);
      spans.add(TextSpan(text: url, recognizer: recognizer,
        style: TextStyle(color: context.colors.linkBlue)));
      offset = match.end;
    }
    spans.add(TextSpan(text: text.substring(offset)));
    return spans;
  }
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _foreground = state == AppLifecycleState.resumed);
  }
  @override
  void dispose() {
    _clearLinks();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final data = widget.description;
    final colors = context.colors;
    return LayoutBuilder(builder: (context, constraints) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Center(child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400),
            child: ClipRRect(borderRadius: BorderRadius.circular(AppRadius.sheet),
              child: ColoredBox(color: Theme.of(context).colorScheme.surface,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (data.animation != null || data.photoSizes.isNotEmpty)
                      LayoutBuilder(builder: (context, box) => AspectRatio(
                        aspectRatio: data.width / data.height,
                        child: ViewportVisibility(useGlobalBounds: true,
                          builder: (context, visible) {
                            final image = data.imageFor(box.maxWidth * MediaQuery.devicePixelRatioOf(context));
                            if (data.animation != null && visible && _foreground &&
                                !MediaQuery.disableAnimationsOf(context)) {
                              return InlineAnimationView(file: data.animation!, thumb: image,
                                cornerRadius: 0, fit: BoxFit.contain);
                            }
                            return visible ? TDImage(photo: image, cornerRadius: 0,
                              fit: BoxFit.contain, cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).ceil())
                              : const SizedBox.expand();
                          }),
                      )),
                    if (data.text.isNotEmpty) Padding(
                      padding: const EdgeInsets.all(16),
                      child: SelectableText.rich(TextSpan(children: _text(context)),
                        style: TextStyle(fontSize: AppTextSize.bodyLarge, color: colors.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        )),
      ),
    ));
  }
}
