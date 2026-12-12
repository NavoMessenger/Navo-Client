enum PresentationMutationKind { created, updated, removed, reordered }

class PresentationChangeDiagnostics {
  PresentationChangeDiagnostics._();

  static int _successfulMutations = 0;
  static int _reconcileRequests = 0;
  static int _noChangeCloses = 0;
  static int _changedCloses = 0;

  static void recordClose({required bool changed}) {
    if (changed) {
      _changedCloses++;
    } else {
      _noChangeCloses++;
    }
  }

  static Map<String, int> get debugSnapshot => <String, int>{
    'successful_mutations': _successfulMutations,
    'reconcile_requests': _reconcileRequests,
    'no_change_closes': _noChangeCloses,
    'changed_closes': _changedCloses,
  };
}

class PresentationMutation<T> {
  const PresentationMutation({
    required this.kind,
    required this.id,
    this.value,
  });

  final PresentationMutationKind kind;
  final Object id;
  final T? value;
}

/// Accumulates successful mutations while a route or sheet is open.
///
/// The tracker is deliberately independent of Navigator return values so a
/// system back gesture or a barrier dismissal cannot turn a real mutation into
/// an apparent cancellation. Callers inspect [snapshot] after the presentation
/// closes and do nothing when it is empty.
class PresentationChangeTracker<T> {
  final List<PresentationMutation<T>> _mutations = [];
  final Set<Object> _affectedKeys = {};
  bool _requiresReconcile = false;

  bool get changed =>
      _mutations.isNotEmpty || _affectedKeys.isNotEmpty || _requiresReconcile;

  void record(
    PresentationMutationKind kind,
    Object id, {
    T? value,
    bool requiresReconcile = false,
  }) {
    PresentationChangeDiagnostics._successfulMutations++;
    _mutations.add(PresentationMutation<T>(kind: kind, id: id, value: value));
    _affectedKeys.add(id);
    if (requiresReconcile && !_requiresReconcile) {
      PresentationChangeDiagnostics._reconcileRequests++;
    }
    _requiresReconcile = _requiresReconcile || requiresReconcile;
  }

  void markAffected(Object key, {bool requiresReconcile = false}) {
    _affectedKeys.add(key);
    if (requiresReconcile && !_requiresReconcile) {
      PresentationChangeDiagnostics._reconcileRequests++;
    }
    _requiresReconcile = _requiresReconcile || requiresReconcile;
  }

  PresentationChangeSet<T> get snapshot => PresentationChangeSet<T>._(
    List.unmodifiable(_mutations),
    Set.unmodifiable(_affectedKeys),
    _requiresReconcile,
  );
}

class PresentationChangeSet<T> {
  const PresentationChangeSet._(
    this.mutations,
    this.affectedKeys,
    this.requiresReconcile,
  );

  const PresentationChangeSet.empty()
    : mutations = const [],
      affectedKeys = const {},
      requiresReconcile = false;

  final List<PresentationMutation<T>> mutations;
  final Set<Object> affectedKeys;
  final bool requiresReconcile;

  bool get changed =>
      mutations.isNotEmpty || affectedKeys.isNotEmpty || requiresReconcile;
}
