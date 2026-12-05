import 'package:flutter/material.dart';
import 'package:mawaqit/core/ui/theme/app_tokens.dart';
import 'package:mawaqit/core/utils/time_formatter.dart';
import 'package:mawaqit/data/models/prayer_time.dart';
import 'package:mawaqit/l10n/enum_localization.dart';
import 'package:mawaqit/l10n/gen/app_localizations.dart';
import 'package:mawaqit/shared/ui/pulse_dot.dart';
import 'package:mawaqit/shared/ui/ui_text.dart';

enum PrayerTileStatus { passed, active, upcoming }

/// One row in the Home prayer list.
///
/// The five rows share one rounded card and read as a plain list: name on the
/// leading side, tabular time on the trailing edge. The active row is the only
/// one with a fill, and a reserved dot slot before its time lets the pulse line
/// up without shifting the other rows. Passed rows step back through ink
/// weight rather than extra chrome, so there is no timeline rail, border or
/// per-row action left to compete with the countdown hero above.
class PrayerScheduleTile extends StatelessWidget {
  const PrayerScheduleTile({
    super.key,
    required this.prayer,
    required this.status,
  });

  final PrayerTime prayer;
  final PrayerTileStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final active = status == PrayerTileStatus.active;
    final passed = status == PrayerTileStatus.passed;
    final name = prayer.kind.localized(l10n);
    final time = TimeFormatter.clock(prayer.time);

    final foreground = active
        ? scheme.onPrimaryContainer
        : passed
        ? scheme.onSurfaceVariant.withValues(alpha: AppOpacity.passedTime)
        : scheme.onSurface;

    return Semantics(
      selected: active,
      label: '$name, $time',
      child: AnimatedContainer(
        duration: AppSpring.durationOf(context, fallback: AppMotion.control),
        curve: AppMotion.standard,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.lg,
        ),
        decoration: BoxDecoration(
          color: active ? scheme.primaryContainer : AppColors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Row(
          children: [
            Expanded(
              child: UiText(
                name,
                type: UiTextType.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                color: foreground,
                fontWeight: active ? AppWeight.bold : AppWeight.medium,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            // Every row reserves the same slot so the times stay aligned; only
            // the next prayer actually paints a dot there.
            SizedBox(
              width: AppSize.pulseDot,
              height: AppSize.pulseDot,
              child: active
                  ? PulseDot(color: scheme.onPrimaryContainer, glow: false)
                  : null,
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: UiText(
                time,
                type: UiTextType.titleMedium,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                color: foreground,
                fontWeight: active ? AppWeight.bold : AppWeight.medium,
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
