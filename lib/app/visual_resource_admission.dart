import 'package:flutter/foundation.dart';

/// Process-wide admission gate for reconstructible visual resources.
///
/// It deliberately has no Flutter or media dependencies so chat widgets can
/// consult it without creating lifecycle import cycles.  System sleep closes
/// the gate before releasing resources; wake opens it only after native
/// teardown and stable layout have completed.
class VisualResourceAdmission extends ChangeNotifier {
  VisualResourceAdmission._();

  static final shared = VisualResourceAdmission._();

  bool _open = true;

  bool get isOpen => _open;

  void setOpen(bool value) {
    if (_open == value) return;
    _open = value;
    notifyListeners();
  }
}
