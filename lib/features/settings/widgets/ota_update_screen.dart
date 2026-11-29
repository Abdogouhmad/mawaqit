import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mawaqit/core/ui/theme/app_tokens.dart';
import 'package:mawaqit/data/models/update_channel.dart';
import 'package:mawaqit/data/services/update_service.dart';
import 'package:mawaqit/features/settings/services/app_info.dart';
import 'package:mawaqit/features/settings/update_controller.dart';
import 'package:mawaqit/features/settings/widgets/update_channel_selector.dart';
import 'package:mawaqit/l10n/gen/app_localizations.dart';
import 'package:mawaqit/shared/components/info_row.dart';
import 'package:mawaqit/shared/ui/app_button.dart';
import 'package:mawaqit/shared/ui/app_card.dart';
import 'package:mawaqit/shared/ui/app_pill.dart';
import 'package:mawaqit/shared/ui/icon_badge.dart';
import 'package:mawaqit/shared/ui/ui_text.dart';

/// Full-page OTA update center, reachable from the settings "Update" entry.
///
/// A status header, a current-vs-latest version card, the "What's new"
/// changelog (authored once in `CHANGELOG.md` and surfaced verbatim here) and
/// the download/install action with live progress.
class OtaUpdateScreen extends ConsumerStatefulWidget {
  const OtaUpdateScreen({super.key});

  @override
  ConsumerState<OtaUpdateScreen> createState() => _OtaUpdateScreenState();
}

class _OtaUpdateScreenState extends ConsumerState<OtaUpdateScreen> {
  @override
  void initState() {
    super.initState();
    // Auto-check on entry only if no result has been computed yet, so opening
    // the screen never forces a redundant network round-trip right after an
    // auto-check already surfaced an update.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final notifier = ref.read(updateProvider.notifier);
      // Hydrate before checking: a persisted beta channel or dismissed release
      // must be in place before the first request chooses a manifest or a
      // banner. Reading the snapshot first let the default stable channel win.
      await notifier.hydrate();
      if (!mounted) return;
      final snapshot = ref.read(updateProvider);
      if (snapshot.status == UpdateStatus.idle &&
          snapshot.checkResult == null) {
        await notifier.checkForUpdates();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateProvider);
    final notifier = ref.read(updateProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.transparent,
        centerTitle: true,
        title: UiText(
          AppLocalizations.of(context).updateSoftwareUpdate,
          type: UiTextType.titleLarge,
          fontWeight: AppWeight.bold,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.huge,
            AppSpacing.sm,
            AppSpacing.huge,
            AppSpacing.pageBottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StatusHeader(state: state),
              const SizedBox(height: AppSpacing.tera),
              const UpdateChannelSelector(),
              const SizedBox(height: AppSpacing.tera),
              if (state.status == UpdateStatus.checking) ...[
                const _CheckingCard(),
              ] else ...[
                if (state.status == UpdateStatus.error ||
                    state.checkResult == UpdateCheckResult.checkFailed) ...[
                  _InlineError(
                    message: _errorMessage(context, state),
                    onRetry: notifier.checkForUpdates,
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                _VersionCard(state: state),
                if (state.hasUpdate &&
                    (state.manifest?.releaseNotes ?? '').isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  _ChangelogCard(notes: state.manifest?.releaseNotes ?? ''),
                ],
                const SizedBox(height: AppSpacing.tera),
                switch (state.status) {
                  UpdateStatus.downloading => _DownloadCard(
                    progress: state.progress ?? 0,
                  ),
                  UpdateStatus.readyToInstall => _ReadyCard(
                    onChangePressed: notifier.downloadAndInstall,
                  ),
                  _ => _Actions(
                    canUpdate:
                        state.hasUpdate &&
                        state.status != UpdateStatus.downloading &&
                        state.status != UpdateStatus.readyToInstall,
                    failed: state.status == UpdateStatus.error,
                    onCheck: notifier.checkForUpdates,
                    onDownload: notifier.downloadAndInstall,
                  ),
                },
              ],
              const SizedBox(height: AppSpacing.tera),
              _PreferencesCard(state: state),
            ],
          ),
        ),
      ),
    );
  }

  static String _errorMessage(BuildContext context, UpdateState state) {
    final l10n = AppLocalizations.of(context);
    final detail = state.errorDetail == null ? '' : ' ${state.errorDetail}';
    return switch (state.error) {
      UpdateErrorCode.noBuild => l10n.updateErrorNoBuild,
      UpdateErrorCode.downloadFailed => l10n.updateErrorDownload(detail),
      UpdateErrorCode.integrity => l10n.updateErrorChecksum,
      UpdateErrorCode.install => l10n.updateErrorInstall(detail),
      UpdateErrorCode.alreadyRunning => l10n.updateErrorAlreadyRunning,
      UpdateErrorCode.permissionDenied => l10n.updateErrorPermissionDenied,
      null => switch (state.checkResult) {
        UpdateCheckResult.checkFailed => l10n.updateErrorServer,
        _ => l10n.updateErrorGeneric,
      },
    };
  }
}

