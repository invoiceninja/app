import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:logging/logging.dart';

final _log = Logger('StatusNotifier');

/// An icon for the system tray: [size] pixels square, each four bytes, alpha
/// first.
class TrayPixmap {
  const TrayPixmap(this.size, this.argb);

  final int size;
  final List<int> argb;
}

/// When the tray is told of a new icon: once it has read the last one, or
/// after [patience] if it never does. An animated icon changes twelve times a
/// second, and a panel slow to read them would fall further behind with each;
/// whatever it reads is the newest.
class IconThrottle {
  IconThrottle({
    required this.announce,
    this.patience = const Duration(seconds: 1),
  });

  /// Sends `NewIcon`.
  final Future<void> Function() announce;
  final Duration patience;

  bool _unread = false;
  bool _owed = false;
  Timer? _waiting;

  /// The icon has changed.
  Future<void> changed() async {
    if (_unread) {
      _owed = true;
      return;
    }
    await _announce();
  }

  /// The tray has read the icon, as it is now.
  void read() {
    _unread = false;
    _owed = false;
    _waiting?.cancel();
    _waiting = null;
  }

  Future<void> _announce() async {
    _unread = true;
    _owed = false;
    _waiting?.cancel();
    _waiting = Timer(patience, () {
      _waiting = null;
      _unread = false;
      // Never read, or missed: it is told again.
      if (_owed) unawaited(_announce());
    });
    await announce();
  }

  void dispose() {
    _waiting?.cancel();
    _waiting = null;
  }
}

/// An icon in a Linux desktop's system tray, and its menu
/// (docs/menu-bar-timer.md): `org.kde.StatusNotifierItem` and
/// `com.canonical.dbusmenu`, which KDE has, Ubuntu's GNOME has, and others have
/// as an extension. Where there is none, [isShown] stays false.
///
/// A menu's rows are maps of `title`, `time`, `checked`, `separator`, `key` and
/// `rows` (a submenu); one with neither `key` nor `rows` can't be chosen.
class StatusNotifier {
  StatusNotifier({
    required this.menu,
    required this.onChosen,
    required this.onActivated,
    required this.onShown,
    this.onOpened,
    DBusClient Function()? connect,
  }) : _connect = connect ?? DBusClient.session;

  /// The menu's rows as they are now.
  final Future<List<Map<String, Object?>>> Function() menu;

  /// With a row's key, or blank for a menu closed.
  final void Function(String key) onChosen;

  /// The icon itself was clicked, on a desktop where that isn't the menu.
  final void Function() onActivated;

  /// [isShown] changed.
  final void Function() onShown;

  /// The menu opened.
  final void Function()? onOpened;

  final DBusClient Function() _connect;

  static const _watcher = 'org.kde.StatusNotifierWatcher';

  DBusClient? _client;
  _ItemObject? _item;
  _MenuObject? _menu;
  StreamSubscription<DBusNameOwnerChangedEvent>? _watching;
  bool _closed = false;

  /// Whether a tray has taken it.
  bool get isShown => _isShown;
  bool _isShown = false;

  /// Puts it in the tray, now and whenever there is one.
  Future<void> open() async {
    final client = _client = _connect();
    final menuObject = _menu = _MenuObject(this);
    final item = _item = _ItemObject(menuObject.path, onActivated);
    item.icons = IconThrottle(
      announce: () => item.emitSignal(_ItemObject._interface, 'NewIcon'),
    );
    await client.registerObject(item);
    await client.registerObject(menuObject);
    _watching = client.nameOwnerChanged.listen((event) {
      if (event.name != _watcher) return;
      if (event.newOwner == null) {
        _setShown(false);
      } else {
        unawaited(_register());
      }
    });
    if (await client.nameHasOwner(_watcher)) await _register();
  }

  Future<void> _register() async {
    try {
      // By its path, which the tray puts with the name of whoever is asking:
      // a name of its own is more than a sandbox allows.
      await _client?.callMethod(
        destination: _watcher,
        path: DBusObjectPath('/StatusNotifierWatcher'),
        interface: _watcher,
        name: 'RegisterStatusNotifierItem',
        values: [DBusString(_ItemObject.itemPath)],
        replySignature: DBusSignature(''),
      );
      _setShown(true);
    } catch (e) {
      _log.info('no system tray: $e');
      _setShown(false);
    }
  }

