import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:mawaqit/core/utils/time_formatter.dart';
import 'package:mawaqit/data/models/app_settings.dart';
import 'package:mawaqit/data/models/prayer_time.dart';
import 'package:mawaqit/l10n/enum_localization.dart';
import 'package:mawaqit/l10n/gen/app_localizations.dart';

/// The complete set of values the Glance card renders, computed away from the
/// plugin so the widget's behaviour is testable without a native host.
///
/// Every field is a scalar: the generated `saveData` API stores only strings
/// and booleans, and a nullable field it does not receive is simply left at its
/// previous value. This type therefore writes *every* field on every snapshot —
/// the same class of silent stale-data bug the five prayer dots used to have.
@immutable
class PrayerWidgetSnapshot {
  const PrayerWidgetSnapshot({
    required this.locationShort,
    required this.nextPrayerName,
    required this.nextPrayerTime,
    required this.nextPrayerCountdown,
    required this.amoled,
    required this.activeKind,
    required this.pastKinds,
    required this.clockEntries,
    required this.clockNames,
    required this.clockTimeLabels,
    required this.countdownPrefix,
    required this.countdownUnits,
  });

  final String locationShort;
  final String nextPrayerName;
  final String nextPrayerTime;
  final String nextPrayerCountdown;
  final bool amoled;
  final PrayerKind activeKind;
  final Set<PrayerKind> pastKinds;

  /// Today's five occurrences plus tomorrow's Fajr, in chronological order.
  /// The native minute tick uses these to move the accent dot and the next
  /// prayer on without waiting for Flutter to be resumed.
  final List<PrayerTime> clockEntries;
  final String clockNames;

  /// Pre-formatted counterparts of [clockEntries]. The native tick cannot
  /// format a time itself without duplicating the app's locale and 12/24-hour
  /// settings, so Dart sends the labels alongside the epochs.
  final String clockTimeLabels;

  final String countdownPrefix;
  final String countdownUnits;

  String get clockTimes =>
      clockEntries.map((e) => e.time.millisecondsSinceEpoch).join(';');

  bool isActive(PrayerKind kind) => kind == activeKind;
  bool isPast(PrayerKind kind) => pastKinds.contains(kind);

  /// Builds a snapshot for [now].
  ///
  /// [timeFormatterLocale] is passed in rather than read from `TimeFormatter`'s
  /// static state so a test can build the same snapshot twice under different
  /// locales without leaking configuration between cases. The production
  /// caller passes the resolved app locale.
  static PrayerWidgetSnapshot build(
    PrayerDay day,
    AppSettings settings,
    DateTime now,
    AppLocalizations l10n, {
    required String? locationShort,
    required String timeFormatterLocale,
    required bool darkThemeEffective,
  }) {
    TimeFormatter.locale(timeFormatterLocale);

    final next =
        day.currentOrNextPrayer(now) ??
        PrayerTime(kind: PrayerKind.fajr, time: day.nextDayFajr);
    final remaining = next.time.difference(now);
    final countdown = remaining.isNegative ? Duration.zero : remaining;

    final pastKinds = <PrayerKind>{
      for (final kind in PrayerKind.values)
        if (day.prayer(kind)?.time.isBefore(now) ?? false) kind,
    };
    // Tomorrow's Fajr closes the sequence: after Isha the widget must roll the
    // accent dot onto a *future* occurrence, not back onto today's past Fajr.
    final entries = <PrayerTime>[
      ...PrayerKind.five.map(day.prayer).whereType<PrayerTime>(),
      PrayerTime(kind: PrayerKind.fajr, time: day.nextDayFajr),
    ];

    return PrayerWidgetSnapshot(
      locationShort: _shorten(
        locationShort ?? settings.effectiveLocationName ?? settings.cityName,
      ),
      nextPrayerName: next.kind.localized(l10n),
      nextPrayerTime: TimeFormatter.clock(next.time),
      nextPrayerCountdown: l10n.widgetIn(
        TimeFormatter.longCountdown(countdown),
      ),
      // True black only makes sense in dark mode; a light-theme AMOLED flag is
      // remembered but deliberately not applied to the widget either.
      amoled: settings.amoled && darkThemeEffective,
      activeKind: next.kind,
      pastKinds: pastKinds,
      clockEntries: entries,
      clockNames: entries.map((e) => e.kind.localized(l10n)).join(';'),
      clockTimeLabels: entries
          .map((e) => TimeFormatter.clock(e.time))
          .join(';'),
      countdownPrefix: l10n.widgetIn(''),
      countdownUnits: jsonEncode({
        'd': l10n.unitDays,
        'h': l10n.unitHours,
        'm': l10n.unitMinutes,
        's': l10n.unitSeconds,
      }),
    );
  }

  /// First comma-separated part of a place name ("Halifax, NS, Canada" →
  /// "Halifax"), dropped to the "—" placeholder when empty.
  static String _shorten(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '—';
    final first = raw.split(',').first.trim();
    return first.isEmpty ? '—' : first;
  }
}
