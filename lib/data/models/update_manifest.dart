/// Domain model for the OTA update manifest.
///
/// The manifest is a small JSON file hosted in this repo (raw GitHub URL),
/// rewritten by the release CI. Both the in-app OTA updater and the GitHub
/// Release share the same changelog text, so the manifest's [releaseNotes]
/// is *verbatim* the matching `CHANGELOG.md` section.
///
/// The in-app updater always downloads the **universal** APK, which is why
/// [apkUrl] points at the fat archive, not a per-ABI one.
library;

import 'dart:convert';

import 'package:mawaqit/data/models/update_channel.dart';

/// Strict 64-hex SHA-256 — the only checksum an update may be installed with.
final RegExp _checksumPattern = RegExp(r'^[a-fA-F0-9]{64}$');

/// A strict `major.minor.patch[-prerelease][+build]` release name.
final RegExp _semverPattern = RegExp(
  r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$',
);

/// Fallback for release names shipped before CI enforced semver (`1.1.2beta`).
///
/// Only the numeric prefix is trustworthy; the suffix is ambiguous without a
/// hyphen, so it is treated as build metadata rather than a prerelease that
/// might outrank a later manifest.
final RegExp _legacyVersionPattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)');

/// Whether [value] is a checksum we are willing to install against.
///
/// Following Keyel's OTA policy, a missing or malformed hash fails closed:
/// such a release is never offered, downloaded or handed to the installer.
bool isValidUpdateChecksum(String? value) =>
    value != null && _checksumPattern.hasMatch(value.trim());

/// Whether [url] points at an absolute HTTPS resource.
///
/// APK downloads are restricted to HTTPS so a manifest edited by anyone with
/// repo access cannot redirect the updater to plaintext HTTP.
bool isSecureUpdateUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null && uri.isAbsolute && uri.scheme.toLowerCase() == 'https';
}

class UpdateManifest {
  /// Android `versionCode` of the newest release (derived from semver).
  final int latestVersionCode;

  /// Human-facing semver string of the newest release, e.g. `0.4.0`.
  final String latestVersionName;

  /// Oldest `versionCode` the current build supports. Releases older than this
  /// are considered breaking and become a mandatory update.
  final int? minSupportedVersionCode;

  /// When true the update cannot be declined — see [minSupportedVersionCode].
  final bool mandatory;

  /// The matching `CHANGELOG.md` section, injected by CI — shown in-app.
  final String releaseNotes;

  /// Direct download URL of the universal APK.
  final String apkUrl;

  /// SHA-256 of that exact APK, verified before anything is installed.
  final String? sha256;

  /// Size of the APK in bytes, when the manifest publishes it.
  final int? size;

  /// Release channel published in the manifest (`stable` by default).
  final String channel;

  /// Whether the manifest describes a pre-release build.
  final bool isPrerelease;

  /// When the release was published, when the manifest carries it.
  final DateTime? publishedAt;

