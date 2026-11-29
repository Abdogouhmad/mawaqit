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
/// The five rows share a single card and a hairline rail on the leading side,
/// so they read as one sequence rather than five unrelated cards. Only the
/// active row takes a filled container — that is a state, not decoration — and
/// everything else stays quiet: name, time and a small timeline mark. Mute
/// controls and the duplicate countdown pill were removed in 1.3.0; the hero
/// above owns the countdown and its single "Silence next adhan" action.
class PrayerScheduleTile extends StatelessWidget {
  const PrayerScheduleTile({
    super.key,
    required this.prayer,
    required this.status,
    this.isLast = false,
  });

  final PrayerTime prayer;
  final PrayerTileStatus status;

  /// Hides the connecting rail on the final prayer of the day.
  final bool isLast;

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
        ? scheme.onSurfaceVariant.withValues(alpha: AppOpacity.secondaryText)
        : scheme.onSurface;

    return Semantics(
      selected: active,
      label: '$name, $time',
      child: AnimatedContainer(
        duration: AppSpring.durationOf(context, fallback: AppMotion.control),
        curve: AppMotion.standard,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        decoration: BoxDecoration(
          color: active ? scheme.primaryContainer : AppColors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: active
                ? AppColors.transparent
                : scheme.outlineVariant.withValues(alpha: AppOpacity.hairline),
          ),
        ),
        child: Row(
          children: [
            _TimelineMarker(
              scheme: scheme,
              active: active,
              passed: passed,
              isLast: isLast,
            ),
            const SizedBox(width: AppSpacing.lg),
            // Both text columns live inside one flex child so the name can take
            // the leftover width while the clock is allowed to shrink at 200%
            // text. A top-level `UiText` for the clock kept its intrinsic width
            // and overflowed the row at 360dp in AR/EN.
            Expanded(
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
          ],
        ),
      ),
    );
  }
}

class _TimelineMarker extends StatelessWidget {
  const _TimelineMarker({
    required this.scheme,
    required this.active,
    required this.passed,
    required this.isLast,
  });

  final ColorScheme scheme;
  final bool active;
  final bool passed;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: AppSpacing.touch,
      height: AppSpacing.touch,
      child: Stack(
        alignment: AlignmentDirectional.center,
        children: [
          if (!isLast)
            Container(
              width: AppStroke.hairline,
              height: AppSpacing.touch,
              color: scheme.outlineVariant.withValues(
                alpha: AppOpacity.hairline,
              ),
            ),
          if (active)
            PulseDot(color: scheme.onPrimaryContainer, glow: false)
          else
            Container(
              width: AppSize.pulseDot,
              height: AppSize.pulseDot,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: passed
                    ? scheme.outlineVariant.withValues(
                        alpha: AppOpacity.faintMark,
                      )
                    : scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
