import 'package:Kelivo/core/services/sandbox/environment_dependencies.dart';
import 'dart:async';

import 'package:Kelivo/core/providers/environment_provider.dart';
import 'package:Kelivo/core/services/sandbox/environment_manager.dart';
import 'package:Kelivo/core/services/sandbox/mirror_service.dart';
import 'package:Kelivo/core/services/sandbox/mobile_workspace_bootstrap.dart';

import 'package:flutter/foundation.dart';
import '../../../navo/features.dart';
import '../../../navo/access.dart';
import 'desktop_process_runtime.dart';
import 'workspace_runtime.dart';

class WorkspaceStack {
  const WorkspaceStack({
    this.runtime,
    this.environmentManager,
    this.mirrors,
    this.dependencies,
  });

  final EnvironmentDependencies? dependencies;
  final WorkspaceRuntime? runtime;
  final EnvironmentManager? environmentManager;
  final MirrorService? mirrors;
}

/// Builds the process-wide workspace stack for the current platform.
///
/// A missing sandbox must never fall back to an unrestricted user shell.
Future<WorkspaceStack> createWorkspaceStack({
  required EnvironmentProvider env,
}) async {
  if (!ClientFeatures.tools) return const WorkspaceStack();
  final owner = ClientAccess.active;
  if ((defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows) &&
      owner != null &&
      await DesktopProcessRuntime.available()) {
    owner.check();
    return WorkspaceStack(runtime: DesktopProcessRuntime());
  }
  final mobile = await createMobileWorkspaceStack(env: env);
  if (mobile == null) {
    return const WorkspaceStack();
  }
  return WorkspaceStack(
    runtime: mobile.runtime,
    environmentManager: mobile.manager,
    mirrors: mobile.mirrors,
    dependencies: mobile.dependencies,
  );
}

/// Registers [stack.runtime] when present and refreshes provider status.
void applyWorkspaceStack(
  WorkspaceRuntimeProvider provider,
  WorkspaceStack stack,
) {
  final runtime = stack.runtime;
  if (runtime != null) {
    provider.register(runtime);
  }
  unawaited(provider.refresh());
}