  const UpdateManifest({
    required this.latestVersionCode,
    required this.latestVersionName,
    this.minSupportedVersionCode,
    this.mandatory = false,
    this.releaseNotes = '',
    required this.apkUrl,
    this.sha256,
    this.size,
    this.channel = 'stable',
    this.isPrerelease = false,
    this.publishedAt,
  });

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final published = json['publishedAt'] as String?;
    return UpdateManifest(
      latestVersionCode: json['latestVersionCode'] as int? ?? 0,
      latestVersionName: json['latestVersionName'] as String? ?? '',
      minSupportedVersionCode: json['minSupportedVersionCode'] as int?,
      mandatory: json['mandatory'] as bool? ?? false,
      releaseNotes: json['releaseNotes'] as String? ?? '',
      apkUrl: json['apkUrl'] as String? ?? '',
      sha256: json['sha256'] as String?,
      size: json['size'] as int?,
      channel: json['channel'] as String? ?? 'stable',
      isPrerelease: json['isPrerelease'] == true || json['channel'] == 'beta',
      publishedAt: published == null ? null : DateTime.tryParse(published),
    );
  }

  /// Whether the given installed [currentVersionCode] is older than this
  /// manifest's newest build.
  bool isNewerThan(int currentVersionCode) =>
      latestVersionCode > currentVersionCode;

  /// Whether an installed [currentVersionCode] is forced to update: either
  /// the newest release is explicitly [mandatory], or the installed build has
  /// dropped below [minSupportedVersionCode].
  ///
  /// [newer] is supplied by the update service, which decides "newer" from
  /// the canonical version names first and only falls back to codes. Passing it
  /// explicitly keeps that decision in one place — a code-only floor would
  /// otherwise re-arm a mandatory prompt for a build that is already current.
  bool isMandatoryFor(int currentVersionCode, {bool? newer}) {
    if (!(newer ?? isNewerThan(currentVersionCode))) return false;
    if (mandatory) return true;
    final floor = minSupportedVersionCode;
    return floor != null && currentVersionCode < floor;
  }

  /// Parsed channel, or `null` when the manifest declares an unknown channel.
  UpdateChannel? get channelType => UpdateChannel.tryFromStorage(channel);

  /// Whether this manifest belongs to [target].
  bool belongsTo(UpdateChannel target) => channelType == target;

  /// The beta manifest ships as an empty placeholder until the first prerelease
  /// is published. It is valid JSON but intentionally offers nothing.
  bool get isEmptySeed =>
      latestVersionName.trim().isEmpty && apkUrl.trim().isEmpty;

  /// Whether this release may be offered to the updater at all.
  ///
  /// A broken publish (unknown channel, no 64-hex hash, non-HTTPS APK or empty
  /// version) is not a candidate: it is a failed release, not something to
  /// install unverified.
  bool get isInstallable =>
      channelType != null &&
      parseUpdateVersion(latestVersionName) != null &&
      isSecureUpdateUrl(apkUrl) &&
      isValidUpdateChecksum(sha256);

  /// Human-readable APK size, or an empty string when the manifest omits it.
  String get formattedSize {
    final bytes = size ?? 0;
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// Decodes a manifest from [body], returning `null` when it is malformed.
  static UpdateManifest? tryDecode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      return UpdateManifest.fromJson(decoded);
    } on Object catch (_) {
      return null;
    }
  }
}

/// One parsed release name, independent of the platform's version code.
class ParsedUpdateVersion {
  const ParsedUpdateVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.prerelease = '',
  });

  final int major;
  final int minor;
  final int patch;
  final String prerelease;

  /// The identity used for comparisons and suppression bookkeeping.
  ///
  /// Build metadata is deliberately dropped: `1.2.0+build.1` and
  /// `1.2.0+build.2` are the same release to the updater.
  String get canonical =>
      '$major.$minor.$patch${prerelease.isEmpty ? '' : '-$prerelease'}';

  /// SemVer precedence of the numeric core, lowest part last.
  int compareCore(ParsedUpdateVersion other) {
    final a = [major, minor, patch];
    final b = [other.major, other.minor, other.patch];
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return a[i].compareTo(b[i]);
    }
    return 0;
  }
}

/// Parses a release name into its comparable parts, or `null` if it has no
/// numeric `major.minor.patch` prefix at all.
///
/// Strict SemVer keeps its prerelease. Legacy names without the hyphen
/// (`1.1.2beta`) normalize to the bare core: the suffix is ambiguous, and an
/// ambiguous prerelease must never turn an installed build into an "older"
/// one that a manifest can keep offering.
ParsedUpdateVersion? parseUpdateVersion(String? value) {
  if (value == null) return null;
  final text = value.trim();
  final strict = _semverPattern.firstMatch(text);
  if (strict != null) {
    return ParsedUpdateVersion(
      major: int.parse(strict.group(1)!),
      minor: int.parse(strict.group(2)!),
      patch: int.parse(strict.group(3)!),
      prerelease: strict.group(4) ?? '',
    );
  }
  final legacy = _legacyVersionPattern.firstMatch(text);
  if (legacy == null) return null;
  return ParsedUpdateVersion(
    major: int.parse(legacy.group(1)!),
    minor: int.parse(legacy.group(2)!),
    patch: int.parse(legacy.group(3)!),
  );
}

