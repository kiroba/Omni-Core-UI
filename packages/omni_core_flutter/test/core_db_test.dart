import 'package:flutter_test/flutter_test.dart';
import 'package:omni_core_flutter/src/core_db.dart' show resyncAfterEmptyAppendBug;

void main() {
  // Moved from hub_client_body_test.dart in the omni_core / omni_core_flutter split.
  test('schema v3 migration re-sends every local event once', () {
    expect(resyncAfterEmptyAppendBug, 'UPDATE events SET synced = 0, hub_event_id = NULL');
  });
}
