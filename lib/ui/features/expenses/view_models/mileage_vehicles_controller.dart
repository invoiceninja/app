import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/repositories/user_settings_repository.dart'
    show applySettingsPatch;
import 'package:admin/domain/expenses/mileage.dart';

/// Writes one `company_user.settings` patch: `UserSettingsRepository
/// .patchSettings` for the company, a recorder in a test.
typedef MileageSettingsWriter =
    Future<bool> Function(Map<String, Object?> patch);

/// The user's mileage vehicles and where their trips start, as Expense
/// Settings and the Mileage dialog show and change them. Stored in
/// `flutter_mileage` ([MileageDefaults]), the user's own for the company.
///
/// Every change is one patch: a vehicle is written alone under its id
/// ([MileageDefaults.vehiclePatch]), so saving one never takes another away,
/// even one just added on another device. The patch is laid over the local
/// copy at once (the screen doesn't wait for the database) and written
/// through [write]; [updates] brings in what another screen or a sync wrote.
class MileageVehiclesController extends ChangeNotifier {
  MileageVehiclesController({
    required Map<String, dynamic>? settings,
    required this.rememberedName,
    required this.fallbackUnit,
    required MileageSettingsWriter write,
    Stream<Map<String, dynamic>?>? updates,
  }) : _settings = settings ?? const {},
       _write = write {
    _read();
    _updates = updates?.listen((next) {
      // A store not yet there, or a change to some other setting: nothing
      // of ours moved, so the screens keep what the user is typing.
      if (next == null ||
          const DeepCollectionEquality().equals(
            next[MileageDefaults.settingsKey],
            _settings[MileageDefaults.settingsKey],
          )) {
        return;
      }
      _settings = next;
      _read();
      notifyListeners();
    });
  }

  /// What the vehicle made from the rate last used is called
  /// ([MileageDefaults.withRememberedVehicle]): translated by the caller.
  final String rememberedName;

  /// The unit of a remembered rate stored without one: the company's
  /// country's ([MileageUnit.forCountry]).
  final MileageUnit fallbackUnit;

  final MileageSettingsWriter _write;
  StreamSubscription<Map<String, dynamic>?>? _updates;
  Map<String, dynamic> _settings;
  late MileageDefaults _defaults;

  /// The stored defaults with the remembered rate as the first vehicle when
  /// there are none yet.
  MileageDefaults get defaults => _defaults;

  List<MileageVehicle> get vehicles => _defaults.vehicles;

  /// The vehicle a new trip starts on.
  MileageVehicle? get defaultVehicle => _defaults.defaultVehicle;

  /// Whether [id] is the one stored as made from the remembered rate, and not
  /// yet saved: using it stores it.
  bool isUnsaved(String id) =>
      id == MileageDefaults.rememberedVehicleId &&
      MileageDefaults.fromSettings(_settings).vehicleById(id) == null;

  void _read() {
    _defaults = MileageDefaults.fromSettings(
      _settings,
    ).withRememberedVehicle(name: rememberedName, unit: fallbackUnit);
  }

  bool _disposed = false;

  /// [notify] false: a save made while its screen closes, with no one left
  /// to tell (and a listener mid-teardown that must not be called).
  Future<bool> _apply(Map<String, Object?> patch, {bool notify = true}) {
    _settings = applySettingsPatch(_settings, patch);
    _read();
    if (notify && !_disposed) notifyListeners();
    return _write(patch).catchError((Object _) => false);
  }

  /// The remembered vehicle, while it is only shown: a vehicle added next to
  /// it would otherwise take its place (it is shown only while there are
  /// none), so it is written with the change.
  Map<String, Object?> _keepRemembered(String changedId) {
    if (changedId == MileageDefaults.rememberedVehicleId ||
        !isUnsaved(MileageDefaults.rememberedVehicleId)) {
      return const {};
    }
    final remembered = _defaults.vehicleById(
      MileageDefaults.rememberedVehicleId,
    );
    return remembered == null
        ? const {}
        : MileageDefaults.vehiclePatch(remembered);
  }

