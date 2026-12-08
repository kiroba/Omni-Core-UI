// Proves the migrated UI surface still builds and behaves under
// package:material_ui (Nov 30 cycle, split-package migration slice 1).
// Covers the two Material-coupled files: human_badges.dart (badge widgets)
// and omni_ota_engine.dart (the OTA prompt path). Runs on the host
// platform, where the OTA flow takes its non-Android branch.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omni_core_flutter/omni_core_flutter.dart';

void main() {
  testWidgets('badges build under material_ui', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MeshStatusBadge(online: true, peers: 1),
              MeshStatusBadge(online: false, peers: 0),
              HumanVerifiedBadge(verified: true),
              HumanVerifiedBadge(verified: false),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Mesh online · 1 connected'), findsOneWidget);
    expect(find.text('Offline mode'), findsOneWidget);
    expect(find.text('HUMAN'), findsOneWidget);
    expect(find.text('Unverified'), findsOneWidget);
  });

  testWidgets('OTA prompt on non-Android shows the Android-only note',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => OmniOta.checkAndPrompt(context),
              child: const Text('Check'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Check'));
    await tester.pump();
    expect(
      find.text(
        'In-app updates are Android-only. Get the new build from GitHub Releases.',
      ),
      findsOneWidget,
    );
  });
}
