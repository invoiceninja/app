import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:admin/app/linux_package.dart';
import 'package:admin/data/db/database_opener.dart'
    show localStoreExists, localStoreOpensWith;
import 'package:admin/data/services/token_storage.dart'
    show kDbEncryptionKeyName;

final _log = Logger('LinuxSecretStorage');

/// Where the Linux app keeps its secrets: the SQLCipher key and the auth
/// tokens, all in one JSON object, as `flutter_secure_storage_linux` keeps
/// them (docs/flatpak.md § A Flatpak whose Secret portal fails falls back to
/// the host keyring).
enum SecretBackend {
  /// The plugin: libsecret's Simple API, whose own backend is the Secret
  /// portal's file in a sandbox that has one and the host keyring elsewhere.
  keyring('keyring'),

  /// The host keyring (`org.freedesktop.secrets`) through the runner's
  /// `invoice_ninja/secret_service` channel, which bypasses libsecret's
  /// choice. Only ever switched to from [keyring] in a sandbox.
  service('service'),

  /// A 0600 file in the app's own data folder, by the user's consent on the
  /// keyring screen, and only while no store exists.
  appFolder('app_folder');

  const SecretBackend(this.marker);

  /// What the marker file says.
  final String marker;

  static SecretBackend? fromMarker(String text) {
    final trimmed = text.trim();
    for (final b in values) {
      if (b.marker == trimmed) return b;
    }
    return null;
  }
}

/// Names the backend that holds the key, so a later launch goes straight
/// there and never mints a key in another one.
const kSecretBackendMarkerName = 'secret_backend';

/// The [SecretBackend.appFolder] folder, made 0700 before anything is
/// written in it, and its file.
const kAppFolderSecretsDir = 'secrets';
const kAppFolderSecretsName = 'secrets.json';

/// How long a probe in front of `runApp` may take (`snapctl`, the facts the
/// keyring screen reads): boot must always reach `runApp`.
const kSecretProbeBudget = Duration(seconds: 3);

/// The runner's channel (`linux/runner/secret_service.cc`): this app's own
/// item in the host keyring, one per [package] (`flatpak` or `snap`), never
/// the plugin's. `lookup` returns its JSON blob, or null only when there is no
/// such item (a keyring left locked is a `KeyringLocked` error), `store`
/// replaces it, `clear` removes it.
class SecretServiceChannel {
  const SecretServiceChannel({
    required this.package,
    MethodChannel channel = const MethodChannel('invoice_ninja/secret_service'),
  }) : _channel = channel;

  final String package;
  final MethodChannel _channel;

  Future<String?> lookup() =>
      _channel.invokeMethod<String>('lookup', {'package': package});

  Future<void> store(String value) =>
      _channel.invokeMethod('store', {'package': package, 'value': value});

  Future<void> clear() => _channel.invokeMethod('clear', {'package': package});
}

/// The item a packaging keeps in the host keyring.
String secretServicePackageName(LinuxPackage package) => package.name;

/// Whether a Flatpak may talk to the host keyring: its effective
/// permissions, written to `/.flatpak-info` at launch with the user's
/// `flatpak override`s merged in. `talk` or `own` on `org.freedesktop.secrets`
/// (or a wildcard over it), or the whole session bus.
bool flatpakInfoGrantsSecretService(String info) {
  String? section;
  for (final raw in const LineSplitter().convert(info)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      section = line.substring(1, line.length - 1);
      continue;
    }
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    if (section == 'Context' && key == 'sockets') {
      if (value.split(';').map((s) => s.trim()).contains('session-bus')) {
        return true;
      }
    }
    if (section == 'Session Bus Policy') {
      final covers =
          key == 'org.freedesktop.secrets' ||
          (key.endsWith('.*') &&
              'org.freedesktop.secrets'.startsWith(
                key.substring(0, key.length - 1),
              ));
      if (covers && (value == 'talk' || value == 'own')) return true;
    }
  }
  return false;
}

/// The facts the keyring screen words its advice from.
@immutable
class KeyringFallbackFacts {
  const KeyringFallbackFacts({
    required this.sandboxed,
    required this.servicePermitted,
    required this.storeExists,
  });

