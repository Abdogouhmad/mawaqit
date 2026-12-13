import 'dart:async';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mawaqit/data/models/app_settings.dart';
import 'package:mawaqit/data/models/prayer_time.dart';
import 'package:mawaqit/data/repositories/location_repository.dart';
import 'package:mawaqit/data/repositories/prayer_times_repository.dart';
import 'package:mawaqit/data/services/background_scheduler.dart';
import 'package:mawaqit/data/services/prayer_widget_service.dart';
import 'package:mawaqit/features/settings/settings_controller.dart';
import 'package:mawaqit/l10n/ambient_l10n.dart';
import 'package:mawaqit/providers/providers.dart';

/// Immutable snapshot of everything the Home screen renders.
@immutable
class HomeState {
  const HomeState({
    required this.now,
    this.day,
    this.locationName = '',
    this.latitude,
    this.longitude,
    this.fromManual = false,
    this.isTraveling = false,
    this.travelName,
    this.currentPrayer,
    this.nextPrayer,
    this.methodLabel = '',
    this.isLoading = true,
    this.error,
  });

  final DateTime now;
  final PrayerDay? day;
  final String locationName;

  /// Resolved coordinates for [day].
  ///
  /// Carried on the state rather than re-resolved by each screen: the Times tab
  /// needs them, and a second `Geolocator.getCurrentPosition` would mean a
  /// second GPS round trip — and a second permission prompt — for a user who
  /// opened the tab seconds after Home. `null` until a location has been
  /// resolved, which is what [hasLocationResolved] reports.
  final double? latitude;
  final double? longitude;

  final bool fromManual;

  /// Temporary travel override in effect for this snapshot. Rendered as a
  /// one-tap banner on Home so the user can always get back to the saved city.
  final bool isTraveling;
  final String? travelName;

  final PrayerTime? currentPrayer;
  final PrayerTime? nextPrayer;
  final String methodLabel;
  final bool isLoading;
  final String? error;

  /// Whether coordinates are available, i.e. a location has been resolved.
  bool get hasLocationResolved => latitude != null && longitude != null;