/// Stable identity of a release, used for notification/banner suppression.
String canonicalUpdateVersion(String version) =>
    parseUpdateVersion(version)?.canonical ?? version.trim();

/// Key under which a release is remembered for one [channel].
///
/// Including the channel stops a banner dismissed on beta from hiding the
/// stable release with the same version string.
String updateIdentity(String version, UpdateChannel channel) =>
    '${channel.storageKey}:${canonicalUpdateVersion(version)}';

/// Whether a stored suppression key refers to [version] on [channel].
///
/// Older installs stored the raw manifest string, so those values are still
/// honoured instead of re-announcing a release after the app is updated.
bool isSameUpdateIdentity(
  String? stored,
  String version,
  UpdateChannel channel,
) {
  if (stored == null) return false;
  final value = stored.trim();
  if (value.isEmpty) return false;
  // New writes store `channel:canonical-version`. Older writes stored the raw
  // manifest name, including legacy spellings such as `1.1.2beta`, so both sides
  // of the comparison are canonicalized before they are matched.
  return value == updateIdentity(version, channel) ||
      value == version.trim() ||
      canonicalUpdateVersion(value) == canonicalUpdateVersion(version);
}

/// Android notification id for one [version] on one [channel].
///
/// A fixed id meant a beta announcement stayed in the shade under a new
/// release's text. Hashing the stable identity gives each release its own row
/// without risking the signed-int cap or the widget's id bucket.
int updateNotificationId(String version, UpdateChannel channel) {
  const int start = 3_000_000;
  const int span = 100_000;
  var hash = 2166136261;
  for (final codeUnit in updateIdentity(version, channel).codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 16777619) & 0xffffffff;
  }
  return start + hash % span;
}

/// Compares two version strings using SemVer precedence, including
/// pre-releases (`1.9.0 > 1.9.0-beta.10 > 1.9.0-beta.2 > 1.9.0-beta.1`).
///
/// `versionCode` decides whether an APK can be installed, but beta builds share
/// the core code with their eventual stable release and a malformed legacy
/// name can produce a *lower* code than its own semver. Names are therefore the
/// primary ordering here. Malformed input degrades to a zero core rather than
/// throwing, so a bad manifest can never crash an update check.
int compareUpdateVersions(String a, String b) {
  final parsedA =
      parseUpdateVersion(a) ??
      const ParsedUpdateVersion(major: 0, minor: 0, patch: 0);
  final parsedB =
      parseUpdateVersion(b) ??
      const ParsedUpdateVersion(major: 0, minor: 0, patch: 0);

  final core = parsedA.compareCore(parsedB);
  if (core != 0) return core;

  final preA = parsedA.prerelease;
  final preB = parsedB.prerelease;
  if (preA.isEmpty && preB.isEmpty) return 0;
  // A release version always outranks any of its pre-releases.
  if (preA.isEmpty) return 1;
  if (preB.isEmpty) return -1;

  final idsA = preA.split('.');
  final idsB = preB.split('.');
  for (var i = 0; i < idsA.length && i < idsB.length; i++) {
    final numA = int.tryParse(idsA[i]);
    final numB = int.tryParse(idsB[i]);
    if (numA != null && numB != null) {
      if (numA != numB) return numA.compareTo(numB);
    } else if (numA != null) {
      // Numeric identifiers always have lower precedence than non-numeric.
      return -1;
    } else if (numB != null) {
      return 1;
    } else if (idsA[i] != idsB[i]) {
      return idsA[i].compareTo(idsB[i]);
    }
  }
  return idsA.length.compareTo(idsB.length);
}
