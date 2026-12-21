// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'activity_records_dao.dart';

// ignore_for_file: type=lint
mixin _$ActivityRecordsDaoMixin on DatabaseAccessor<AppDatabase> {
  $ActivityRecordsTable get activityRecords => attachedDatabase.activityRecords;
  $ActivityReviewsTable get activityReviews => attachedDatabase.activityReviews;
  ActivityRecordsDaoManager get managers => ActivityRecordsDaoManager(this);
}

class ActivityRecordsDaoManager {
  final _$ActivityRecordsDaoMixin _db;
  ActivityRecordsDaoManager(this._db);
  $$ActivityRecordsTableTableManager get activityRecords =>
      $$ActivityRecordsTableTableManager(
        _db.attachedDatabase,
        _db.activityRecords,
      );
  $$ActivityReviewsTableTableManager get activityReviews =>
      $$ActivityReviewsTableTableManager(
        _db.attachedDatabase,
        _db.activityReviews,
      );
}