/// Hero banner: concentric circles with a status icon + pill.
class _StatusHeader extends StatelessWidget {
  final UpdateState state;

  const _StatusHeader({required this.state});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed =
        state.status == UpdateStatus.error ||
        state.checkResult == UpdateCheckResult.checkFailed;
    final update =
        state.hasUpdate && state.status != UpdateStatus.error && !failed;
    final checking = state.status == UpdateStatus.checking;
    final noBeta =
        !failed &&
        !checking &&
        state.channel == UpdateChannel.beta &&
        (state.manifest?.isEmptySeed ?? false);

    final accent = failed
        ? scheme.error
        : checking
        ? scheme.secondaryContainer
        : update
        ? scheme.primaryContainer
        : scheme.secondaryContainer;
    final accentFg = failed
        ? scheme.onError
        : checking
        ? scheme.onSecondaryContainer
        : update
        ? scheme.onPrimaryContainer
        : scheme.onSecondaryContainer;

    final pill = checking
        ? AppPill(
            label: AppLocalizations.of(context).updateChecking,
            color: scheme.primary,
            icon: Icons.sync_rounded,
          )
        : failed
        ? AppPill(
            label: AppLocalizations.of(context).updateCheckFailed,
            color: scheme.error,
            icon: Icons.error_outline_rounded,
          )
        : update
        ? AppPill(
            label: AppLocalizations.of(context).updateAvailableTitle,
            color: scheme.primary,
            icon: Icons.system_update_alt_rounded,
          )
        : AppPill(
            label: AppLocalizations.of(context).updateUpToDate,
            color: scheme.primary,
            icon: Icons.check_circle_outline_rounded,
          );

    return Column(
      children: [
        SizedBox(
          width: 124,
          height: 124,
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: AppOpacity.hairline),
                    shape: BoxShape.circle,
                  ),
                ),
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    checking
                        ? Icons.sync_rounded
                        : failed
                        ? Icons.error_outline_rounded
                        : update
                        ? Icons.system_update_alt_rounded
                        : Icons.check_circle_outline_rounded,
                    size: AppSize.statusIcon,
                    color: accentFg,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.huge),
        pill,
        if (noBeta) ...[
          const SizedBox(height: AppSpacing.sm),
          UiText(
            AppLocalizations.of(context).updateNoBetaRelease(AppInfo.version),
            type: UiTextType.bodySmall,
            color: scheme.onSurfaceVariant,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

/// Loading card shown while the initial check is in flight.
class _CheckingCard extends StatelessWidget {
  const _CheckingCard();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.cloud_sync_outlined,
                size: AppIconSize.xl,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.md),
              UiText(AppLocalizations.of(context).updateLookingForVersions),
            ],
          ),
          const SizedBox(height: AppSpacing.giga),
          LinearProgressIndicator(
            minHeight: AppSpacing.xs,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            color: Theme.of(context).colorScheme.primary,
            backgroundColor: Theme.of(context)
                .colorScheme
                .surfaceContainerHighest,
          ),
        ],
      ),
    );
  }
}

