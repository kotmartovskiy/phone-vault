import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phone_vault_client/main.dart';

const shareChannel = MethodChannel('phone_vault/share_intake');

void main() {
  testWidgets('Phone Vault home renders safety notice', (tester) async {
    await tester.pumpWidget(const PhoneVaultApp());
    await tester.pumpAndSettle();
    expect(find.textContaining('Safety:'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Pair new server'), findsOneWidget);
    expect(find.text('Add clipboard contents'), findsOneWidget);
  });

  testWidgets('multi-computer batch selector lists trusted servers',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'phone_vault.trusted_servers.v1': '''
        [
          {"server_id":"server-eng","endpoint":"http://192.168.3.236:8766",
           "display_name":"ENG","device_id":"device-eng",
           "trusted_at":"2026-12-08T00:00:00Z"},
          {"server_id":"server-lenovo","endpoint":"http://192.168.3.10:8766",
           "display_name":"Lenovo","device_id":"device-lenovo",
           "trusted_at":"2026-12-08T00:00:00Z"}
        ]
      ''',
    });
    const secureChannel = MethodChannel('phone_vault/secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method == 'takePendingItems') return <dynamic>[];
      return null;
    });

    await tester.pumpWidget(const PhoneVaultApp());
    await tester.pumpAndSettle();
    expect(
        find.text('Send incoming items to multiple computers'), findsOneWidget);
    await tester.tap(find.text('Send incoming items to multiple computers'));
    await tester.pumpAndSettle();
    expect(find.text('ENG'), findsNWidgets(2));
    expect(find.text('Lenovo'), findsOneWidget);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('clipboard items appear in incoming list', (tester) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method == 'takePendingItems') return <dynamic>[];
      if (call.method == 'readClipboard') {
        return <dynamic>[
          {
            'path': '/tmp/phone-vault-test.txt',
            'name': 'clipboard.txt',
            'mimeType': 'text/plain',
            'size': 12,
          }
        ];
      }
      return null;
    });

    await tester.pumpWidget(const PhoneVaultApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add clipboard contents'));
    await tester.pumpAndSettle();

    expect(find.text('Incoming items (1)'), findsOneWidget);
    expect(find.text('clipboard.txt'), findsOneWidget);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
  });

  testWidgets('staged incoming files are restored from the durable manifest',
      (tester) async {
    final directory = Directory.systemTemp.createTempSync('phone-vault-');
    final staged = File('${directory.path}/recover-me.txt');
    staged.writeAsStringSync('recover after process restart');
    final missingPath = '${directory.path}/already-removed.txt';
    SharedPreferences.setMockInitialValues({
      'phone_vault.incoming.v1': jsonEncode([
        {
          'path': staged.path,
          'name': 'recover-me.txt',
          'mimeType': 'text/plain',
          'size': 1,
        },
        {
          'path': missingPath,
          'name': 'missing.txt',
          'mimeType': 'text/plain',
          'size': 10,
        },
      ]),
    });
    const secureChannel = MethodChannel('phone_vault/secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method == 'takePendingItems') return <dynamic>[];
      return null;
    });

    await tester.pumpWidget(const PhoneVaultApp());
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(find.text('Incoming items (1)'), findsOneWidget);
    expect(find.text('recover-me.txt'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('phone_vault.incoming.v1')!)
        as List<dynamic>;
    expect(saved, hasLength(1));
    expect((saved.single as Map<String, dynamic>)['path'], staged.path);

    await tester.pumpWidget(const SizedBox.shrink());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
    directory.deleteSync(recursive: true);
  });
}
