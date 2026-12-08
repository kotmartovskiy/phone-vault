import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

  test('batch ID scopes the stored-file check', () async {
    const batchId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final mock = MockClient((request) async {
      expect(request.url.queryParameters['batch_id'], batchId);
      expect(request.url.queryParameters['destination_id'], 'archive');
      return http.Response(jsonEncode({'exists': true}), 200);
    });
    final client = PhoneVaultClient('http://localhost:8766',
        client: mock, token: 'test-token', deviceId: 'test-device');
    expect(
      await client.hasStoredFile(
        sha256:
            '0000000000000000000000000000000000000000000000000000000000000000',
        size: 12,
        destinationId: 'archive',
        batchId: batchId,
      ),
      isTrue,
    );
    mock.close();
  });

  test('batch ID is sent with resumable upload creation', () async {
    const batchId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final mock = MockClient((request) async {
      expect(request.url.path, endsWith('/api/v1/uploads/resume'));
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['batch_id'], batchId);
      expect(body['destination_id'], 'work');
      return http.Response(
          jsonEncode({
            'upload_id': 'upload-1',
            'chunk_size': 4194304,
            'received_bytes': 0,
            'size': 7,
            'status': 'uploading',
          }),
          200);
    });
    final client = PhoneVaultClient('http://localhost:8766',
        client: mock, token: 'test-token', deviceId: 'test-device');
    final upload = await client.resumeOrCreateUpload(
      deviceId: 'test-device',
      filename: 'report.txt',
      size: 7,
      sha256:
          '1111111111111111111111111111111111111111111111111111111111111111',
      destinationId: 'work',
      batchId: batchId,
    );
    expect(upload.uploadId, 'upload-1');
    mock.close();
  });

  test('ServerDestination rejects arbitrary incomplete destination data', () {
    expect(
      () => ServerDestination.fromJson({'id': '../outside', 'name': ''}),
      throwsA(isA<FormatException>()),
    );
  });
}