/// Current vs latest version card.
class _VersionCard extends ConsumerWidget {
  final UpdateState state;

  const _VersionCard({required this.state});

  static String _formatChecked(AppLocalizations l10n, DateTime? last) {
    if (last == null) return l10n.updateNever;
    final now = DateTime.now();
    final diff = now.difference(last);
    if (diff.inSeconds < 60) return l10n.updateJustNow;
    if (diff.inMinutes < 60) return l10n.updateMinutesAgo(diff.inMinutes);
    if (diff.inHours < 24) return l10n.updateHoursAgo(diff.inHours);
    final local = last.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  static String _formatDate(DateTime value) {
    final local = value.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year}';
  }

  static String _resultLabel(AppLocalizations l10n, UpdateCheckResult? result) {
    return switch (result) {
      UpdateCheckResult.upToDate => l10n.updateUpToDateShort,
      UpdateCheckResult.updateAvailable => l10n.updateBadge,
      UpdateCheckResult.updateMandatory => l10n.updateStatusMandatory,
      UpdateCheckResult.checkFailed => l10n.updateCheckFailed,
      null => l10n.updateNeverChecked,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = AppInfo.version;
    final latest = state.manifest?.latestVersionName;
    final lastChecked = ref.watch(lastUpdateCheckProvider);
    final lastResult = ref.watch(lastUpdateCheckResultProvider);

    final scheme = Theme.of(context).colorScheme;
    final manifest = state.manifest;
    final isBeta = manifest?.isPrerelease ?? false;

    return _Card(
      title: AppLocalizations.of(context).updateVersionDetails,
      icon: Icons.smartphone_rounded,
      children: [
        if (isBeta) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppPill(
              label: AppLocalizations.of(context).updateBetaBadge,
              color: scheme.primary,
              icon: Icons.science_outlined,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        InfoRow(
          icon: Icons.layers_rounded,
          label: AppLocalizations.of(context).updateCurrentVersion,
          value: AppLocalizations.of(context).updateVersionLabel(current),
        ),
        _divider(context),
        InfoRow(
          icon: Icons.new_releases_outlined,
          label: AppLocalizations.of(context).updateLatestVersion,
          value: latest == null
              ? AppLocalizations.of(context).updateUnknown
              : 'v$latest',
          highlight: state.hasUpdate,
        ),
        if (manifest != null &&
            (manifest.formattedSize.isNotEmpty ||
                manifest.publishedAt != null)) ...[
          _divider(context),
          if (manifest.formattedSize.isNotEmpty)
            InfoRow(
              icon: Icons.data_usage_outlined,
              label: AppLocalizations.of(context).updateDownloadSize,
              value: manifest.formattedSize,
            ),
          if (manifest.publishedAt != null) ...[
            if (manifest.formattedSize.isNotEmpty) _divider(context),
            InfoRow(
              icon: Icons.event_outlined,
              label: AppLocalizations.of(context).updatePublished,
              value: _formatDate(manifest.publishedAt!),
            ),
          ],
        ],
        _divider(context),
        InfoRow(
          icon: Icons.insert_drive_file_outlined,
          label: AppLocalizations.of(context).updateInstallType,
          value: AppLocalizations.of(context).updateUniversalApk,
        ),
        _divider(context),
        InfoRow(
          icon: Icons.schedule_rounded,
          label: AppLocalizations.of(context).updateLastChecked,
          value: _formatChecked(AppLocalizations.of(context), lastChecked),
        ),
        _divider(context),
        InfoRow(
          icon: Icons.rule_rounded,
          label: AppLocalizations.of(context).updateLastResult,
          value: _resultLabel(AppLocalizations.of(context), lastResult),
          highlight:
              lastResult == UpdateCheckResult.checkFailed ||
              lastResult == UpdateCheckResult.updateMandatory,
        ),
        const SizedBox(height: AppSpacing.giga),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.verified_user_outlined,
              size: AppIconSize.md,
              color: scheme.primary,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: UiText(
                AppLocalizations.of(context).updateSecurityNote,
                type: UiTextType.bodySmall,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Widget _divider(BuildContext context) => Divider(
  height: AppStroke.hairline,
  color: Theme.of(context).colorScheme.outlineVariant
      .withValues(alpha: AppOpacity.neutralPill),
);

/// "What's new" card rendering the CHANGELOG section shipped in the manifest.
class _ChangelogCard extends StatelessWidget {
  final String notes;

  const _ChangelogCard({required this.notes});

  static final RegExp _headingRe = RegExp(r'^#{1,3}\s+(.*)$');
  static final RegExp _bulletRe = RegExp(r'^[-•*]\s+(.*)$');
  static final RegExp _boldRe = RegExp(r'\*\*(.+?)\*\*');

  @override
  Widget build(BuildContext context) {
    final lines = notes
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    return _Card(
      title: AppLocalizations.of(context).updateWhatsNew,
      icon: Icons.new_releases_outlined,
      children: [
        if (lines.isEmpty)
          UiText(
            AppLocalizations.of(context).updateNoReleaseNotes,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            style: const TextStyle(fontStyle: FontStyle.italic),
          )
        else
          for (var i = 0; i < lines.length; i++) _row(context, lines[i], i),
      ],
    );
  }

  Widget _row(BuildContext context, String line, int index) {
    final scheme = Theme.of(context).colorScheme;

    final heading = _headingRe.firstMatch(line);
    if (heading != null) {
      return Padding(
        padding: EdgeInsets.only(
          top: index == 0 ? 0 : AppSpacing.md,
          bottom: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Container(
              width: AppSpacing.xs,
              height: 18,
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: UiText(
                heading.group(1)!,
                type: UiTextType.titleSmall,
                fontWeight: AppWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    final bullet = _bulletRe.firstMatch(line);
    if (bullet != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs + 2),
              child: Container(
                width: AppSpacing.sm,
                height: AppSpacing.sm,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(
                    alpha: AppOpacity.supportingInk,
                  ),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: _RichText(
                text: bullet.group(1)!,
                color: scheme.onSurfaceVariant,
                boldColor: scheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: _RichText(
        text: line,
        color: scheme.onSurfaceVariant,
        boldColor: scheme.onSurface,
      ),
    );
  }
}

class _RichText extends StatelessWidget {
  final String text;
  final Color color;
  final Color boldColor;

  const _RichText({
    required this.text,
    required this.color,
    required this.boldColor,
  });

  @override
  Widget build(BuildContext context) {
    final base = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .copyWith(color: color);

    final spans = <TextSpan>[];
    int last = 0;
    for (final m in _ChangelogCard._boldRe.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      spans.add(
        TextSpan(
          text: m.group(1),
          style: TextStyle(color: boldColor, fontWeight: AppWeight.bold),
        ),
      );
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    if (spans.isEmpty) spans.add(TextSpan(text: text));

    return Text.rich(TextSpan(style: base, children: spans));
  }
}

/// Download progress with a determinate linear bar + percentage.
class _DownloadCard extends StatelessWidget {
  final double progress;

  const _DownloadCard({required this.progress});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final percent = (progress * 100).clamp(0, 100).toInt();

    return _Card(
      title: AppLocalizations.of(context).updateDownloadingTitle,
      icon: Icons.download_rounded,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            UiText(
              AppLocalizations.of(context).updateDownloading,
              color: scheme.onSurfaceVariant,
            ),
            UiText(
              AppLocalizations.of(context).updatePercent(percent),
              type: UiTextType.titleSmall,
              fontWeight: AppWeight.bold,
              color: scheme.primary,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: LinearProgressIndicator(
            value: progress.clamp(0, 1),
            minHeight: AppSpacing.lg,
            backgroundColor: scheme.surfaceContainerHighest,
            color: scheme.primary,
          ),
        ),
      ],
    );
  }
}

/// Ready-to-install success state with the handoff CTA.
class _ReadyCard extends StatelessWidget {
  final VoidCallback onChangePressed;

  const _ReadyCard({required this.onChangePressed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Icon(
          Icons.check_circle_rounded,
          color: scheme.primary,
          size: AppSize.largeStatusIcon,
        ),
        const SizedBox(height: AppSpacing.md),
        UiText(
          AppLocalizations.of(context).updateVerifiedReady,
          color: scheme.onSurfaceVariant,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.huge),
        AppButton(
          label: AppLocalizations.of(context).actionInstallNow,
          icon: Icons.download_done_rounded,
          onPressed: onChangePressed,
        ),
      ],
    );
  }
}

/// Primary action buttons: a dominant "Update now" when a release is pending,
/// or an outlined re-check button.
class _Actions extends StatelessWidget {
  final bool canUpdate;
  final bool failed;
  final VoidCallback onCheck;
  final VoidCallback onDownload;

  const _Actions({
    required this.canUpdate,
    required this.failed,
    required this.onCheck,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    if (canUpdate) {
      return AppButton(
        label: AppLocalizations.of(context).actionUpdateNow,
        icon: Icons.download_rounded,
        onPressed: onDownload,
      );
    }

    return Center(
      child: AppButton(
        label: failed
            ? AppLocalizations.of(context).actionRetry
            : AppLocalizations.of(context).updateCheckForUpdates,
        icon: Icons.refresh_rounded,
        variant: AppButtonVariant.outlined,
        expanded: false,
        onPressed: onCheck,
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _InlineError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxxl),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: AppOpacity.hairline),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: scheme.error.withValues(alpha: AppOpacity.errorOutline),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: scheme.error),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: UiText(message, color: scheme.onErrorContainer)),
          TextButton(
            onPressed: onRetry,
            child: UiText(
              AppLocalizations.of(context).updateRetry,
              type: UiTextType.labelLarge,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The quiet, privacy-first controls behind automatic updates.
///
/// Checks are foreground-only: no background service, no location, no device
/// identifiers — just the public manifest. Notifications are optional and can
/// be granted straight from here without leaving the app.
class _PreferencesCard extends ConsumerWidget {
  const _PreferencesCard({required this.state});

  final UpdateState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(updateProvider.notifier);

    return _Card(
      title: l10n.updateAutoCheckTitle,
      icon: Icons.autorenew_rounded,
      children: [
        SwitchListTile.adaptive(
          value: state.autoCheck,
          onChanged: (enabled) => notifier.setAutoCheck(enabled: enabled),
          title: UiText(l10n.updateAutoCheckTitle, type: UiTextType.titleSmall),
          subtitle: UiText(
            l10n.updateAutoCheckSubtitle,
            type: UiTextType.bodySmall,
            color: scheme.onSurfaceVariant,
          ),
        ),
        _divider(context),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                state.notificationsEnabled
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.md),
              // The status and its action stack instead of sharing one row: at
              // 200% text in FR/AR the button alone can exceed the card width.
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UiText(
                      state.notificationsEnabled
                          ? l10n.updateNotificationsOn
                          : l10n.updateNotificationsOff,
                    ),
                    if (!state.notificationsEnabled && state.autoCheck) ...[
                      const SizedBox(height: AppSpacing.xs),
                      TextButton(
                        onPressed: notifier.maybePromptForNotifications,
                        child: UiText(
                          l10n.updateEnableNotifications,
                          type: UiTextType.labelLarge,
                          color: scheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        _divider(context),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: UiText(
            l10n.updatePrivacyNotice,
            type: UiTextType.bodySmall,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Shared outlined card shell for the info/changelog sections.
class _Card extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;

  const _Card({
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconBadge(icon: icon, square: true, iconSize: AppIconSize.xl),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: UiText(
                  title,
                  type: UiTextType.titleMedium,
                  fontWeight: AppWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ...children,
        ],
      ),
    );
  }
}