  /// A Flatpak or Snap: libsecret's default there is the Secret portal.
  final bool sandboxed;

  /// The sandbox may already talk to the host keyring, so its command would
  /// change nothing and isn't offered.
  final bool servicePermitted;

  /// A store exists, so [SecretBackend.appFolder] is refused: a key kept
  /// there would be a new one, and the store would never open again.
  final bool storeExists;
}

/// What [LinuxSecretStorage.useAppFolder] did.
enum AppFolderOutcome { adopted, refusedStoreExists, failed }

/// The `flutter_secure_storage` platform on Linux: the plugin, unless the
/// plugin cannot reach a keyring. Installed by `main.dart` before the store
/// opens, so both secure-storage call sites (the database key and the auth
/// tokens) go through it.
///
/// - A marker names the backend that holds the key, and a launch goes
///   straight there. No marker, or [SecretBackend.keyring], tries the plugin.
/// - When the plugin throws inside a sandbox that may talk to the host keyring,
///   the host keyring is tried directly ([SecretServiceChannel]). The switch is
///   made only where it cannot strand a key: no store yet; or a store that the
///   host keyring's key provably opens ([keyOpensStore]), with no portal
///   keyring file and no marker saying the plugin held it. The marker is
///   written before anything is.
/// - A database key a blob backend already holds is never overwritten, and a
///   blob that can't be read is an error, never "no key".
/// - [useAppFolder] keeps the secrets in a 0600 file in a 0700 folder
///   instead, by consent, and only while no store exists.
class LinuxSecretStorage extends FlutterSecureStoragePlatform {
  LinuxSecretStorage({
    required FlutterSecureStoragePlatform keyring,
    required this.sandboxed,
    required Future<Directory> Function() supportDirectory,
    required Future<bool> Function() storeExists,
    required Future<bool> Function() servicePermitted,
    required Future<bool> Function() portalKeyringExists,
    required SecretServiceChannel service,
    Future<bool> Function(String key)? keyOpensStore,
    Future<void> Function(String path) restrictToOwner = restrictFileToOwner,
  }) : _keyring = keyring,
       _service = service,
       _keyOpensStore = keyOpensStore ?? ((_) async => false),
       _supportDirectory = supportDirectory,
       _storeExists = storeExists,
       _servicePermitted = servicePermitted,
       _portalKeyringExists = portalKeyringExists,
       _restrictToOwner = restrictToOwner;

  final FlutterSecureStoragePlatform _keyring;
  final SecretServiceChannel _service;
  final bool sandboxed;
  final Future<Directory> Function() _supportDirectory;
  final Future<bool> Function() _storeExists;
  final Future<bool> Function() _servicePermitted;
  final Future<bool> Function() _portalKeyringExists;
  final Future<bool> Function(String key) _keyOpensStore;
  final Future<void> Function(String path) _restrictToOwner;

  /// The one installed by [install]; null off Linux.
  static LinuxSecretStorage? get installed => _installed;
  static LinuxSecretStorage? _installed;

  /// Wraps the plugin's platform instance, once. Linux only.
  static LinuxSecretStorage install() {
    final existing = _installed;
    if (existing != null) return existing;
    final package = detectLinuxPackage();
    final storage = LinuxSecretStorage(
      keyring: FlutterSecureStoragePlatform.instance,
      sandboxed: package != LinuxPackage.none,
      supportDirectory: getApplicationSupportDirectory,
      storeExists: localStoreExists,
      servicePermitted: () => sandboxMayTalkToSecretService(package),
      portalKeyringExists: portalKeyringFileExists,
      service: SecretServiceChannel(package: secretServicePackageName(package)),
      keyOpensStore: localStoreOpensWith,
    );
    FlutterSecureStoragePlatform.instance = storage;
    return _installed = storage;
  }

  /// The backend this process uses, once known.
  SecretBackend? get backend => _backend;
  SecretBackend? _backend;