  HomeState copyWith({
    DateTime? now,
    PrayerDay? day,
    String? locationName,
    double? latitude,
    double? longitude,
    bool? fromManual,
    bool? isTraveling,
    String? travelName,
    PrayerTime? currentPrayer,
    PrayerTime? nextPrayer,
    String? methodLabel,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) {
    return HomeState(
      now: now ?? this.now,
      day: day ?? this.day,
      locationName: locationName ?? this.locationName,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      fromManual: fromManual ?? this.fromManual,
      isTraveling: isTraveling ?? this.isTraveling,
      travelName: travelName ?? this.travelName,
      currentPrayer: currentPrayer ?? this.currentPrayer,
      nextPrayer: nextPrayer ?? this.nextPrayer,
      methodLabel: methodLabel ?? this.methodLabel,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Loads prayer times, drives the countdown ticker, and orchestrates
/// notification scheduling for the current day.
class HomeController extends AsyncNotifier<HomeState> {
  Timer? _ticker;
  DateTime? _computedFor;

  /// Latest known settings, tracked without making this notifier *depend* on
  /// them. See [build].
  AppSettings _settings = const AppSettings();

  /// The launch-only work (alarm-pipeline init + daily WorkManager
  /// registration), shared by every caller that needs it.
  ///
  /// Held as a future rather than a boolean guard: scheduling must wait for
  /// [NotificationService.init] to finish, because a schedule that runs first
  /// resolves the adhan sound before the installed application id has been
  /// primed and arms the native alarms with no sound at all. A plain boolean
  /// guard let that race happen on every cold start.
  Future<bool>? _launchWork;

  /// Next-prayer time the live pre-prayer reminder already fired for — guards
  /// the boundary test below so one reminder rings per occurrence, no matter
  /// how many ticks pass while inside the lead window.
  DateTime? _remindFiredFor;

  @override
  Future<HomeState> build() async {
    // `read`, not `watch`. Watching here is what turned every settings tap into
    // a full teardown: Riverpod would cancel this notifier, re-run `build`, and
    // re-run the alarm init + WorkManager registration + OTA network fetch, on
    // top of a full-screen spinner. Settings changes are now handled by the
    // listener below, which recomputes only what actually depends on them.
    _settings = await ref.read(settingsProvider.future);

    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (_, next) {
      final value = next.value;
      if (value == null) return;
      _onSettingsChanged(value);
    });

    // Start the launch work now, but never block the first paint on it: the
    // cached day can render immediately. [_apply] awaits this same future
    // before arming the day, so the two can never run out of order.
    unawaited(_ensureLaunchWork());

    // The ticker exists to catch prayer boundaries (and midnight), not to
    // repaint the countdown: the screen derives that from [homeClockProvider].
    // Pausing it while Home is not mounted avoids a state emission every second
    // for a tab nobody is looking at.
    ref.onCancel(_stopTicker);
    ref.onResume(() {
      _startTicker();
      _tick();
    });
    _startTicker();
    ref.onDispose(_stopTicker);

    final home = await _resolveOrFallback(_settings, DateTime.now());
    _computedFor = home.now;
    return home;
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  /// Launch-only work: initialise the alarm pipeline and register the periodic
  /// reschedule. Update checks now live in a host above the router.
  ///
  /// Deliberately *not* inline in [build]: the day can render from cache while
  /// this runs. The returned future is what [_apply] waits on, so scheduling
  /// can never overtake plugin initialisation.
  Future<bool> _ensureLaunchWork() {
    final active = _launchWork;
    if (active != null) return active;
    final future = _runLaunchWorkOnce();
    _launchWork = future;
    return future;
  }

  /// Returns whether the pipeline is ready to schedule against.
  ///
  /// A transient failure clears [_launchWork] so the next refresh or rollover
  /// retries it instead of leaving the process unable to arm anything until
  /// the app is restarted.
  Future<bool> _runLaunchWorkOnce() async {
    try {
      // Hand the notification layer the *user's* chosen language, not the
      // device locale, so the very first scheduled notification is already in
      // the right language.
      final settings = await ref.read(settingsRepositoryProvider).load();
      final Locale locale = resolveAppLocale(
        settings.language,
        PlatformDispatcher.instance.locale,
      );
      await ref.read(notificationServiceProvider).init(locale: locale);
    } catch (error) {
      debugPrint('HomeController launch work failed: $error');
      _launchWork = null;
      return false;
    }

    // Best-effort: failing to register the periodic reschedule must not stop
    // today's alarms from being armed. The app still re-arms on launch, on
    // midnight and on a settings change; WorkManager is only the safety net.
    try {
      await BackgroundScheduler.registerDailyReschedule();
    } catch (error) {
      debugPrint(
        'HomeController could not register the daily reschedule: $error',
      );
    }
    return true;
  }

  /// Re-derives the day against new settings without tearing the screen down.
  ///
  /// `SettingsController.save` already triggers `rescheduleNow`, so the *alarms*
  /// are re-armed by the time this runs. This is only about what the home screen
  /// displays, which is a much narrower dependency than the notifier used to
  /// assume: a theme or sound preference is not visible here at all, so it
  /// leaves the state — and the running countdown — completely untouched.
  void _onSettingsChanged(AppSettings next) {
    final previous = _settings;
    _settings = next;

    final timesChanged = next.changesPrayerTimesFrom(previous);
    if (!timesChanged) return;

    unawaited(_reloadTimes());
  }

  Future<void> _reloadTimes() async {
    try {
      final home = await _resolveOrFallback(_settings, DateTime.now());
      if (!ref.mounted) return;
      _computedFor = home.now;
      state = AsyncData(home);
    } catch (_) {
      // _resolveOrFallback already folds a resolve failure into HomeState.error
      // and keeps the previous day, so there is nothing further to do here.
    }
  }

  Future<HomeState> _resolveOrFallback(
    AppSettings settings,
    DateTime now,
  ) async {
    // GPS mode renders instantly from the last known fix, then applies the
    // fresh GPS location in the background once it lands. The user never waits
    // on the GPS chip to see prayer times again.
    if (settings.locationMode == LocationMode.autoGps &&
        !settings.isTraveling) {
      final cached = await LocationRepository.cached();
      if (cached != null) {
        final day = _dayFor(cached.latitude, cached.longitude, settings, now);
        final home = _derive(cached, day, settings, now);
        _apply(day, settings, locationShort: cached.displayName);
        unawaited(_refreshFromGps(settings, now, cached));
        return home;
      }
    }

    try {
      final location = await ref
          .read(locationRepositoryProvider)
          .resolve(settings: settings);

      final day = _dayFor(location.latitude, location.longitude, settings, now);
      final home = _derive(location, day, settings, now);
      _apply(day, settings, locationShort: location.displayName);
      return home;
    } catch (error) {
      final previous = state.hasValue ? state.value : null;
      return HomeState(
        now: now,
        day: previous?.day,
        locationName: previous?.locationName ?? '',
        // Kept on purpose: a failed *refresh* must not blank the coordinates the
        // Times tab is still rendering from.
        latitude: previous?.latitude,
        longitude: previous?.longitude,
        fromManual: previous?.fromManual ?? false,
        isTraveling: settings.isTraveling,
        travelName: settings.travelName,
        isLoading: false,
        error: error.toString(),
      );
    }
  }

  PrayerDay _dayFor(
    double latitude,
    double longitude,
    AppSettings settings,
    DateTime now,
  ) {
    return ref
        .read(prayerTimesRepositoryProvider)
        .forDate(
          date: now,
          latitude: latitude,
          longitude: longitude,
          parameters: settings.parameters,
        );
  }

  /// Fires notification scheduling for [day] without blocking, and refreshes
  /// the Android home-screen widget with the same day's snapshot.
  void _apply(PrayerDay day, AppSettings settings, {String? locationShort}) {
    unawaited(_armDay(day, settings));
    unawaited(
      PrayerWidgetService.sync(day, settings, locationShort: locationShort),
    );
  }

  /// Arms [day] once the notification pipeline is ready.
  ///
  /// This is the fix for the "silent adhan after a cold start" race: the old
  /// code launched init and scheduling side by side, so scheduling could win
  /// and resolve the adhan to an empty sound before [NotificationService.init]
  /// had primed the installed application id. Waiting here costs nothing on
  /// screen — the day is already rendered from the cached fix.
  Future<void> _armDay(PrayerDay day, AppSettings settings) async {
    final ready = await _ensureLaunchWork();
    if (!ready || !ref.mounted) return;
    try {
      await ref.read(notificationServiceProvider).scheduleDay(day, settings);
    } catch (error) {
      debugPrint('HomeController could not arm today: $error');
    }
  }

  /// Polls a fresh GPS fix in the background and, when the coordinates moved
  /// meaningfully, recomputes the day and swaps it into the running state.
  Future<void> _refreshFromGps(
    AppSettings settings,
    DateTime now,
    ResolvedLocation cached,
  ) async {
    try {
      final location = await ref
          .read(locationRepositoryProvider)
          .resolve(settings: settings);
      if (!ref.mounted || location.fromManual) return;

      // resolve() returns the cached fix when GPS is unavailable — no-op.
      final moved =
          (location.latitude - cached.latitude).abs() > 0.0005 ||
          (location.longitude - cached.longitude).abs() > 0.0005;
      if (!moved && location.displayName == cached.displayName) return;

      // Bail if settings changed under us (e.g. the user picked a city).
      final latest = await ref.read(settingsProvider.future);
      if (!ref.mounted ||
          latest.locationMode != LocationMode.autoGps ||
          latest.isTraveling ||
          latest.calculationMethod != settings.calculationMethod ||
          latest.madhab != settings.madhab) {
        return;
      }

      final day = _dayFor(
        location.latitude,
        location.longitude,
        settings,
        DateTime.now(),
      );
      final home = _derive(location, day, settings, DateTime.now());
      _apply(day, settings, locationShort: location.displayName);
      _computedFor = home.now;
      state = AsyncData(home);
    } catch (_) {
      // GPS fix unavailable — the cached snapshot continues to serve.
    }
  }

  HomeState _derive(
    ResolvedLocation location,
    PrayerDay day,
    AppSettings settings,
    DateTime now,
  ) {
    return _deriveWith(
      HomeState(
        now: now,
        day: day,
        locationName: location.displayName,
        latitude: location.latitude,
        longitude: location.longitude,
        fromManual: location.fromManual,
        isTraveling: settings.isTraveling,
        travelName: settings.travelName,
        methodLabel: PrayerTimesRepository.shortLabel(
          settings.calculationMethod,
        ),
      ),
      now,
    );
  }

  HomeState _deriveWith(HomeState base, DateTime now) {
    final day = base.day;
    if (day == null) return base;

    PrayerTime? current;
    PrayerTime? next;
    for (final p in day.prayers) {
      if (!p.time.isAfter(now)) {
        current = p;
      } else {
        next = p;
        break;
      }
    }
    if (next == null) {
      next = PrayerTime(kind: PrayerKind.fajr, time: day.nextDayFajr);
      current ??= day.prayers.last;
    }

    return base.copyWith(
      now: now,
      day: day,
      currentPrayer: current,
      nextPrayer: next,
      isLoading: false,
      clearError: true,
    );
  }

  void _tick() {
    final previous = state.hasValue ? state.value : null;
    if (previous == null) return;
    final now = DateTime.now();

    if (_computedFor == null || !_sameDay(_computedFor!, now)) {
      unawaited(_reload(previous));
      return;
    }
    final derived = _deriveWith(previous, now);
    final nextChanged = derived.nextPrayer?.time != previous.nextPrayer?.time;
    final currentChanged =
        derived.currentPrayer?.kind != previous.currentPrayer?.kind;
    if (nextChanged && derived.day != null) {
      // A prayer rolled over — refresh the widget's next-prayer highlight and
      // countdown so it never goes stale between app launches.
      unawaited(
        PrayerWidgetService.sync(
          derived.day!,
          _settings,
          locationShort: previous.locationName,
        ),
      );
    }

    // A new prayer's adhan time just arrived while the app is open. Fire it
    // directly so it rings + takes over the screen (the scheduled channel sound
    // is unreliable here) instead of waiting for the background path.
    if (previous.currentPrayer != null &&
        derived.currentPrayer != null &&
        previous.currentPrayer!.kind != derived.currentPrayer!.kind) {
      _maybeFireAdhan(derived);
    }

    // The pre-prayer reminder's lead-time boundary just arrived while the app
    // is open. Fire it directly too (direct chime, scheduled card cancelled)
    // so the real reminder rings the selected tone instead of a frozen channel
    // sound. The 60s freshness window mirrors the adhan guard: if the app was
    // backgrounded across the boundary and resumed much later, the scheduled
    // card already covered it and re-ringing would double up.
    final settings = _settings;
    final next = derived.nextPrayer;
    if (next != null && settings.prePrayerEnabled && settings.leadMinutes > 0) {
      final boundary = next.time.subtract(
        Duration(minutes: settings.leadMinutes),
      );
      final sinceBoundary = now.difference(boundary).inSeconds;
      if (sinceBoundary >= 0 &&
          sinceBoundary <= 60 &&
          _remindFiredFor != next.time) {
        _remindFiredFor = next.time;
        unawaited(_maybeFireReminder(derived, settings));
      }
    }

    // Publish only when the schedule itself moved. The countdown's remaining
    // time and progress are recomputed from [homeClockProvider] by the widgets
    // that actually display them, so emitting a new state every second would
    // rebuild the whole Home body — five tiles and two cards — for a string one
    // leaf widget reads.
    if (nextChanged || currentChanged) state = AsyncData(derived);
  }

  Future<void> _maybeFireReminder(HomeState home, AppSettings settings) async {
    final day = home.day;
    final next = home.nextPrayer;
    if (day == null || next == null) return;
    try {
      await ref
          .read(notificationServiceProvider)
          .firePrayerReminder(day: day, prayer: next, settings: settings);
    } catch (_) {
      // The scheduled card still covers this occurrence — nothing to do.
    }
  }

  Future<void> _maybeFireAdhan(HomeState home) async {
    final settings = _settings;
    final day = home.day;
    final current = home.currentPrayer;
    if (day == null || current == null) return;
    // Only fire when the rollover is fresh — if the app was backgrounded across
    // a prayer time and resumed later, the scheduled alarm already handled it
    // and re-ringing on resume would double up.
    if (DateTime.now().difference(current.time).inSeconds > 45) return;
    try {
      await ref
          .read(notificationServiceProvider)
          .firePrayerAdhan(day: day, prayer: current, settings: settings);
    } catch (_) {
      // The scheduled alarm still covers the background case — nothing to do.
    }
  }

  /// Midnight rollover, or an explicit pull-to-refresh.
  ///
  /// Uses the tracked [_settings] rather than re-reading the provider: a
  /// rollover is a pure time event and has no reason to wait on (or invalidate)
  /// anything the user just did.
  Future<void> _reload(HomeState previous) async {
    try {
      final home = await _resolveOrFallback(_settings, DateTime.now());
      if (!ref.mounted) return;
      _computedFor = home.now;
      // No intermediate AsyncLoading: the previous day stays on screen until the
      // new one is ready, so a refresh or a midnight rollover no longer blanks
      // the whole page to a spinner.
      state = AsyncData(home);
    } catch (error) {
      if (!ref.mounted) return;
      state = AsyncData(
        previous.copyWith(now: DateTime.now(), error: error.toString()),
      );
    }
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

final homeControllerProvider = AsyncNotifierProvider<HomeController, HomeState>(
  HomeController.new,
);

/// A once-a-second clock for the parts of Home that genuinely tick.
///
/// Separate from [homeControllerProvider] on purpose: the controller wakes for
/// prayer boundaries, while the countdown needs a frame every second. Keeping
/// the two apart means the second hand repaints one leaf instead of the page.
/// Auto-disposed, so the timer stops with the Home tab.
final homeClockProvider = StreamProvider<DateTime>((ref) async* {
  yield DateTime.now();
  yield* Stream<DateTime>.periodic(
    const Duration(seconds: 1),
    (_) => DateTime.now(),
  );
}, isAutoDispose: true);
