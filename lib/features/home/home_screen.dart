import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mawaqit/core/const/app_constants.dart';
import 'package:mawaqit/core/const/prayer_keys.dart';
import 'package:mawaqit/core/ui/theme/app_tokens.dart';
import 'package:mawaqit/core/ui/widgets/empty_state.dart';
import 'package:mawaqit/core/utils/time_formatter.dart';
import 'package:mawaqit/data/models/prayer_time.dart';
import 'package:mawaqit/features/home/home_controller.dart';
import 'package:mawaqit/features/home/widgets/alarm_access_gate.dart';
import 'package:mawaqit/features/home/widgets/countdown_hero.dart';
import 'package:mawaqit/features/home/widgets/home_prayer_list.dart';
import 'package:mawaqit/features/settings/settings_controller.dart';
import 'package:mawaqit/l10n/enum_localization.dart';
import 'package:mawaqit/l10n/gen/app_localizations.dart';
import 'package:mawaqit/providers/providers.dart';
import 'package:mawaqit/shared/ui/app_button.dart';
import 'package:mawaqit/shared/ui/app_card.dart';
import 'package:mawaqit/shared/ui/app_icon_button.dart';
import 'package:mawaqit/shared/ui/app_loading_state.dart';
import 'package:mawaqit/shared/ui/app_mark.dart';
import 'package:mawaqit/shared/ui/ui_text.dart';

/// The Home tab: the next prayer, then a quiet day at a glance.
///
/// A countdown hero and its single mute action answer "what is next?" before
/// a minimal five-prayer list answers "what is the rest of today?". Solar
/// figures and the method footer stay in Times, where there is room to read
/// them. The per-second clock is read by [_LiveCountdown], never by this body,
/// so a tick repaints only the countdown leaf.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, this.onOpenTimes, this.onOpenSettings});

  /// Supplied by the shell so this feature does not import the router back.
  final VoidCallback? onOpenTimes;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncState = ref.watch(homeControllerProvider);
    final state = asyncState.value;
    final locationMissing =
        asyncState.hasError || (state != null && state.day == null);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async => ref.invalidate(homeControllerProvider),
          color: Theme.of(context).colorScheme.primary,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.huge,
              AppSpacing.xs,
              AppSpacing.huge,
              AppSpacing.pageBottom,
            ),
            children: [
              _HomeHeader(
                locationMissing: locationMissing,
                onOpenTimes: onOpenTimes,
                onOpenSettings: onOpenSettings,
              ),
              asyncState.when(
                // Keep the current day on screen while a refresh or a settings
                // change recomputes it; a pull-to-refresh is already visible.
                skipLoadingOnReload: true,
                loading: () => const AppLoadingState(),
                error: (error, _) => _HomeError(
                  message: error.toString(),
                  onOpenSettings: onOpenSettings,
                ),
                data: (data) => _HomeBody(state: data),
              ),
              // Mounted only once home data exists: that is where notification
              // initialisation has finished and the system-access read is real.
              if (state != null) const AlarmAccessGate(),
              if (kDebugMode) ...[
                const SizedBox(height: AppSpacing.tera),
                _DevAdhanPreview(
                  prayer: state?.nextPrayer?.kind ?? PrayerKind.maghrib,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.locationMissing,
    this.onOpenTimes,
    this.onOpenSettings,
  });

  final bool locationMissing;
  final VoidCallback? onOpenTimes;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        children: [
          const AppMark(size: AppMark.headerSize),
          const SizedBox(width: AppSpacing.md),
          const Flexible(
            child: UiText(
              AppConstants.appName,
              type: UiTextType.titleLarge,
              fontWeight: AppWeight.bold,
              letterSpacing: AppTypeDetail.appTitleTracking,
            ),
          ),
          if (locationMissing) ...[
            const SizedBox(width: AppSpacing.xs),
            Semantics(
              label: l10n.homeLocationUnavailable,
              button: true,
              excludeSemantics: true,
              child: AppIconButton(
                key: const Key('location-missing-indicator'),
                icon: Icons.location_off_outlined,
                tooltip: l10n.homeLocationUnavailable,
                color: scheme.error,
                onPressed: onOpenSettings,
              ),
            ),
          ],
          const SizedBox(width: AppSpacing.xs),
          Semantics(
            label: l10n.navTimes,
            button: true,
            excludeSemantics: true,
            child: AppIconButton(
              icon: Icons.calendar_month_outlined,
              tooltip: l10n.navTimes,
              onPressed: onOpenTimes,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  const _HomeBody({required this.state});

  final HomeState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final day = state.day;

    if (day == null) {
      return _HomeError(message: state.error ?? l10n.homeErrorBody);
    }

    final hero = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LiveCountdown(
          nextPrayer: state.nextPrayer,
          currentPrayer: state.currentPrayer,
        ),
        const SizedBox(height: AppSpacing.sm),
        _NextPrayerMute(nextPrayer: state.nextPrayer),
      ],
    );
    final schedule = HomePrayerList(
      day: day,
      now: state.now,
      nextPrayer: state.nextPrayer,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // A tablet or unfolded foldable has room for the two answers Home
        // gives — "what is next?" and "what is the rest of today?" — beside
        // each other instead of one long ribbon. Phones keep the original
        // single column.
        final wide = constraints.maxWidth >= AppLayout.wideBreakpoint;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.xs),
            if (state.isTraveling) ...[
              _TravelBanner(name: state.travelName ?? ''),
              const SizedBox(height: AppSpacing.sm),
            ],
            _DateLine(
              now: state.now,
              locationName: state.locationName,
              scheme: scheme,
            ),
            SizedBox(height: wide ? AppSpacing.giga : AppSpacing.block),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: hero),
                  const SizedBox(width: AppSpacing.giga),
                  Expanded(child: schedule),
                ],
              )
            else ...[
              hero,
              const SizedBox(height: AppSpacing.block),
              schedule,
            ],
          ],
        );
      },
    );
  }
}