  /// Serializes every operation: the blob backends read, change and write
  /// back one object, and a switch must not race a write.
  Future<void> _queue = Future.value();

  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _queue.then((_) => op());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Directory> _dir() => _supportDirectory();

  Future<File> _markerFile() async =>
      File(p.join((await _dir()).path, kSecretBackendMarkerName));

  Future<Directory> _appFolderDir() async =>
      Directory(p.join((await _dir()).path, kAppFolderSecretsDir));

  Future<File> _appFolderFile() async =>
      File(p.join((await _appFolderDir()).path, kAppFolderSecretsName));

  Future<SecretBackend?> _readMarker() async {
    try {
      final file = await _markerFile();
      if (!await file.exists()) return null;
      final marked = SecretBackend.fromMarker(await file.readAsString());
      if (marked == null) {
        // Not ours to guess at: the plugin is the default, and the rules
        // below never switch away from it over a store.
        _log.warning('Unreadable $kSecretBackendMarkerName; using the keyring');
        return SecretBackend.keyring;
      }
      return marked;
    } on FileSystemException catch (e) {
      _log.warning('Could not read $kSecretBackendMarkerName', e);
      return SecretBackend.keyring;
    }
  }

  /// Written before the backend it names holds anything; a throw leaves the
  /// caller on the backend it had.
  Future<void> _writeMarker(SecretBackend backend) async {
    final file = await _markerFile();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(backend.marker, flush: true);
    await tmp.rename(file.path);
  }

  Future<SecretBackend> _current() async =>
      _backend ??= await _readMarker() ?? SecretBackend.keyring;

  /// Runs [op] on the current backend; a plugin failure may switch to the
  /// host keyring and run it there instead.
  Future<T> _run<T>(
    Future<T> Function(FlutterSecureStoragePlatform keyring) onKeyring,
    Future<T> Function(Map<String, String> blob, _BlobWriter write) onBlob,
  ) => _serial(() async {
    final current = await _current();
    if (current != SecretBackend.keyring) return _onBlob(current, onBlob);
    try {
      final result = await onKeyring(_keyring);
      await _confirmKeyring();
      return result;
    } on PlatformException catch (e) {
      if (!await _switchToService(e)) rethrow;
      return _onBlob(SecretBackend.service, onBlob);
    }
  });

  bool _keyringConfirmed = false;

  /// The plugin answered: record that it holds the key, so a later failure
  /// never moves a store's key elsewhere. Best effort — a missing marker
  /// still finds the plugin first.
  Future<void> _confirmKeyring() async {
    if (_keyringConfirmed) return;
    _keyringConfirmed = true;
    try {
      if (await _readMarker() == null) {
        await _writeMarker(SecretBackend.keyring);
      }
    } catch (e) {
      _log.warning('Could not write $kSecretBackendMarkerName', e);
    }
  }

  /// Whether to leave the plugin for the host keyring, decided after the
  /// plugin threw [failure]. Every "no" leaves nothing written.
  Future<bool> _switchToService(PlatformException failure) async {
    if (!sandboxed) return false;
    if (!await _servicePermitted()) {
      _log.info('Keyring failed and the sandbox has no host keyring access');
      return false;
    }
    final storeExists = await _storeExists();
    if (storeExists) {
      // Its key is the plugin's, which can't be read now: never another.
      if (await _readMarker() == SecretBackend.keyring) return false;
      if (await _portalKeyringExists()) return false;
    }
    final Map<String, String> blob;
    try {
      blob = _decode(await _service.lookup());
    } on PlatformException catch (e) {
      _log.warning('Host keyring unreachable too', e);
      return false;
    }
    if (storeExists) {
      // Only a key that provably opens this store: the item is the
      // packaging's, and another install of it may have put its own key there.
      final key = blob[kDbEncryptionKeyName];
      if (key == null || !await _keyOpensStore(key)) {
        _log.warning('A store exists and the host keyring has no key for it');
        return false;
      }
    }
    try {
      await _writeMarker(SecretBackend.service);
    } catch (e) {
      // Unremembered, a key kept there would be looked for in the plugin
      // next time, and a new one minted over the store.
      _log.warning('Could not record the host keyring; not switching', e);
      return false;
    }
    _log.warning(
      'Keyring through the Secret portal failed (${failure.message}); '
      'using the host keyring from now on',
    );
    _backend = SecretBackend.service;
    return true;
  }