  void _setShown(bool value) {
    if (_closed || value == _isShown) return;
    _isShown = value;
    onShown();
  }

  /// [label] is shown beside it where the desktop does that, and [tip] when it
  /// is hovered over.
  Future<void> update({
    required List<TrayPixmap> icon,
    required String tip,
    required String label,
    required bool rtl,
  }) async {
    _menu?.rtl = rtl;
    await _item?.update(icon: icon, tip: tip, label: label);
  }

  /// [menu] would now be different.
  Future<void> menuChanged() async => _menu?.changed();

  /// Takes it away, by leaving the bus.
  Future<void> close() async {
    _closed = true;
    _isShown = false;
    _menu?.dispose();
    _item?.icons?.dispose();
    await _watching?.cancel();
    await _client?.close();
    _client = null;
    _item = null;
    _menu = null;
  }
}

class _ItemObject extends DBusObject {
  _ItemObject(this.menuPath, this.onActivated)
    : super(DBusObjectPath(itemPath));

  /// Ayatana's, the only one a snap may use.
  static const itemPath = '/org/ayatana/NotificationItem/invoiceninja';
  static const _interface = 'org.kde.StatusNotifierItem';

  final DBusObjectPath menuPath;
  final void Function() onActivated;
  IconThrottle? icons;

  List<TrayPixmap> _icon = const [];
  String _tip = '';
  String _label = '';

  /// Widest first, for a tray that keeps room for it.
  static const _labelGuide = '00:00:00';

  Future<void> update({
    required List<TrayPixmap> icon,
    required String tip,
    required String label,
  }) async {
    final newIcon = !identical(icon, _icon);
    final newTip = tip != _tip;
    final newLabel = label != _label;
    _icon = icon;
    _tip = tip;
    _label = label;
    if (newIcon) await icons?.changed();
    if (newTip) {
      await emitSignal(_interface, 'NewToolTip');
      await emitSignal(_interface, 'NewTitle');
    }
    if (newLabel) {
      await emitSignal(_interface, 'XAyatanaNewLabel', [
        DBusString(label),
        const DBusString(_labelGuide),
      ]);
    }
  }

  DBusValue _pixmaps(List<TrayPixmap> pixmaps) =>
      DBusArray(DBusSignature('(iiay)'), [
        for (final p in pixmaps)
          DBusStruct([
            DBusInt32(p.size),
            DBusInt32(p.size),
            DBusArray.byte(p.argb),
          ]),
      ]);

  Map<String, DBusValue> get _properties => {
    'Category': const DBusString('ApplicationStatus'),
    'Id': const DBusString('invoiceninja'),
    'Title': DBusString(_tip),
    'Status': const DBusString('Active'),
    'WindowId': const DBusInt32(0),
    'IconName': const DBusString(''),
    'IconThemePath': const DBusString(''),
    'IconPixmap': _pixmaps(_icon),
    'OverlayIconName': const DBusString(''),
    'OverlayIconPixmap': _pixmaps(const []),
    'AttentionIconName': const DBusString(''),
    'AttentionIconPixmap': _pixmaps(const []),
    'AttentionMovieName': const DBusString(''),
    'ToolTip': DBusStruct([
      const DBusString(''),
      _pixmaps(const []),
      DBusString(_tip),
      const DBusString(''),
    ]),
    'ItemIsMenu': const DBusBoolean(true),
    'Menu': menuPath,
    'XAyatanaLabel': DBusString(_label),
    'XAyatanaLabelGuide': const DBusString(_labelGuide),
  };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final value = interface == _interface ? _properties[name] : null;
    if (name == 'IconPixmap' && value != null) icons?.read();
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface == _interface) icons?.read();
    return DBusGetAllPropertiesResponse(
      interface == _interface ? _properties : const {},
    );
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != null && call.interface != _interface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'Activate':
        onActivated();
      case 'SecondaryActivate':
      case 'ContextMenu':
      case 'Scroll':
        break;
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }
}

/// A row as the desktop knows it.
class _Row {
  _Row(this.id, this.properties, this.key, this.children);