  /// [patch] plus the default written out whenever it would otherwise move
  /// on its own: the default is the first by name until one is chosen, so a
  /// vehicle that sorts ahead (or the first one saved) would take it.
  /// [wanted] is the vehicle that should be it; null keeps the current one.
  Map<String, Object?> _pinningDefault(
    Map<String, Object?> patch, {
    String? wanted,
  }) {
    final before = _defaults.defaultVehicle?.id;
    final after = MileageDefaults.fromSettings(
      applySettingsPatch(_settings, patch),
    ).withRememberedVehicle(name: rememberedName, unit: fallbackUnit);
    // With none yet, the first saved: written out so a later one that
    // sorts ahead doesn't take it.
    final target = wanted ?? before ?? after.defaultVehicle?.id;
    if (target == null ||
        after.vehicleById(target) == null ||
        after.defaultVehicleId == target) {
      return patch;
    }
    final moves = after.defaultVehicle?.id != target;
    if (wanted == null && before != null && !moves) return patch;
    return {...patch, ...MileageDefaults.defaultVehiclePatch(target)};
  }

  /// Adds [vehicle] or saves it over the one with its id. [makeDefault] makes
  /// it the one new trips start on; false hands that to another vehicle if it
  /// had it; null leaves the default where it is.
  Future<bool> saveVehicle(MileageVehicle vehicle, {bool? makeDefault}) {
    final patch = {
      ..._keepRemembered(vehicle.id),
      ...MileageDefaults.vehiclePatch(vehicle),
    };
    String? wanted;
    if (makeDefault == true) {
      wanted = vehicle.id;
    } else if (makeDefault == false &&
        _defaults.defaultVehicle?.id == vehicle.id) {
      // Unticked on the default (chosen or only first by name): the next
      // vehicle takes it, written out so it sticks.
      final after = MileageDefaults.fromSettings(
        applySettingsPatch(_settings, patch),
      ).withRememberedVehicle(name: rememberedName, unit: fallbackUnit);
      wanted = after.vehicles
          .where((v) => v.id != vehicle.id)
          .map((v) => v.id)
          .firstOrNull;
      if (wanted == null) {
        return _apply({
          ...patch,
          if (_defaults.defaultVehicleId == vehicle.id)
            ...MileageDefaults.defaultVehiclePatch(null),
        });
      }
    }
    return _apply(_pinningDefault(patch, wanted: wanted));
  }

  Future<bool> removeVehicle(String id) =>
      _apply(_defaults.removeVehiclePatch(id));

  Future<bool> makeDefault(String id) => _apply({
    if (isUnsaved(id))
      ...MileageDefaults.vehiclePatch(_defaults.vehicleById(id)!),
    ...MileageDefaults.defaultVehiclePatch(id),
  });

  /// Where trips start for a vehicle with no start of its own; null for the
  /// company's address.
  Future<bool> setStartAddress(String? address, {bool notify = true}) =>
      _apply(MileageDefaults.startAddressPatch(address), notify: notify);

  /// What a trip saved: the rate and unit last used (read by builds from
  /// before vehicles), and the vehicle it went on when its rate changed or it
  /// was the remembered one, not yet stored.
  Future<bool> saveTrip({
    required MileageDefaults used,
    MileageVehicle? vehicle,
  }) {
    final stored = vehicle == null ? null : _storedVehicle(vehicle.id);
    return _apply({
      ...used.toPatch(),
      if (vehicle != null && stored != vehicle) ...{
        ..._keepRemembered(vehicle.id),
        ...MileageDefaults.vehiclePatch(vehicle),
      },
    });
  }

  MileageVehicle? _storedVehicle(String id) =>
      MileageDefaults.fromSettings(_settings).vehicleById(id);

  @override
  void dispose() {
    _disposed = true;
    unawaited(_updates?.cancel());
    super.dispose();
  }
}
