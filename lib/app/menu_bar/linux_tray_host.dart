import 'package:admin/app/menu_bar/tray_host.dart';

/// The web has no tray. `linux_tray_host_io.dart` is the real one.
TrayHost linuxTrayHost() => throw UnsupportedError('no system tray');