  final int id;
  final Map<String, DBusValue> properties;
  final String key;
  final List<_Row> children;

  /// With [other]'s wording, if that is all that differs.
  bool isLike(_Row other) =>
      key == other.key &&
      properties['type'] == other.properties['type'] &&
      children.length == other.children.length &&
      children.indexed.every((c) => c.$2.isLike(other.children[c.$1]));

  /// [other], known by this one's ids.
  _Row renewed(_Row other) => _Row(id, other.properties, key, [
    for (final (i, child) in children.indexed) child.renewed(other.children[i]),
  ]);

  DBusStruct layout(int depth, List<String> names) => DBusStruct([
    DBusInt32(id),
    DBusDict.stringVariant(_named(names)),
    DBusArray.variant([
      if (depth != 0)
        for (final child in children) child.layout(depth - 1, names),
    ]),
  ]);

  Map<String, DBusValue> _named(List<String> names) => names.isEmpty
      ? properties
      : {
          for (final e in properties.entries)
            if (names.contains(e.key)) e.key: e.value,
        };

  DBusStruct group(List<String> names) =>
      DBusStruct([DBusInt32(id), DBusDict.stringVariant(_named(names))]);

  Iterable<_Row> get all sync* {
    yield this;
    for (final child in children) {
      yield* child.all;
    }
  }
}

class _MenuObject extends DBusObject {
  _MenuObject(this.owner)
    : super(DBusObjectPath('${_ItemObject.itemPath}/Menu'));

  static const _interface = 'com.canonical.dbusmenu';

  final StatusNotifier owner;
  bool rtl = false;

  int _revision = 0;
  _Row _root = _Row(0, _rootProperties, '', const []);
  bool _built = false;

  /// When the menu was opened, until it is closed. Desktops show a new layout
  /// in an open menu, so its rows would move under the pointer.
  DateTime? _opened;
  Timer? _late;

  /// For a desktop that says it opened and not that it closed.
  static const _longestOpen = Duration(seconds: 30);

  /// A row that changes gets another, and no id is used twice: the menu on
  /// screen can be older than this one, and a click on it must be of the row
  /// that was there.
  int _nextId = 1;
  final Map<int, String> _keys = {};

  /// Enough for several menus, and no more.
  static const _keysKept = 400;

  static const _rootProperties = <String, DBusValue>{
    'children-display': DBusString('submenu'),
  };

  Future<void> changed() => _build(hold: true);

  void dispose() => _late?.cancel();

  /// Whether the rows are different ones. With [hold], not while it is open.
  Future<bool> _build({bool hold = false}) async {
    final rows = await owner.menu();
    final first = !_built;
    var next = _Row(0, _rootProperties, '', [for (final r in rows) _row(r)]);
    if (!first && _root.isLike(next)) {
      next = _root.renewed(next);
      final reworded = [
        for (final (old, row) in _pairs(_root, next))
          if (!_same(old.properties, row.properties)) row.group(const []),
      ];
      _root = next;
      if (reworded.isNotEmpty) {
        await emitSignal(_interface, 'ItemsPropertiesUpdated', [
          DBusArray(DBusSignature('(ia{sv})'), reworded),
          DBusArray(DBusSignature('(ias)')),
        ]);
      }
      return false;
    }
    if (hold && _isOpen) {
      _late ??= Timer(_longestOpen, () {
        _late = null;
        _opened = null;
        unawaited(changed());
      });
      return false;
    }
    _built = true;
    _revision++;
    _root = next;
    for (final row in next.all) {
      if (row.key.isNotEmpty) _keys[row.id] = row.key;
    }
    while (_keys.length > _keysKept) {
      _keys.remove(_keys.keys.first);
    }
    await emitSignal(_interface, 'LayoutUpdated', [
      DBusUint32(_revision),
      const DBusInt32(0),
    ]);
    return true;
  }

  bool get _isOpen {
    final opened = _opened;
    return opened != null && DateTime.now().difference(opened) < _longestOpen;
  }

  static Iterable<(_Row, _Row)> _pairs(_Row a, _Row b) sync* {
    yield (a, b);
    for (final (i, child) in a.children.indexed) {
      yield* _pairs(child, b.children[i]);
    }
  }

