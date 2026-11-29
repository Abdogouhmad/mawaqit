import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mawaqit/data/models/update_channel.dart';
import 'package:mawaqit/data/models/update_manifest.dart';
import 'package:mawaqit/data/services/update_service.dart';

/// The two committed manifests are the contract between CI and every installed
/// device. They are checked in (not generated at test time) so a broken release
/// commit fails CI before a device is ever told about it.
void main() {
  const checksum =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const service = UpdateService();

  UpdateManifest load(String path) {
    final decoded = jsonDecode(File(path).readAsStringSync());
    return UpdateManifest.fromJson(decoded as Map<String, dynamic>);
  }

  UpdateManifest release({
    required String version,
    required int code,
    required UpdateChannel channel,
  }) => UpdateManifest(
    latestVersionName: version,
    latestVersionCode: code,
    channel: channel.storageKey,
    isPrerelease: channel == UpdateChannel.beta,
    releaseNotes: 'notes',
    apkUrl: 'https://example.com/mawaqit.apk',
    sha256: checksum,
  );

  test('the stable manifest is a verifiable stable release', () {
    final manifest = load('update_manifest.json');
    expect(manifest.channel, UpdateChannel.stable.storageKey);
    expect(manifest.channelType, UpdateChannel.stable);
    expect(manifest.isPrerelease, isFalse);
    expect(manifest.isInstallable, isTrue);
    expect(parseUpdateVersion(manifest.latestVersionName), isNotNull);
    expect(manifest.publishedAt, isNotNull);
    expect(
      manifest.apkUrl,
      contains(
        '/download/v${manifest.latestVersionName}/'
        'mawaqit-v${manifest.latestVersionName}-universal.apk',
      ),
    );
  });

  test('the beta manifest is a verifiable prerelease on its own track', () {
    final manifest = load('update_manifest_beta.json');
    expect(manifest.channel, UpdateChannel.beta.storageKey);
    expect(manifest.channelType, UpdateChannel.beta);
    expect(manifest.isPrerelease, isTrue);
    expect(manifest.isInstallable, isTrue);
    expect(
      parseUpdateVersion(manifest.latestVersionName)!.prerelease,
      isNotEmpty,
    );
    expect(manifest.publishedAt, isNotNull);
    expect(
      manifest.apkUrl,
      contains(
        '/download/v${manifest.latestVersionName}/'
        'mawaqit-v${manifest.latestVersionName}-universal.apk',
      ),
    );
  });

  test('stable 1.2.0 is offered 1.3.0', () {
    expect(
      service.check(
        manifest: release(
          version: '1.3.0',
          code: 10300,
          channel: UpdateChannel.stable,
        ),
        currentVersionCode: 10200,
        currentVersionName: '1.2.0',
      ),
      UpdateCheckResult.updateAvailable,
    );
  });

  test('beta 1.1.2-beta.1 is offered 1.3.0-beta.1', () {
    expect(
      service.check(
        manifest: release(
          version: '1.3.0-beta.1',
          code: 10300,
          channel: UpdateChannel.beta,
        ),
        currentVersionCode: 10102,
        currentVersionName: '1.1.2-beta.1',
        channel: UpdateChannel.beta,
      ),
      UpdateCheckResult.updateAvailable,
    );
  });

  test('a stable user opting into beta sees the newer prerelease', () {
    expect(
      service.check(
        manifest: release(
          version: '1.3.0-beta.1',
          code: 10300,
          channel: UpdateChannel.beta,
        ),
        currentVersionCode: 10200,
        currentVersionName: '1.2.0',
        channel: UpdateChannel.beta,
      ),
      UpdateCheckResult.updateAvailable,
    );
  });

  test('neither channel can cross-prompt from the other manifest', () {
    final stable = release(
      version: '1.3.0',
      code: 10300,
      channel: UpdateChannel.stable,
    );
    final beta = release(
      version: '1.3.0-beta.1',
      code: 10300,
      channel: UpdateChannel.beta,
    );
    expect(
      service.check(
        manifest: stable,
        currentVersionCode: 10200,
        currentVersionName: '1.2.0',
        channel: UpdateChannel.beta,
      ),
      UpdateCheckResult.checkFailed,
    );
    expect(
      service.check(
        manifest: beta,
        currentVersionCode: 10200,
        currentVersionName: '1.2.0',
      ),
      UpdateCheckResult.checkFailed,
    );
  });

  test('beta dispatch cannot publish a plain stable version', () {
    final workflow = File('.github/workflows/release.yml').readAsStringSync();
    expect(workflow, contains(r'=~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9A-Za-z.-]+$'));
  });
}