  Future<T> _onBlob<T>(
    SecretBackend backend,
    Future<T> Function(Map<String, String> blob, _BlobWriter write) onBlob,
  ) async {
    final blob = await _readBlob(backend);
    return onBlob(blob, (next) => _writeBlob(backend, next));
  }

  Future<Map<String, String>> _readBlob(SecretBackend backend) async {
    switch (backend) {
      case SecretBackend.service:
        return _decode(await _service.lookup());
      case SecretBackend.appFolder:
        final file = await _appFolderFile();
        try {
          if (!await file.exists()) return {};
          return _decode(await file.readAsString());
        } on FileSystemException catch (e) {
          throw PlatformException(code: 'StorageError', message: '$e');
        }
      case SecretBackend.keyring:
        throw StateError('the plugin keeps its own blob');
    }
  }

  Future<void> _writeBlob(
    SecretBackend backend,
    Map<String, String> blob,
  ) async {
    final text = jsonEncode(blob);
    switch (backend) {
      case SecretBackend.service:
        await _service.store(text);
      case SecretBackend.appFolder:
        try {
          await _writeOwnerOnly(await _appFolderFile(), text);
        } on FileSystemException catch (e) {
          throw PlatformException(code: 'StorageError', message: '$e');
        }
      case SecretBackend.keyring:
        throw StateError('the plugin keeps its own blob');
    }
  }

  /// In a folder only the owner can enter, made so before anything is written
  /// in it; created empty, restricted, then filled and renamed over the old
  /// one: the secrets never sit where anyone else can read them.
  Future<void> _writeOwnerOnly(File file, String text) async {
    await file.parent.create(recursive: true);
    await _restrictToOwner(file.parent.path);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString('', flush: true);
    await _restrictToOwner(tmp.path);
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(file.path);
  }

  /// Null or empty is no blob. Anything else that isn't a JSON object is an
  /// error: read as "no key", it would have a new key minted over the store.
  static Map<String, String> _decode(String? text) {
    if (text == null || text.trim().isEmpty) return {};
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw PlatformException(
        code: 'StorageError',
        message: 'The stored secrets are not readable: ${e.message}',
      );
    }
    if (decoded is! Map) {
      throw PlatformException(
        code: 'StorageError',
        message: 'The stored secrets are not a JSON object',
      );
    }
    return decoded.map((k, v) => MapEntry('$k', '$v'));
  }

  /// What the keyring screen needs. Never throws, and answers within
  /// [kSecretProbeBudget] per probe, with the answers that change nothing.
  Future<KeyringFallbackFacts> facts() async {
    var permitted = false;
    var storeExists = true;
    try {
      permitted =
          sandboxed && await _servicePermitted().timeout(kSecretProbeBudget);
    } catch (_) {}
    try {
      storeExists = await _storeExists().timeout(kSecretProbeBudget);
    } catch (_) {}
    return KeyringFallbackFacts(
      sandboxed: sandboxed,
      servicePermitted: permitted,
      storeExists: storeExists,
    );
  }

  /// The keyring screen's last resort, by consent: keep the secrets in a
  /// 0600 file in the app's data folder from now on. Refused while a store
  /// exists — its key is in a keyring this process can't read, and a new
  /// one would leave it unreadable for good.
  Future<AppFolderOutcome> useAppFolder() => _serial(() async {
    try {
      if (await _storeExists()) return AppFolderOutcome.refusedStoreExists;
      final file = await _appFolderFile();
      if (!await file.exists()) await _writeOwnerOnly(file, '{}');
      await _writeMarker(SecretBackend.appFolder);
      _backend = SecretBackend.appFolder;
      _log.warning('Keeping secrets in the app folder, by the user\'s choice');
      return AppFolderOutcome.adopted;
    } catch (e, st) {
      _log.warning('Could not keep secrets in the app folder', e, st);
      return AppFolderOutcome.failed;
    }
  });

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) => _run(
    (keyring) => keyring.read(key: key, options: options),
    (blob, _) async => blob[key],
  );

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) => _run(
    (keyring) => keyring.write(key: key, value: value, options: options),
    (blob, write) {
      // A key that may encrypt a store, this install's or another's, is
      // never replaced: the caller reads it again instead.
      final held = blob[key];
      if (key == kDbEncryptionKeyName &&
          held != null &&
          held.length == 64 &&
          held != value) {
        throw PlatformException(
          code: 'KeyExists',
          message: 'A database key is already stored; not replacing it',
        );
      }
      return write({...blob, key: value});
    },
  );

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) => _run(
    (keyring) => keyring.containsKey(key: key, options: options),
    (blob, _) async => blob.containsKey(key),
  );

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) => _run((keyring) => keyring.delete(key: key, options: options), (
    blob,
    write,
  ) async {
    if (!blob.containsKey(key)) return;
    await write({...blob}..remove(key));
  });

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      _run(
        (keyring) => keyring.readAll(options: options),
        (blob, _) async => blob,
      );

  @override
  Future<void> deleteAll({required Map<String, String> options}) => _run(
    (keyring) => keyring.deleteAll(options: options),
    (blob, write) async {
      if (blob.isNotEmpty) await write(const {});
    },
  );
}