  static bool _same(Map<String, DBusValue> a, Map<String, DBusValue> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  _Row _row(Map<String, Object?> row) {
    final id = _nextId++;
    if (row['separator'] == true) {
      return _Row(id, const {'type': DBusString('separator')}, '', const []);
    }
    final key = row['key'] as String? ?? '';
    final children = row['rows'] as List?;
    final time = row['time'] as String? ?? '';
    final title = row['title'] as String? ?? '';
    return _Row(
      id,
      {
        // An underscore is for the letter after it. There is no column for a
        // time, so it follows the name.
        'label': DBusString(
          (time.isEmpty ? title : '$title: $time').replaceAll('_', '__'),
        ),
        'enabled': DBusBoolean(key.isNotEmpty || children != null),
        if (row['checkable'] == true) ...{
          'toggle-type': const DBusString('checkmark'),
          'toggle-state': DBusInt32(row['checked'] == true ? 1 : 0),
        },
        if (children != null) 'children-display': const DBusString('submenu'),
      },
      key,
      [
        for (final child in children ?? const [])
          _row((child as Map).cast<String, Object?>()),
      ],
    );
  }

  Map<String, DBusValue> get _properties => {
    'Version': const DBusUint32(3),
    'TextDirection': DBusString(rtl ? 'rtl' : 'ltr'),
    'Status': const DBusString('normal'),
    'IconThemePath': DBusArray.string(const []),
  };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final value = interface == _interface ? _properties[name] : null;
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(
        interface == _interface ? _properties : const {},
      );

  _Row? _find(int id) {
    for (final row in _root.all) {
      if (row.id == id) return row;
    }
    return null;
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != null && call.interface != _interface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final values = call.values;
    switch ((call.name, call.signature.value)) {
      case ('GetLayout', 'iias'):
        if (!_built) await _build();
        final row = _find(values[0].asInt32());
        if (row == null) return DBusMethodErrorResponse.invalidArgs();
        return DBusMethodSuccessResponse([
          DBusUint32(_revision),
          row.layout(values[1].asInt32(), values[2].asStringArray().toList()),
        ]);
      case ('GetGroupProperties', 'aias'):
        final ids = values[0].asInt32Array().toSet();
        final names = values[1].asStringArray().toList();
        return DBusMethodSuccessResponse([
          DBusArray(DBusSignature('(ia{sv})'), [
            for (final row in _root.all)
              if (ids.isEmpty || ids.contains(row.id)) row.group(names),
          ]),
        ]);
      case ('GetProperty', 'is'):
        final value = _find(
          values[0].asInt32(),
        )?.properties[values[1].asString()];
        if (value == null) return DBusMethodErrorResponse.invalidArgs();
        return DBusMethodSuccessResponse([DBusVariant(value)]);
      case ('Event', 'isvu'):
        _event(values[0].asInt32(), values[1].asString());
        return DBusMethodSuccessResponse();
      case ('EventGroup', 'a(isvu)'):
        for (final event in values[0].asArray()) {
          final [id, name, ...] = event.asStruct();
          _event(id.asInt32(), name.asString());
        }
        return DBusMethodSuccessResponse([DBusArray.int32(const [])]);
      case ('AboutToShow', 'i'):
        return DBusMethodSuccessResponse([
          DBusBoolean(await _aboutToShow(values[0].asInt32())),
        ]);
      case ('AboutToShowGroup', 'ai'):
        return DBusMethodSuccessResponse([
          DBusArray.int32([
            for (final id in values[0].asInt32Array())
              if (await _aboutToShow(id)) id,
          ]),
          DBusArray.int32(const []),
        ]);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Future<bool> _aboutToShow(int id) async => id == 0 && await _build();

  void _event(int id, String name) {
    if (name == 'clicked') {
      final key = _keys[id];
      if (key != null) owner.onChosen(key);
    } else if (id == 0 && name == 'opened') {
      _opened = DateTime.now();
      owner.onOpened?.call();
    } else if (id == 0 && name == 'closed') {
      _opened = null;
      _late?.cancel();
      _late = null;
      unawaited(changed());
      owner.onChosen('');
    }
  }
}
