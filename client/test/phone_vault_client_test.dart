import 'package:flutter_test/flutter_test.dart';
import 'package:phone_vault_client/phone_vault_client.dart';

void main() {
  test('ServerSession parses authenticated session identity', () {
    final session = ServerSession.fromJson({
      'server_id': 'server-123',
      'version': '0.2.0',
      'device_id': 'device-456',
    });

    expect(session.serverId, 'server-123');
    expect(session.version, '0.2.0');
    expect(session.deviceId, 'device-456');
  });

  test('ServerSession rejects incomplete identity', () {
    expect(
      () => ServerSession.fromJson({
        'server_id': 'server-123',
        'version': '0.2.0',
      }),
      throwsA(isA<FormatException>()),
    );
  });

  test('ServerIdentityInfo parses public server identity', () {
    final identity = ServerIdentityInfo.fromJson({
      'server_id': 'server-789',
      'version': '0.3.0',
    });
    expect(identity.serverId, 'server-789');
    expect(identity.version, '0.3.0');
  });

  test('ServerDestination parses server-defined destination ID', () {
    final destination = ServerDestination.fromJson({
      'id': 'work',
      'name': 'Work files',
    });
    expect(destination.id, 'work');
    expect(destination.name, 'Work files');
  });

  test('ServerDestination rejects arbitrary incomplete destination data', () {
    expect(
      () => ServerDestination.fromJson({'id': '../outside', 'name': ''}),
      throwsA(isA<FormatException>()),
    );
  });
}
