// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'help_bundles_dao.dart';

// ignore_for_file: type=lint
mixin _$HelpBundlesDaoMixin on DatabaseAccessor<AppDatabase> {
  $HelpBundlesTable get helpBundles => attachedDatabase.helpBundles;
  HelpBundlesDaoManager get managers => HelpBundlesDaoManager(this);
}

class HelpBundlesDaoManager {
  final _$HelpBundlesDaoMixin _db;
  HelpBundlesDaoManager(this._db);
  $$HelpBundlesTableTableManager get helpBundles =>
      $$HelpBundlesTableTableManager(_db.attachedDatabase, _db.helpBundles);
}
