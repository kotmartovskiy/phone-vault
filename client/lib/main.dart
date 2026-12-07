import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'phone_vault_client.dart';
import 'file_explorer.dart';
import 'native_file_index.dart';
import 'trusted_server_registry.dart';

void main() => runApp(const PhoneVaultApp());

class _IncomingFile {
  final String path;
  final String name;
  final String mimeType;
  final int size;

  const _IncomingFile({
    required this.path,
    required this.name,
    required this.mimeType,
    required this.size,
  });

  factory _IncomingFile.fromMap(Map<dynamic, dynamic> value) => _IncomingFile(
        path: value['path'] as String,
        name: value['name'] as String,
        mimeType: value['mimeType'] as String? ?? 'application/octet-stream',
        size: (value['size'] as num?)?.toInt() ?? 0,
      );
}

class PhoneVaultApp extends StatelessWidget {
  const PhoneVaultApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
      title: 'Phone Vault',
      theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
          useMaterial3: true),
      home: const VaultHome());
}

class VaultHome extends StatefulWidget {
  const VaultHome({super.key});
  @override
  State<VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends State<VaultHome> {
  final _server = TextEditingController(text: 'http://192.168.3.236:8766');
  final _name = TextEditingController(text: 'My Phone');
  PhoneVaultClient? _client;
  String? _deviceId, _token, _fileName;
  String _status = 'Not connected';
  double? _progress;
  bool _busy = false;
  bool _cancelRequested = false;
  SharedPreferences? _prefs;
  static const _secure = MethodChannel('phone_vault/secure_storage');
  static const _share = MethodChannel('phone_vault/share_intake');
  final List<_IncomingFile> _incoming = [];

  @override
  void initState() {
    super.initState();
    _share.setMethodCallHandler((call) async {
      if (call.method == 'incomingItems') _addIncomingItems(call.arguments);
    });
    _loadSaved();
  }

  void _addIncomingItems(dynamic payload) {
    if (payload is! List) return;
    final items = <_IncomingFile>[];
    for (final raw in payload) {
      if (raw is Map) {
        try { items.add(_IncomingFile.fromMap(raw)); } catch (_) {}
      }
    }
    if (items.isEmpty || !mounted) return;
    setState(() {
      for (final item in items) {
        if (!_incoming.any((existing) => existing.path == item.path)) _incoming.add(item);
      }
    });
  }

  Future<void> _loadPendingShares() async {
    try {
      final items = await _share.invokeMethod<List<dynamic>>('takePendingItems');
      _addIncomingItems(items);
    } on PlatformException {
      // The share bridge is Android-only.
    } on MissingPluginException {
      // Other Flutter targets remain usable.
    }
  }

  Future<void> _pasteClipboard() async {
    try {
      final items = await _share.invokeMethod<List<dynamic>>('readClipboard');
      _addIncomingItems(items);
      if (items != null && items.isNotEmpty) {
        setState(() => _status = 'Clipboard content added to incoming files');
        return;
      }
    } on PlatformException catch (error) {
      setState(() => _status = 'Clipboard error: ${error.message}');
      return;
    } on MissingPluginException {
      // Fall back to Flutter's text clipboard API.
    }

    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      setState(() => _status = 'Clipboard does not contain text or a supported file');
      return;
    }
    final file = File(
        '${Directory.systemTemp.path}/phone-vault-clipboard-${DateTime.now().microsecondsSinceEpoch}.txt');
    await file.writeAsString(text, flush: true);
    _addIncomingItems([
      {'path': file.path, 'name': 'clipboard.txt', 'mimeType': 'text/plain', 'size': await file.length()}
    ]);
    setState(() => _status = 'Clipboard text added');
  }