/// One-tap escape from a temporary travel location. Reading the banner states
/// that travel is active, and tapping it restores the saved home coordinates
/// without a permission dialog or a network lookup.
class _TravelBanner extends ConsumerWidget {
  const _TravelBanner({required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      label: '${l10n.travelActive(name)}. ${l10n.travelBanner}',
      child: Material(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: () async {
            final settings = ref.read(settingsProvider).value;
            if (settings == null) return;
            await ref
                .read(settingsProvider.notifier)
                .save(settings.clearTravel());
          },
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.flight_takeoff_outlined,
                  size: AppIconSize.lg,
                  color: scheme.onTertiaryContainer,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: UiText(
                    l10n.travelBanner,
                    type: UiTextType.labelMedium,
                    color: scheme.onTertiaryContainer,
                    maxLines: 2,
                  ),
                ),
                Icon(
                  Icons.close,
                  size: AppIconSize.lg,
                  color: scheme.onTertiaryContainer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DateLine extends StatelessWidget {
  const _DateLine({
    required this.now,
    required this.locationName,
    required this.scheme,
  });

  final DateTime now;
  final String locationName;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    const metaStyle = TextStyle(letterSpacing: AppTypeDetail.overlineTracking);

    return Column(
      children: [
        UiText(
          TimeFormatter.gregorian(now),
          textAlign: TextAlign.center,
          color: scheme.onSurfaceVariant,
        ),
        const SizedBox(height: AppSpacing.xxs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: UiText(
                TimeFormatter.hijri(now).toUpperCase(),
                type: UiTextType.labelSmall,
                style: metaStyle,
                color: scheme.onSurfaceVariant.withValues(
                  alpha: AppOpacity.secondaryText,
                ),
                textAlign: TextAlign.end,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Container(
              width: AppSpacing.xxs,
              height: AppSpacing.xxs,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.onSurfaceVariant.withValues(
                  alpha: AppOpacity.faintMark,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Flexible(
              child: UiText(
                locationName,
                type: UiTextType.labelSmall,
                style: metaStyle,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                color: scheme.onSurfaceVariant.withValues(
                  alpha: AppOpacity.secondaryText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The only per-prayer control left on Home: silence (or restore) the adhan for
/// the exact occurrence the hero is counting down to. After Isha that occurrence
/// belongs to tomorrow, so the id comes from [PrayerTime.time], never `now`.
class _NextPrayerMute extends ConsumerWidget {
  const _NextPrayerMute({required this.nextPrayer});

  final PrayerTime? nextPrayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = nextPrayer;
    if (next == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final id = PrayerKeys.occurrenceId(next.time, next.kind);
    final muted = ref.watch(mutedPrayersProvider).value?.contains(id) ?? false;
    final label = muted ? l10n.homeUnmuteNext : l10n.homeSilenceNext;

    return Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      child: AppButton(
        key: const Key('home-next-mute'),
        label: muted ? l10n.prayerMuted : label,
        icon: muted ? Icons.volume_off : Icons.volume_up_outlined,
        variant: AppButtonVariant.outlined,
        onPressed: () => ref.read(mutedPrayersProvider.notifier).toggle(id),
      ),
    );
  }
}

/// Rebuilds only the countdown, once a second.
///
/// [HomeState] is emitted on prayer boundaries; the second hand lives here so
/// the date line is not rebuilt sixty times a minute for a string only this
/// hero shows.
class _LiveCountdown extends ConsumerWidget {
  const _LiveCountdown({required this.nextPrayer, required this.currentPrayer});

  final PrayerTime? nextPrayer;
  final PrayerTime? currentPrayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = nextPrayer;
    if (next == null) {
      return const CountdownHero(
        nextPrayer: null,
        currentPrayer: null,
        nextIn: Duration.zero,
        progress: 0,
      );
    }

    final now = ref.watch(homeClockProvider).value ?? DateTime.now();
    final start = currentPrayer?.time ?? DateTime(now.year, now.month, now.day);
    final total = next.time.difference(start).inSeconds;
    final elapsed = now.difference(start).inSeconds;
    final remaining = next.time.difference(now);

    return CountdownHero(
      nextPrayer: next,
      currentPrayer: currentPrayer,
      nextIn: remaining.isNegative ? Duration.zero : remaining,
      progress: total <= 0 ? 0 : (elapsed / total).clamp(0.0, 1.0),
    );
  }
}

/// Debug-only harness for the full-screen adhan presenter.
class _DevAdhanPreview extends ConsumerWidget {
  const _DevAdhanPreview({required this.prayer});

  final PrayerKind prayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final title = prayer.localized(l10n);

    return AppCard(
      ambient: false,
      color: scheme.surfaceContainerLow,
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.science_outlined,
                size: AppIconSize.md,
                color: scheme.tertiary,
              ),
              const SizedBox(width: AppSpacing.md),
              Flexible(
                child: UiText(
                  l10n.homeDevOnly,
                  type: UiTextType.labelSmall,
                  color: scheme.tertiary,
                  letterSpacing: AppTypeDetail.sectionLetterSpacing,
                  fontWeight: AppWeight.semibold,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          AppButton(
            label: l10n.homePreviewAdhan(title),
            icon: Icons.notifications_active_outlined,
            variant: AppButtonVariant.outlined,
            expanded: false,
            onPressed: () async {
              final service = ref.read(notificationServiceProvider);
              await service.init();
              service.showAdhanOverlay(title: title);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          UiText(
            l10n.homeDevPreviewBody,
            type: UiTextType.labelSmall,
            textAlign: TextAlign.center,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _HomeError extends StatelessWidget {
  const _HomeError({required this.message, this.onOpenSettings});

  final String message;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.offsetLg),
      child: AppCard(
        color: scheme.errorContainer,
        borderColor: scheme.error.withValues(alpha: AppOpacity.hairline),
        ambient: false,
        child: EmptyState(
          icon: Icons.cloud_off_outlined,
          title: l10n.homeErrorTitle,
          body: message,
          action: onOpenSettings == null
              ? null
              : AppButton(
                  label: l10n.navSettings,
                  icon: Icons.settings_outlined,
                  onPressed: onOpenSettings,
                ),
        ),
      ),
    );
  }
}
