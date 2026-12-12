import 'package:flutter/foundation.dart';

/// UI state for the global search page. Search results continue to live in
/// `_SearchViewModel`; this controller owns only the query/selection/chrome
/// values that used to trigger whole-page [State.setState].
class SearchUiController extends ChangeNotifier {
  String _query = '';
  int _tabIndex = 0;
  bool _openingFailed = false;
  Object? _openingSummary;

  String get query => _query;
  int get tabIndex => _tabIndex;
  bool get openingFailed => _openingFailed;
  Object? get openingSummary => _openingSummary;

  void setQuery(String value) {
    if (_query == value) return;
    _query = value;
    notifyListeners();
  }

  void setTabIndex(int value) {
    if (_tabIndex == value) return;
    _tabIndex = value;
    notifyListeners();
  }

  void setOpeningFailed(bool value) {
    if (_openingFailed == value) return;
    _openingFailed = value;
    notifyListeners();
  }

  void setOpeningSummary(Object? value) {
    if (_openingSummary == value) return;
    _openingSummary = value;
    notifyListeners();
  }
}