typedef _BlobWriter = Future<void> Function(Map<String, String> blob);

/// `chmod go-rwx` (a file ends up 0600, a folder 0700), then proof of it:
/// dart:io has no chmod, and a secrets file or folder anyone else can read is
/// refused, not kept.
Future<void> restrictFileToOwner(String path) async {
  final result = await Process.run('chmod', ['go-rwx', path]);
  final mode = (await FileStat.stat(path)).mode;
  if (result.exitCode != 0 || mode & 0x3F != 0) {
    throw FileSystemException(
      'Could not make the file readable by its owner only '
      '(chmod exit ${result.exitCode}, mode ${mode.toRadixString(8)})',
      path,
    );
  }
}

/// Whether the sandbox may reach `org.freedesktop.secrets` directly: a
/// Flatpak's effective permissions say so, a Snap's
/// `password-manager-service` plug is connected. Never throws.
Future<bool> sandboxMayTalkToSecretService(LinuxPackage package) async {
  try {
    switch (package) {
      case LinuxPackage.flatpak:
        final info = File('/.flatpak-info');
        if (!await info.exists()) return false;
        return flatpakInfoGrantsSecretService(await info.readAsString());
      case LinuxPackage.snap:
        return await exitCodeWithin('snapctl', [
              'is-connected',
              'password-manager-service',
            ]) ==
            0;
      case LinuxPackage.none:
        return false;
    }
  } catch (_) {
    return false;
  }
}

/// libsecret's file backend keeps its keyring at
/// `$XDG_DATA_HOME/keyrings/default.keyring` (`secret-file-backend.c`) — in a
/// Flatpak `~/.var/app/<id>/data/keyrings`. Present means the portal held
/// a key once, and may still hold this store's. Never throws; an unreadable
/// answer reads as present.
Future<bool> portalKeyringFileExists({Map<String, String>? environment}) async {
  try {
    final env = environment ?? Platform.environment;
    final dataHome = (env['XDG_DATA_HOME'] ?? '').isNotEmpty
        ? env['XDG_DATA_HOME']!
        : p.join(env['HOME'] ?? '', '.local', 'share');
    return await File(p.join(dataHome, 'keyrings', 'default.keyring')).exists();
  } catch (_) {
    return true;
  }
}

/// Runs [executable] and returns its exit code, or null if it hasn't exited
/// within [budget] (it is then killed) or can't be started. Never throws.
Future<int?> exitCodeWithin(
  String executable,
  List<String> arguments, {
  Duration budget = kSecretProbeBudget,
}) async {
  try {
    final process = await Process.start(executable, arguments);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    try {
      return await process.exitCode.timeout(budget);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      return null;
    }
  } catch (_) {
    return null;
  }
}
