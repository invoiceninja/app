import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:admin/data/services/linux_secret_storage.dart';
import 'package:admin/data/services/token_storage.dart'
    show kDbEncryptionKeyName;

/// The plugin: libsecret's Simple API, which in a sandbox goes through the
/// Secret portal.
class _FakeKeyring extends FlutterSecureStoragePlatform {
  final Map<String, String> data = {};
  bool fails = false;
  int calls = 0;

  Future<T> _op<T>(T Function() body) async {
    calls++;
    if (fails) {
      throw PlatformException(
        code: 'Libsecret error',
        message: 'secret_password_lookupv_sync: user interaction failed',
      );
    }
    return body();
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) => _op(() => data[key]);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) => _op(() => data[key] = value);

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) => _op(() => data.containsKey(key));

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) => _op(() => data.remove(key));

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      _op(() => {...data});

  @override
  Future<void> deleteAll({required Map<String, String> options}) =>
      _op(data.clear);
}

/// The host keyring through the runner's channel.
class _FakeService implements SecretServiceChannel {
  String? blob;
  bool fails = false;
  int stores = 0;

  void _check() {
    if (fails) {
      throw PlatformException(
        code: 'Libsecret error',
        message: 'The name org.freedesktop.secrets was not provided',
      );
    }
  }

  @override
  Future<String?> lookup() async {
    _check();
    return blob;
  }

  @override
  Future<void> store(String value) async {
    _check();
    stores++;
    blob = value;
  }

  @override
  Future<void> clear() async {
    _check();
    blob = null;
  }
}

