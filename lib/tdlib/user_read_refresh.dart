import 'dart:async';

final _userReadRefreshKey = Object();
bool get isUserReadRefresh => Zone.current[_userReadRefreshKey] == true;

/// Explicit retry/refresh only. Async work spawned by the callback retains the
/// intent; page entry and lifecycle callbacks do not inherit it by default.
T runUserReadRefresh<T>(T Function() action) =>
    runZoned(action, zoneValues: {_userReadRefreshKey: true});