  Future<void> _uploadIncoming() async {
    final client = _client;
    final deviceId = _deviceId;
    if (client == null || deviceId == null) {
      setState(() => _status = 'Connect and pair with a server first');
      return;
    }
    if (_incoming.isEmpty) return;
    final batch = List<_IncomingFile>.from(_incoming);
    _cancelRequested = false;
    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Uploading ${batch.length} incoming item(s)...';
    });
    var completed = 0;
    try {
      for (final item in batch) {
        if (_cancelRequested) break;
        final file = File(item.path);
        if (!await file.exists()) {
          setState(() => _status = 'Missing staged file: ${item.name}');
          continue;
        }
        final digest = await _sha256(file);
        if (_cancelRequested) break;
        if (!await client.hasStoredFile(sha256: digest, size: await file.length())) {
          await client.uploadFile(
            deviceId: deviceId,
            file: file,
            sha256: digest,
            mimeType: item.mimeType,
            onProgress: (sent, total) {
              if (mounted) setState(() => _progress = total == 0 ? 1 : sent / total);
            },
            isCancelled: () => _cancelRequested,
          );
          if (_cancelRequested) break;
        }
        await file.delete();
        if (mounted) {
          setState(() {
            _incoming.removeWhere((entry) => entry.path == item.path);
            _status = 'Received: ${item.name}';
          });
        }
        completed++;
      }
      if (!_cancelRequested && mounted) {
        setState(() {
          _progress = 1;
          _status = 'Uploaded $completed of ${batch.length} incoming item(s)';
        });
      } else if (mounted) {
        setState(() => _status = 'Upload interrupted; remaining items are retained');
      }
    } catch (error) {
      if (mounted) setState(() => _status = 'Incoming upload error: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadSaved() async {
    final p = await SharedPreferences.getInstance();
    _prefs = p;
    final savedServer = p.getString('server');
    final savedDevice = p.getString('device_id');
    String? savedToken;
    try {
      savedToken = await _secure.invokeMethod<String>('readToken');
    } on PlatformException {
      savedToken = null;
    }
    if (savedToken == null || savedToken.isEmpty) {
      final legacy = p.getString('token');
      if (legacy != null && legacy.isNotEmpty) {
        try {
          final migrated =
              await _secure.invokeMethod<bool>('writeToken', {'token': legacy});
          if (migrated == true) {
            savedToken = legacy;
            await p.remove('token');
          }
        } on PlatformException {
          savedToken = legacy;
        }
      }
    }
    if (mounted) {
      setState(() {
        if (savedServer != null && savedServer.isNotEmpty) {
          _server.text = savedServer;
        }
        if (savedDevice != null && savedDevice.isNotEmpty) {
          _deviceId = savedDevice;
        }
        if (savedToken != null && savedToken.isNotEmpty) {
          _token = savedToken;
          _status = 'Saved pairing available';
        }
      });
    }
  }

  @override
  void dispose() {
    _client?.close();
    _server.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _status = 'Checking server...';
    });
    try {
      final url = _server.text.trim();
      final client = PhoneVaultClient(url, token: _token, deviceId: _deviceId);
      if (!await client.health()) {
        throw StateError('Server health check failed');
      }
      _client?.close();
      _client = client;
      await _prefs?.setString('server', url);
      setState(() => _status = 'Server is reachable');
    } catch (e) {
      setState(() => _status = 'Connection error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair() async {
    final client = _client;
    if (client == null) {
      setState(() => _status = 'Connect to the server first');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Pairing...';
    });
    try {
      final pair = await client
          .pair(_name.text.trim().isEmpty ? 'My Phone' : _name.text.trim());
      _token = pair.token;
      _deviceId = pair.deviceId;
      client.token = pair.token;
      client.deviceId = pair.deviceId;
      await _prefs?.setString('device_id', pair.deviceId);
      if (pair.serverId != null && pair.serverId!.isNotEmpty) {
        final prefs = _prefs;
        if (prefs != null) {
          await TrustedServerRegistry(prefs).save(TrustedServer(
            serverId: pair.serverId!,
            endpoint: client.baseUri,
            displayName: _name.text.trim().isEmpty
                ? 'Phone Vault server'
                : _name.text.trim(),
            trustedAt: DateTime.now().toUtc(),
          ));
        }
      }
      await _secure.invokeMethod<bool>('writeToken', {'token': pair.token});
      await _prefs?.remove('token');
      setState(() {
        _deviceId = pair.deviceId;
        _status = 'Paired successfully; token saved locally';
      });
    } catch (e) {
      setState(() => _status = 'Pairing error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _loadPendingShares();
  }

  Future<String> _sha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<void> _pickAndUpload() async {
    final client = _client, deviceId = _deviceId;
    if (client == null || deviceId == null) {
      setState(() => _status = 'Connect and pair first');
      return;
    }
    final selected = await Navigator.of(context).push<List<PhoneFile>>(
      MaterialPageRoute(builder: (_) => const FileExplorerPage()),
    );
    if (selected == null || selected.isEmpty) return;
    _cancelRequested = false;
    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Uploading ${selected.length} selected file(s)...';
    });
    try {
      for (var i = 0; i < selected.length; i++) {
        if (_cancelRequested) break;
        final item = selected[i];
        final file = File(item.path);
        setState(() => _fileName = item.name);
        final digest = await _sha256(file);
        if (_cancelRequested) break;
        if (await client.hasStoredFile(sha256: digest, size: item.size)) {
          setState(() => _status = 'Skipped ${item.name}: already stored');
          continue;
        }
        await client.uploadFile(
          deviceId: deviceId,
          file: file,
          sha256: digest,
          onProgress: (sent, total) {
            if (mounted) {
              setState(() => _progress = total == 0 ? 1 : sent / total);
            }
          },
          isCancelled: () => _cancelRequested,
        );
      }
      if (_cancelRequested) {
        setState(() =>
            _status = 'Upload interrupted; partial data was kept for resume');
      } else {
        setState(() {
          _progress = 1;
          _status = 'All selected files uploaded; originals were not modified';
        });
      }
    } catch (e) {
      setState(() => _status = 'Upload error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cancelUpload() {
    if (!_busy) return;
    _cancelRequested = true;
    setState(() => _status = 'Stopping after current operation...');
  }

  @override
  Widget build(BuildContext context) {
    final pct =
        _progress == null ? null : (_progress! * 100).toStringAsFixed(0);
    return Scaffold(
        appBar: AppBar(title: const Text('Phone Vault')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(
              controller: _server,
              decoration: const InputDecoration(
                  labelText: 'Server URL', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: _name,
              decoration: const InputDecoration(
                  labelText: 'Device name', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: FilledButton(
                    onPressed: _busy ? null : _connect,
                    child: const Text('Connect'))),
            const SizedBox(width: 12),
            Expanded(
                child: FilledButton(
                    onPressed: _busy ? null : _pair, child: const Text('Pair')))
          ]),
          const SizedBox(height: 12),
          if (_busy) ...[
            FilledButton.icon(
              onPressed: _cancelUpload,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Interrupt upload'),
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError),
            ),
            const SizedBox(height: 8),
          ] else
            FilledButton.icon(
              onPressed: _pickAndUpload,
              icon: const Icon(Icons.upload_file),
              label: const Text('Select file and upload'),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pasteClipboard,
            icon: const Icon(Icons.content_paste),
            label: const Text('Add clipboard contents'),
          ),
          if (_incoming.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Incoming items (${_incoming.length})',
                        style: Theme.of(context).textTheme.titleMedium),
                    for (final item in _incoming)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.attach_file),
                        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${item.mimeType} • ${item.size} bytes'),
                        trailing: IconButton(
                          tooltip: 'Remove from incoming list',
                          onPressed: _busy ? null : () => setState(() => _incoming.removeWhere((entry) => entry.path == item.path)),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: _busy ? null : _uploadIncoming,
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: Text('Upload ${_incoming.length} incoming item(s)'),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_status),
                        if (_deviceId != null) ...[
                          const SizedBox(height: 8),
                          Text('Device: $_deviceId',
                              style: Theme.of(context).textTheme.bodySmall)
                        ],
                        if (_fileName != null) ...[
                          const SizedBox(height: 12),
                          Text(_fileName!,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600))
                        ],
                        if (_progress != null) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: _progress),
                          const SizedBox(height: 4),
                          Text('$pct%')
                        ]
                      ]))),
          const SizedBox(height: 12),
          const Text(
              'Safety: the app only reads the selected file. It does not delete, move, or overwrite files on the phone. Uploads use resumable chunks and SHA-256 verification.',
              style: TextStyle(fontSize: 13))
        ]));
  }
}