void main() {
  late Directory dir;
  late _FakeKeyring keyring;
  late _FakeService service;
  late bool storeExists;
  late bool permitted;
  late bool portalKeyring;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('linux_secrets_');
    keyring = _FakeKeyring();
    service = _FakeService();
    storeExists = false;
    permitted = true;
    portalKeyring = false;
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  LinuxSecretStorage storage({bool sandboxed = true, Directory? support}) =>
      LinuxSecretStorage(
        keyring: keyring,
        service: service,
        sandboxed: sandboxed,
        supportDirectory: () async => support ?? dir,
        storeExists: () async => storeExists,
        servicePermitted: () async => permitted,
        portalKeyringExists: () async => portalKeyring,
      );

  File marker() => File(p.join(dir.path, kSecretBackendMarkerName));
  String? markerText() =>
      marker().existsSync() ? marker().readAsStringSync() : null;
  File appFolderFile() => File(p.join(dir.path, kAppFolderSecretsName));

  Matcher throwsKeyringError() => throwsA(
    isA<PlatformException>().having(
      (e) => e.message,
      'message',
      contains('user interaction failed'),
    ),
  );

  group('the plugin first', () {
    test('a working keyring is used, and remembered', () async {
      keyring.data[kDbEncryptionKeyName] = 'k' * 64;
      final s = storage();
      expect(await s.read(key: kDbEncryptionKeyName, options: {}), 'k' * 64);
      expect(s.backend, SecretBackend.keyring);
      expect(markerText(), 'keyring');
      expect(service.stores, 0);
    });

    test('a marker naming the keyring is not rewritten', () async {
      marker().writeAsStringSync('keyring');
      await storage().write(key: 'a', value: 'b', options: {});
      expect(keyring.data, {'a': 'b'});
      expect(markerText(), 'keyring');
    });
  });

  group('the host keyring fallback', () {
    test('a sandbox whose portal fails switches when no store exists, and '
        'the key is written there, not to the plugin', () async {
      keyring.fails = true;
      final s = storage();
      expect(await s.read(key: kDbEncryptionKeyName, options: {}), isNull);
      expect(s.backend, SecretBackend.service);
      expect(markerText(), 'service');
      await s.write(key: kDbEncryptionKeyName, value: 'n' * 64, options: {});
      expect(jsonDecode(service.blob!), {kDbEncryptionKeyName: 'n' * 64});
      expect(keyring.data, isEmpty);
    });

    test('a later launch goes straight to the remembered backend, even once '
        'the portal works again', () async {
      keyring.fails = true;
      await storage().write(key: 'a', value: '1', options: {});
      keyring
        ..fails = false
        ..calls = 0;
      storeExists = true;
      final next = storage();
      expect(await next.read(key: 'a', options: {}), '1');
      expect(next.backend, SecretBackend.service);
      expect(keyring.calls, 0);
    });

    test('without host keyring access nothing switches', () async {
      keyring.fails = true;
      permitted = false;
      final s = storage();
      await expectLater(
        s.read(key: kDbEncryptionKeyName, options: {}),
        throwsKeyringError(),
      );
      expect(markerText(), isNull);
      expect(service.stores, 0);
    });

    test('outside a sandbox the plugin already is the host keyring', () async {
      keyring.fails = true;
      await expectLater(
        storage(sandboxed: false).read(key: 'a', options: {}),
        throwsKeyringError(),
      );
      expect(markerText(), isNull);
    });

    test('a store whose key the portal may hold is never re-keyed', () async {
      keyring.fails = true;
      storeExists = true;
      portalKeyring = true;
      service.blob = jsonEncode({kDbEncryptionKeyName: 'x' * 64});
      await expectLater(
        storage().read(key: kDbEncryptionKeyName, options: {}),
        throwsKeyringError(),
      );
      expect(markerText(), isNull);
    });

    test('a store the plugin was recorded holding is never re-keyed', () async {
      marker().writeAsStringSync('keyring');
      keyring.fails = true;
      storeExists = true;
      service.blob = jsonEncode({kDbEncryptionKeyName: 'x' * 64});
      await expectLater(
        storage().read(key: kDbEncryptionKeyName, options: {}),
        throwsKeyringError(),
      );
      expect(markerText(), 'keyring');
    });

    test('a store with no portal keyring opens with the host keyring key '
        'it was made with', () async {
      keyring.fails = true;
      storeExists = true;
      service.blob = jsonEncode({kDbEncryptionKeyName: 'h' * 64});
      final s = storage();
      expect(await s.read(key: kDbEncryptionKeyName, options: {}), 'h' * 64);
      expect(markerText(), 'service');
    });

    test('a store with no key anywhere reachable is left for the keyring '
        'screen, never given a new key', () async {
      keyring.fails = true;
      storeExists = true;
      final s = storage();
      await expectLater(
        s.read(key: kDbEncryptionKeyName, options: {}),
        throwsKeyringError(),
      );
      await expectLater(
        s.write(key: kDbEncryptionKeyName, value: 'z' * 64, options: {}),
        throwsKeyringError(),
      );
      expect(service.stores, 0);
      expect(markerText(), isNull);
    });

    test('an unreachable host keyring leaves the portal error', () async {
      keyring.fails = true;
      service.fails = true;
      await expectLater(
        storage().read(key: 'a', options: {}),
        throwsKeyringError(),
      );
      expect(markerText(), isNull);
    });

    test('no switch it could not remember', () async {
      keyring.fails = true;
      // The marker's folder is a file: the marker can't be written.
      final blocked = File(p.join(dir.path, 'blocked'))..writeAsStringSync('');
      await expectLater(
        storage(support: Directory(blocked.path)).read(key: 'a', options: {}),
        throwsKeyringError(),
      );
      expect(service.stores, 0);
    });

    test('Try again reaches the plugin again', () async {
      keyring.fails = true;
      permitted = false;
      final s = storage();
      await expectLater(s.read(key: 'a', options: {}), throwsKeyringError());
      keyring
        ..fails = false
        ..data['a'] = '1';
      expect(await s.read(key: 'a', options: {}), '1');
      expect(s.backend, SecretBackend.keyring);
    });

    test('every operation on the blob keeps the other keys', () async {
      keyring.fails = true;
      final s = storage();
      await s.write(key: 'a', value: '1', options: {});
      await s.write(key: 'b', value: '2', options: {});
      expect(await s.containsKey(key: 'a', options: {}), isTrue);
      await s.delete(key: 'a', options: {});
      expect(await s.readAll(options: {}), {'b': '2'});
      await s.deleteAll(options: {});
      expect(await s.readAll(options: {}), isEmpty);
    });
  });

  group('the app folder, by consent', () {
    test('refused while a store exists, writing nothing', () async {
      storeExists = true;
      final s = storage();
      expect(await s.useAppFolder(), AppFolderOutcome.refusedStoreExists);
      expect(markerText(), isNull);
      expect(appFolderFile().existsSync(), isFalse);
    });

    test('adopted with no store: an owner-only file, remembered, and neither '
        'keyring touched', () async {
      keyring.fails = true;
      final s = storage();
      expect(await s.useAppFolder(), AppFolderOutcome.adopted);
      expect(markerText(), 'app_folder');
      await s.write(key: kDbEncryptionKeyName, value: 'f' * 64, options: {});
      final file = appFolderFile();
      expect(jsonDecode(file.readAsStringSync()), {
        kDbEncryptionKeyName: 'f' * 64,
      });
      expect(file.statSync().mode & 0x1FF, 0x180); // 0600
      expect(keyring.calls, 0);
      expect(service.stores, 0);

      final next = storage();
      expect(await next.read(key: kDbEncryptionKeyName, options: {}), 'f' * 64);
      expect(next.backend, SecretBackend.appFolder);
      expect(keyring.calls, 0);
    });

    test('a file that cannot be made owner-only is refused', () async {
      final s = LinuxSecretStorage(
        keyring: keyring,
        service: service,
        sandboxed: true,
        supportDirectory: () async => dir,
        storeExists: () async => false,
        servicePermitted: () async => false,
        portalKeyringExists: () async => false,
        restrictToOwner: (path) async =>
            throw FileSystemException('chmod failed', path),
      );
      expect(await s.useAppFolder(), AppFolderOutcome.failed);
      expect(markerText(), isNull);
    });
  });

  group('flatpakInfoGrantsSecretService', () {
    test('a talk or own grant on the name, or the whole bus', () {
      expect(
        flatpakInfoGrantsSecretService('''
[Application]
name=com.invoiceninja.InvoiceNinja

[Session Bus Policy]
org.freedesktop.secrets=talk
'''),
        isTrue,
      );
      expect(
        flatpakInfoGrantsSecretService(
          '[Session Bus Policy]\norg.freedesktop.*=own\n',
        ),
        isTrue,
      );
      expect(
        flatpakInfoGrantsSecretService(
          '[Context]\nsockets=wayland;session-bus;\n',
        ),
        isTrue,
      );
    });

    test('nothing, a revoked grant, or another name', () {
      expect(
        flatpakInfoGrantsSecretService('''
[Context]
sockets=wayland;fallback-x11;

[Session Bus Policy]
org.freedesktop.secrets=none
org.kde.StatusNotifierWatcher=talk
'''),
        isFalse,
      );
      expect(
        flatpakInfoGrantsSecretService(
          '[System Bus Policy]\norg.freedesktop.secrets=talk\n',
        ),
        isFalse,
      );
    });
  });

  test('the portal keyring is looked for where libsecret keeps it', () async {
    final data = Directory(p.join(dir.path, 'data'));
    expect(
      await portalKeyringFileExists(environment: {'XDG_DATA_HOME': data.path}),
      isFalse,
    );
    File(p.join(data.path, 'keyrings', 'default.keyring'))
      ..createSync(recursive: true)
      ..writeAsStringSync('');
    expect(
      await portalKeyringFileExists(environment: {'XDG_DATA_HOME': data.path}),
      isTrue,
    );
  });

  test('the runner keeps its own item, never the plugin\'s, in the same '
      'namespace', () {
    // The plugin's source, wherever pub put it.
    final config =
        jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
            as Map<String, dynamic>;
    final entry = (config['packages'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['name'] == 'flutter_secure_storage_linux');
    final rootUri = Uri.parse(entry['rootUri'] as String);
    final pluginRoot = rootUri.hasScheme
        ? rootUri.toFilePath()
        : p.normalize(p.join('.dart_tool', rootUri.path));
    final plugin = File(
      p.join(pluginRoot, 'linux', 'flutter_secure_storage_linux_plugin.cc'),
    ).readAsStringSync();
    final runner = File('linux/runner/secret_service.cc').readAsStringSync();
    // The plugin's item: an AppImage on the same machine keeps its own
    // store's key there, so the sandbox fallback must never touch it.
    for (final format in ['"%s/FlutterSecureStorage"', '"%s.secureStorage"']) {
      expect(plugin, contains(format));
      expect(runner, isNot(contains(format)));
    }
    expect(runner, contains('"%s/SecretService"'));
    expect(runner, contains('"%s.secretService"'));
    expect(plugin, contains('addAttribute("account"'));
    expect(runner, contains('"account"'));
    // Keyed by the namespace the plugin is built with, never the app ID.
    final cmake = File('linux/runner/CMakeLists.txt').readAsStringSync();
    expect(
      cmake,
      contains('-DKEYRING_APPLICATION_ID="\${KEYRING_APPLICATION_ID}"'),
    );
  });
}
