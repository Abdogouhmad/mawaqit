import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mawaqit/data/models/update_channel.dart';
import 'package:mawaqit/data/models/update_manifest.dart';
import 'package:mawaqit/data/services/update_service.dart';
import 'package:mawaqit/features/settings/update_controller.dart';
import 'package:mawaqit/features/settings/update_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The notifier owns the bookkeeping that stops a silent check from turning
/// into a second prompt. These tests exercise it without HTTP, notifications or
/// a platform channel.
void main() {
  const checksum =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  UpdateManifest release(String name) => UpdateManifest(
    latestVersionCode: 12000,
    latestVersionName: name,
    apkUrl: 'https://example.com/mawaqit.apk',
    sha256: checksum,
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a failed silent check clears the previous release', () async {
    final container = ProviderContainer(
      overrides: [
        updateServiceProvider.overrideWithValue(
          _QueueService([Future<UpdateManifest?>.value()]),
        ),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(updateProvider.notifier);
    notifier.state = UpdateState(
      status: UpdateStatus.available,
      manifest: release('1.1.2'),
      checkResult: UpdateCheckResult.updateAvailable,
      dismissedVersion: 'old',
    );

    await notifier.checkForUpdates(userInitiated: false);

    final state = container.read(updateProvider);
    expect(state.status, UpdateStatus.idle);
    expect(state.manifest, isNull);
    expect(state.checkResult, isNull);
  });

  test('a slow check from the old channel cannot overwrite a switch', () async {
    final betaGate = Completer<UpdateManifest?>();
    final service = _QueueService([
      betaGate.future,
      Future.value(release('1.2.0')),
    ]);
    final container = ProviderContainer(
      overrides: [updateServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(updateProvider.notifier);
    // A hydrated beta install starts a check before the user opts back in.
    // A silent check that already opted out of notifications still exercises
    // the channel race without touching the notification plugin.
    notifier.state = notifier.state.copyWith(
      channel: UpdateChannel.beta,
      autoCheck: false,
    );

    final betaCheck = notifier.checkForUpdates(userInitiated: false);
    final switchCheck = notifier.setChannel(UpdateChannel.stable);
    betaGate.complete(release('1.1.2-beta.1'));
    await Future.wait([betaCheck, switchCheck]);

    final state = container.read(updateProvider);
    expect(service.calls, 2);
    expect(state.channel, UpdateChannel.stable);
    expect(state.manifest?.latestVersionName, '1.2.0');
  });

  test('dismissing saves a channel-aware identity', () async {
    final container = ProviderContainer(
      overrides: [updateServiceProvider.overrideWithValue(_QueueService([]))],
    );
    addTearDown(container.dispose);
    final notifier = container.read(updateProvider.notifier);
    notifier.state = UpdateState(
      status: UpdateStatus.available,
      manifest: release('1.2.0'),
      checkResult: UpdateCheckResult.updateAvailable,
      channel: UpdateChannel.beta,
    );

    await notifier.dismissUpdateBanner();

    expect(
      (await SharedPreferences.getInstance()).getString(
        '${UpdateStore.kDismissedVersionKey}_beta',
      ),
      updateIdentity('1.2.0', UpdateChannel.beta),
    );
  });

  test('a beta detour does not resurrect a dismissed stable banner', () async {
    final container = ProviderContainer(
      overrides: [
        updateServiceProvider.overrideWithValue(
          _QueueService([
            Future<UpdateManifest?>.value(),
            Future<UpdateManifest?>.value(),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(updateProvider.notifier);
    notifier.state = UpdateState(
      status: UpdateStatus.available,
      manifest: release('1.3.0'),
      checkResult: UpdateCheckResult.updateAvailable,
    );

    await notifier.dismissUpdateBanner();
    final identity = updateIdentity('1.3.0', UpdateChannel.stable);
    await notifier.setChannel(UpdateChannel.beta);
    expect(container.read(updateProvider).dismissedVersion, isNull);
    await notifier.setChannel(UpdateChannel.stable);

    expect(container.read(updateProvider).dismissedVersion, identity);
    expect(
      (await SharedPreferences.getInstance()).getString(
        UpdateStore.kDismissedVersionKey,
      ),
      identity,
    );
  });
}

/// Returns queued manifests in call order and reports every release as new, so
/// a test can focus on the notifier's state machine rather than version math.
class _QueueService extends UpdateService {
  _QueueService(this.results);

  final List<Future<UpdateManifest?>> results;
  int calls = 0;

  @override
  Future<UpdateManifest?> fetchManifest({
    UpdateChannel channel = UpdateChannel.stable,
    DateTime? now,
  }) {
    if (calls >= results.length) return Future<UpdateManifest?>.value();
    return results[calls++];
  }

  @override
  UpdateCheckResult check({
    required UpdateManifest? manifest,
    required int currentVersionCode,
    String? currentVersionName,
    UpdateChannel channel = UpdateChannel.stable,
  }) => manifest == null
      ? UpdateCheckResult.checkFailed
      : UpdateCheckResult.updateAvailable;
}
