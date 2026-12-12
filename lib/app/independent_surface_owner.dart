import 'package:flutter/foundation.dart';

/// Immutable account identity captured before opening an independent surface.
///
/// The generation makes an otherwise identical A -> B -> A transition distinct,
/// so callbacks from the first A can never mutate the second A's windows.
@immutable
class IndependentSurfaceOwner {
  const IndependentSurfaceOwner({
    required this.accountSlot,
    required this.clientId,
    required this.generation,
  });

  final int accountSlot;
  final int clientId;
  final int generation;
}
