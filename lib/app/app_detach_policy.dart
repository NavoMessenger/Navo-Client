import 'package:flutter/foundation.dart';

/// Android's Application owns the foreground engine beyond Activity detach.
/// Desktop/iOS engines retain their existing orderly native shutdown barrier.
bool shouldShutdownRuntimeOnDetach(TargetPlatform platform) =>
    platform != TargetPlatform.android;
