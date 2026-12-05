import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mawaqit/src/home_widget/widget_tokens.dart';

/// The 2×2 redesign is a contract, not a preference: every fact must be in the
/// one card a launcher can pin, and the generated native widget must not offer
/// a resize that hides them behind a second layout.
void main() {
  const sourcePath = 'lib/src/home_widget/prayer_widget.dart';
  const xmlPath = 'android/app/src/main/res/xml/prayer_widget_home_widget.xml';
  const kotlinPath =
      'android/app/src/main/kotlin/com/freesoftware/mawaqit/PrayerWidgetHomeWidget.kt';
  const dartHelperPath = 'lib/src/home_widget/prayer_widget.home_widget.dart';

  late String source;
  late String xml;
  late String kotlin;
  late String helper;

  setUpAll(() {
    source = File(sourcePath).readAsStringSync();
    xml = File(xmlPath).readAsStringSync();
    kotlin = File(kotlinPath).readAsStringSync();
    helper = File(dartHelperPath).readAsStringSync();
  });

  test('the DSL emits one fixed card and no size variants', () {
    expect(source, contains('widget: _card'));
    for (final removed in [
      'HWSizeAdaptive',
      'androidSizeRanges',
      '_smallCard',
      '_mediumCard',
      'HWAndroidSizeRange',
    ]) {
      expect(source, isNot(contains(removed)), reason: '$removed must be gone');
    }
  });

  test(
    'the one card carries location, prayer, countdown, time and dots only',
    () {
      for (final content in [
        '[_topLine, _hero, _standardFooter, _clockData]',
        '[_topLine, _hero, _amoledFooter, _clockData]',
      ]) {
        expect(source, contains(content));
      }
      for (final key in [
        'locationShort',
        'nextPrayerName',
        'nextPrayerCountdown',
        'nextPrayerTime',
        'fajrIsActive',
        'dhuhrIsActive',
        'asrIsActive',
        'maghribIsActive',
        'ishaIsActive',
      ]) {
        expect(source, contains("'$key'"), reason: '$key must be in the card');
      }
      // 1.3.0 deliberately drops the extra date and route hint: they crowded
      // a card that is meant to be read at a glance.
      for (final removed in [
        'hijriDate',
        'clockHijri',
        'showHijri',
        'showQuickActions',
        'HWText.localized',
      ]) {
        expect(
          source,
          isNot(contains(removed)),
          reason: '$removed must not be in the card',
        );
      }
    },
  );

  test('the card is declared as a non-resizable 2×2 widget', () {
    expect(source, contains('resizeMode: HWAndroidResizeMode.none'));
    expect(source, contains('targetCellWidth: 2'));
    expect(source, contains('targetCellHeight: 2'));
    expect(xml, contains('android:resizeMode="none"'));
    expect(xml, contains('android:targetCellWidth="2"'));
    expect(xml, contains('android:targetCellHeight="2"'));
    expect(xml, contains('android:minResizeWidth="110dp"'));
    expect(xml, contains('android:maxResizeWidth="110dp"'));
  });

  test('content is inset from the rounded 2×2 border', () {
    final inset = '${WidgetTokens.insetContent.toStringAsFixed(1)}.dp';
    expect(source, contains('WidgetTokens.insetContent'));
    expect(
      kotlin,
      contains(
        'padding(start = $inset, top = $inset, end = $inset, bottom = $inset)',
      ),
      reason: 'the card content must clear the 24dp corner radius',
    );
  });

  test('generated native code has no alternate size branch', () {
    expect(kotlin, isNot(contains('when (LocalSize.current)')));
    expect(kotlin, isNot(contains('override val sizeMode')));
    expect(kotlin, isNot(contains('DpSize(')));
    expect(kotlin, contains('mawaqit:///times?homeWidget'));
  });

  test('the generated helper keeps the clock fields available to Dart', () {
    for (final key in [
      'nextPrayerAt',
      'prayerTimes',
      'prayerNames',
      'clockTimeLabels',
      'countdownPrefix',
      'countdownUnits',
    ]) {
      expect(helper, contains('String? $key'));
    }
  });
}
