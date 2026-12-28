import 'package:flutter/foundation.dart';

import 'access.dart';

/// A provider's initial read may finish after a back gesture, lock or account
/// change. Detached results must never notify a former pane's listeners.
mixin ActivationNotifier on ChangeNotifier {
  final _activation = ClientAccess.active;
  bool _detached = false;

  @override
  void notifyListeners() {
    if (_detached || _activation?.valid == false) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _detached = true;
    super.dispose();
  }
}
