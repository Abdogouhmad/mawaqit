import 'package:flutter/material.dart';
import 'package:mawaqit/core/ui/theme/app_tokens.dart';
import 'package:mawaqit/data/models/prayer_time.dart';
import 'package:mawaqit/features/home/widgets/prayer_schedule_tile.dart';
import 'package:mawaqit/l10n/gen/app_localizations.dart';
import 'package:mawaqit/shared/components/section_header.dart';
import 'package:mawaqit/shared/ui/app_card.dart';

/// The five daily prayers as one quiet card on Home.
///
/// Status is derived from the same [PrayerTime] instances the countdown hero
/// uses, so the highlighted row cannot drift from the hero after midnight or
/// when the next prayer is tomorrow's Fajr.
class HomePrayerList extends StatelessWidget {
  const HomePrayerList({
    super.key,
    required this.day,
    required this.now,
    required this.nextPrayer,
  });

  final PrayerDay day;
  final DateTime now;
  final PrayerTime? nextPrayer;

  bool _isNext(PrayerTime prayer) {
    final next = nextPrayer;
    return next != null && next.kind == prayer.kind && next.time == prayer.time;
  }

  PrayerTileStatus _statusOf(PrayerTime prayer) {
    if (_isNext(prayer)) return PrayerTileStatus.active;
    return prayer.time.isAfter(now)
        ? PrayerTileStatus.upcoming
        : PrayerTileStatus.passed;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prayers = day.prayers;
    if (prayers.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          label: l10n.homeDailySchedule,
          icon: Icons.schedule_outlined,
        ),
        AppCard(
          // The card is only the frame: each row owns its own rounded highlight,
          // so the outer fill stays a quiet edge instead of a second selection.
          padding: const EdgeInsets.all(AppSpacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < prayers.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.xxs),
                PrayerScheduleTile(
                  prayer: prayers[i],
                  status: _statusOf(prayers[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
