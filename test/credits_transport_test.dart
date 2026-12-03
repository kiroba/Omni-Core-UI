// HubCreditsClient talks only to CreditsTransport, so a new route is a new
// transport. These tests drive the client through a fake one.
import 'package:omni_core_ui/omni_core_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTransport extends CreditsTransport {
  final List<String> calls = [];
  final List<CreditsResult<Map<String, dynamic>>> replies;
  FakeTransport(this.replies);

  @override
  Future<CreditsResult<Map<String, dynamic>>> request(String method, String path,
      {Map<String, String>? query, Map<String, dynamic>? body}) async {
    calls.add('$method $path ${query ?? ''}');
    return replies.removeAt(0);
  }
}

const pub = '03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8';

void main() {
  test('history clamps the limit before it reaches the transport', () async {
    final t = FakeTransport([CreditsResult(CreditsState.unreachable, message: 'x')]);
    await HubCreditsClient.withTransport(t).history(pub, limit: 999);
    expect(t.calls.single, contains('limit: 200'));
  });

  test('send retries once on unreachable, then stops', () async {
    final t = FakeTransport([
      CreditsResult(CreditsState.unreachable, message: 'down'),
      CreditsResult(CreditsState.unreachable, message: 'down'),
    ]);
    final r = await HubCreditsClient.withTransport(t).send({'type': 'x'});
    expect(r.state, CreditsState.unreachable);
    expect(t.calls.length, 2);
  });

  test('send does not retry a rejected transfer', () async {
    final t = FakeTransport([CreditsResult(CreditsState.rejected, statusCode: 409, message: 'overdraft')]);
    final r = await HubCreditsClient.withTransport(t).send({'type': 'x'});
    expect(r.state, CreditsState.rejected);
    expect(t.calls.length, 1);
  });

  test('the default constructor uses HTTP to the configured hub', () {
    final c = HubCreditsClient(const OmniHubClient(ipcPort: 5123));
    expect(c.transport, isA<HubHttpCreditsTransport>());
    expect((c.transport as HubHttpCreditsTransport).hub.ipcPort, 5123);
  });
}
