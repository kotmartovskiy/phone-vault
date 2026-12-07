import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

  testWidgets('clipboard items appear in incoming list', (tester) async {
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
}
