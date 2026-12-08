import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'phone_vault_client.dart';
import 'lan_discovery_agent.dart';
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

  Map<String, dynamic> toMap() => {
        'path': path,
        'name': name,
        'mimeType': mimeType,
        'size': size,
      };
}

class _FanoutTarget {
  final TrustedServer profile;
  final List<ServerDestination> destinations;
  String destinationId;
  String status;
  double progress;
  _FanoutTarget(
      {required this.profile,
      required this.destinations,
      required this.destinationId,
      required this.status,
      required this.progress});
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
  final _serverLabel = TextEditingController();
  PhoneVaultClient? _client;
  String? _deviceId, _token, _fileName;
  String _status = 'Not connected';
  double? _progress;
  bool _busy = false;
  bool _cancelRequested = false;
  SharedPreferences? _prefs;
  static const _secure = MethodChannel('phone_vault/secure_storage');
  static const _incomingManifestKey = 'phone_vault.incoming.v1';
  Future<void> _manifestSave = Future<void>.value();
  static const _share = MethodChannel('phone_vault/share_intake');
  final List<_IncomingFile> _incoming = [];
  final LanDiscoveryAgent _lanAgent = LanDiscoveryAgent();
  bool _lanAgentEnabled = false;
  String _lanAgentState = 'Loading agent status...';
  String _lanAgentUuid = '';
  String _lanAgentIp = '';
  int _lanAgentPeers = 0;
  String _lanAgentCoordinator = '';

  List<TrustedServer> _servers = [];
  String? _selectedServerId;
  String? _pendingServerId;
  List<ServerDestination> _destinations = const [];
  String _selectedDestinationId = 'device';
  final Map<String, _FanoutTarget> _fanoutTargets = {};
  final Set<String> _fanoutLoadingIds = {};
  final Set<String> _fanoutDone = {};
  String _fanoutKey(String serverId, String destinationId, String path) =>
      '$serverId::$destinationId::$path';

  String _batchPreferenceKey(
      String serverId, String destinationId, String path) {
    final pathHash = sha256.convert(utf8.encode(path)).toString();
    return 'phone_vault.batch.$serverId.$destinationId.$pathHash';
  }

  Future<String> _batchIdForFiles({
    required String serverId,
    required String destinationId,
    required List<String> paths,
  }) async {
    final prefs = _prefs;
    if (prefs == null) throw StateError('Local preferences are not ready');
    final keys = paths
        .map((path) => _batchPreferenceKey(serverId, destinationId, path))
        .toList(growable: false);
    final existing = keys.map(prefs.getString).whereType<String>().toSet();
    final random = Random.secure();
    final batchId = existing.isEmpty
        ? List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join()
        : existing.first;
    // Keep every still-staged member of a partially completed batch in the
    // same server-side timestamp folder, including after app restarts.
    for (final key in keys) {
      await prefs.setString(key, batchId);
    }
    return batchId;
  }

  Future<void> _clearBatchMapping({
    required String serverId,
    required String destinationId,
    required String path,
  }) async {
    await _prefs?.remove(_batchPreferenceKey(serverId, destinationId, path));
  }

  @override
  void initState() {
    super.initState();
    _share.setMethodCallHandler((call) async {
      if (call.method == 'incomingItems') {
        await _addIncomingItems(call.arguments);
      }
    });
    _loadSaved();
    _refreshLanAgent();
  }

  Future<void> _refreshLanAgent() async {
    try {
      final status = await _lanAgent.status();
      if (!mounted) return;
      setState(() {
        _lanAgentEnabled = status.enabled;
        _lanAgentState = status.lastStatus;
        _lanAgentUuid = status.agentUuid;
        _lanAgentIp = status.lastIp;
        _lanAgentPeers = status.peerCount;
        _lanAgentCoordinator = status.coordinatorName;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _lanAgentState = 'Android agent unavailable: $error');
    }
  }

  Future<void> _setLanAgent(bool enabled) async {
    try {
      final status = enabled
          ? await _lanAgent.start(
              name: _name.text.trim().isEmpty ? 'Phone' : _name.text.trim())
          : await _lanAgent.stop();
      if (!mounted) return;
      setState(() {
        _lanAgentEnabled = status.enabled;
        _lanAgentState = status.lastStatus;
        _lanAgentUuid = status.agentUuid;
        _lanAgentIp = status.lastIp;
        _lanAgentPeers = status.peerCount;
        _lanAgentCoordinator = status.coordinatorName;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _lanAgentState = 'Agent control error: $error');
    }
  }

  Future<void> _addIncomingItems(dynamic payload) async {
    if (payload is! List) return;
    final items = <_IncomingFile>[];
    for (final raw in payload) {
      if (raw is Map) {
        try {
          items.add(_IncomingFile.fromMap(raw));
        } catch (_) {}
      }
    }
    if (items.isEmpty || !mounted) return;
    setState(() {
      for (final item in items) {
        if (!_incoming.any((existing) => existing.path == item.path)) {
          _incoming.add(item);
        }
      }
    });
    await _saveIncomingManifest();
  }

  Future<void> _saveIncomingManifest() {
    final prefs = _prefs;
    if (prefs == null) return Future<void>.value();
    final encoded = jsonEncode(_incoming.map((item) => item.toMap()).toList());
    _manifestSave = _manifestSave.then(
      (_) => prefs.setString(_incomingManifestKey, encoded),
    );
    return _manifestSave;
  }

  Future<void> _loadPendingShares() async {
    final prefs = _prefs;
    final manifest = prefs?.getString(_incomingManifestKey);
    if (manifest != null) {
      try {
        final decoded = jsonDecode(manifest);
        if (decoded is List) {
          final restored = <Map<String, dynamic>>[];
          for (final value in decoded) {
            if (value is! Map) continue;
            try {
              final item = _IncomingFile.fromMap(value);
              final file = File(item.path);
              if (file.existsSync()) {
                restored.add({...item.toMap(), 'size': file.lengthSync()});
              }
            } catch (_) {}
          }
          await _addIncomingItems(restored);
          await _saveIncomingManifest();
        }
      } catch (_) {
        await prefs?.remove(_incomingManifestKey);
      }
    }
    try {
      final items =
          await _share.invokeMethod<List<dynamic>>('takePendingItems');
      await _addIncomingItems(items);
    } on PlatformException {
      // The share bridge is Android-only.
    } on MissingPluginException {
      // Other Flutter targets remain usable.
    }
  }

  Future<void> _pasteClipboard() async {
    try {
      final items = await _share.invokeMethod<List<dynamic>>('readClipboard');
      await _addIncomingItems(items);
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
      setState(() =>
          _status = 'Clipboard does not contain text or a supported file');
      return;
    }
    final file = File(
        '${Directory.systemTemp.path}/phone-vault-clipboard-${DateTime.now().microsecondsSinceEpoch}.txt');
    await file.writeAsString(text, flush: true);
    await _addIncomingItems([
      {
        'path': file.path,
        'name': 'clipboard.txt',
        'mimeType': 'text/plain',
        'size': await file.length()
      }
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
        if (!await client.hasStoredFile(
            sha256: digest,
            size: await file.length(),
            destinationId: _selectedDestinationId)) {
          await client.uploadFile(
            deviceId: deviceId,
            file: file,
            sha256: digest,
            mimeType: item.mimeType,
            destinationId: _selectedDestinationId,
            onProgress: (sent, total) {
              if (mounted) {
                setState(() => _progress = total == 0 ? 1 : sent / total);
              }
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
          await _saveIncomingManifest();
        }
        completed++;
      }
      if (!_cancelRequested && mounted) {
        setState(() {
          _progress = 1;
          _status = 'Uploaded $completed of ${batch.length} incoming item(s)';
        });
      } else if (mounted) {
        setState(
            () => _status = 'Upload interrupted; remaining items are retained');
      }
    } catch (error) {
      if (mounted) setState(() => _status = 'Incoming upload error: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    final registry = TrustedServerRegistry(prefs);
    final servers = registry.load().toList();
    final savedServer = prefs.getString('server');
    final savedDevice = prefs.getString('device_id');
    String? legacyToken;
    try {
      legacyToken = await _secure.invokeMethod<String>('readToken');
    } on PlatformException {
      legacyToken = null;
    }
    if (legacyToken == null || legacyToken.isEmpty) {
      final legacy = prefs.getString('token');
      if (legacy != null && legacy.isNotEmpty) {
        try {
          final migrated =
              await _secure.invokeMethod<bool>('writeToken', {'token': legacy});
          if (migrated == true) {
            legacyToken = legacy;
            await prefs.remove('token');
          }
        } on PlatformException {
          legacyToken = legacy;
        }
      }
    }
    // Migrate the first release's single global token into its server-specific
    // Keystore slot. Earlier builds already wrote the trusted server identity,
    // but did not persist the paired device ID in that profile.
    if (legacyToken != null &&
        legacyToken.isNotEmpty &&
        servers.isNotEmpty &&
        savedServer != null &&
        savedDevice != null) {
      final normalized = savedServer.replaceAll(RegExp(r'/$'), '');
      final matching = servers.where((server) =>
          server.endpoint.toString().replaceAll(RegExp(r'/$'), '') ==
          normalized);
      if (matching.isNotEmpty) {
        final oldProfile = matching.first;
        final migratedProfile = TrustedServer(
          serverId: oldProfile.serverId,
          endpoint: oldProfile.endpoint,
          displayName: oldProfile.displayName,
          deviceId: oldProfile.deviceId ?? savedDevice,
          trustedAt: oldProfile.trustedAt,
        );
        try {
          await _secure.invokeMethod<bool>('writeServerToken', {
            'serverId': oldProfile.serverId,
            'token': legacyToken,
          });
          await registry.save(migratedProfile);
          await _secure.invokeMethod<bool>('deleteToken');
          await prefs.remove('token');
          servers
            ..removeWhere((server) => server.serverId == oldProfile.serverId)
            ..add(migratedProfile);
          legacyToken = null;
        } on PlatformException {
          // Keep the legacy token intact if migration cannot be completed.
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _servers = servers;
      if (servers.isNotEmpty) {
        final matching = servers.where((server) =>
            savedServer != null &&
            server.endpoint.toString().replaceAll(RegExp(r'/$'), '') ==
                savedServer.replaceAll(RegExp(r'/$'), ''));
        final initial = matching.isNotEmpty ? matching.first : servers.first;
        _selectedServerId = initial.serverId;
        _server.text = initial.endpoint.toString();
        _deviceId = initial.deviceId;
      } else {
        if (savedServer != null && savedServer.isNotEmpty) {
          _server.text = savedServer;
        }
        _deviceId = savedDevice;
        _token = legacyToken;
      }
      _status = servers.isNotEmpty
          ? 'Select a saved server or connect'
          : legacyToken != null
              ? 'Legacy pairing available; connect to migrate it'
              : 'Not connected';
    });
    await _loadPendingShares();
  }

  void _startAddServer() {
    _client?.close();
    _client = null;
    setState(() {
      _selectedServerId = null;
      _pendingServerId = null;
      _server.clear();
      _serverLabel.clear();
      _deviceId = null;
      _token = null;
      _destinations = const [];
      _selectedDestinationId = 'device';
      _status = 'Enter the new computer server URL, then connect and pair';
    });
  }

  Future<void> _selectServer(String? serverId) async {
    if (serverId == null) return;
    final matches = _servers.where((server) => server.serverId == serverId);
    if (matches.isEmpty) return;
    final profile = matches.first;
    setState(() {
      _selectedServerId = serverId;
      _pendingServerId = serverId;
      _server.text = profile.endpoint.toString();
      _serverLabel.text = profile.displayName ?? profile.endpoint.host;
      _deviceId = profile.deviceId;
      _token = null;
      _destinations = const [];
      _selectedDestinationId = 'device';
      _status = 'Selected ${profile.displayName ?? profile.endpoint.host}';
    });
    _client?.close();
    _client = null;
    await _connect();
  }

  Future<void> _setFanoutTarget(TrustedServer profile, bool enabled) async {
    if (!enabled) {
      setState(() => _fanoutTargets.remove(profile.serverId));
      return;
    }
    if (_fanoutTargets.containsKey(profile.serverId) ||
        _fanoutLoadingIds.contains(profile.serverId)) {
      return;
    }
    setState(() => _fanoutLoadingIds.add(profile.serverId));
    PhoneVaultClient? client;
    try {
      final token = await _secure.invokeMethod<String>(
          'readServerToken', {'serverId': profile.serverId});
      final deviceId = profile.deviceId;
      if (token == null ||
          token.isEmpty ||
          deviceId == null ||
          deviceId.isEmpty) {
        throw StateError(
            'Saved credentials are missing; pair this computer again');
      }
      client = PhoneVaultClient(profile.endpoint.toString(),
          token: token, deviceId: deviceId);
      if (!await client.health()) {
        throw StateError('Server health check failed');
      }
      final identity = await client.identity();
      final session = await client.session();
      if (identity.serverId != profile.serverId ||
          session.serverId != profile.serverId ||
          session.deviceId != deviceId) {
        throw StateError('Server/device identity mismatch');
      }
      final destinations = await client.destinations();
      if (destinations.isEmpty) {
        throw StateError('No destination folders exposed');
      }
      if (!mounted) return;
      setState(() {
        _fanoutTargets[profile.serverId] = _FanoutTarget(
            profile: profile,
            destinations: destinations,
            destinationId: destinations.any((item) => item.id == 'device')
                ? 'device'
                : destinations.first.id,
            status: 'Ready',
            progress: 0);
      });
    } catch (error) {
      if (mounted) {
        setState(() => _status =
            'Cannot add ${profile.displayName ?? profile.endpoint.host}: $error');
      }
    } finally {
      client?.close();
      if (mounted) setState(() => _fanoutLoadingIds.remove(profile.serverId));
    }
  }

  Future<void> _uploadIncomingFanout() async {
    if (_incoming.isEmpty || _fanoutTargets.isEmpty) return;
    final batch = List<_IncomingFile>.from(_incoming);
    final targets = _fanoutTargets.values.toList(growable: false);
    _cancelRequested = false;
    setState(() {
      _busy = true;
      for (final target in targets) {
        target.status = 'Starting';
        target.progress = 0;
      }
      _status =
          'Sending ${batch.length} item(s) to ${targets.length} computer(s)...';
    });
    try {
      for (final target in targets) {
        if (_cancelRequested) break;
        PhoneVaultClient? client;
        var completed = 0;
        var failures = 0;
        try {
          final token = await _secure.invokeMethod<String>(
              'readServerToken', {'serverId': target.profile.serverId});
          final deviceId = target.profile.deviceId;
          if (token == null ||
              token.isEmpty ||
              deviceId == null ||
              deviceId.isEmpty) {
            throw StateError('Saved credentials are missing');
          }
          client = PhoneVaultClient(target.profile.endpoint.toString(),
              token: token, deviceId: deviceId);
          if (!await client.health()) {
            throw StateError('Server health check failed');
          }
          final identity = await client.identity();
          final session = await client.session();
          if (identity.serverId != target.profile.serverId ||
              session.serverId != target.profile.serverId ||
              session.deviceId != deviceId) {
            throw StateError('Server/device identity mismatch');
          }
          if (!target.destinations
              .any((item) => item.id == target.destinationId)) {
            throw StateError('Selected destination is no longer available');
          }
          final batchId = await _batchIdForFiles(
            serverId: target.profile.serverId,
            destinationId: target.destinationId,
            paths: batch.map((item) => item.path).toList(),
          );
          if (mounted) setState(() => target.status = 'Uploading');
          for (final item in batch) {
            if (_cancelRequested) break;
            final key = _fanoutKey(
                target.profile.serverId, target.destinationId, item.path);
            if (_fanoutDone.contains(key)) {
              completed++;
              continue;
            }
            try {
              final file = File(item.path);
              if (!await file.exists()) {
                throw StateError('Staged file is missing');
              }
              final digest = await _sha256(file);
              final size = await file.length();
              final exists = await client.hasStoredFile(
                  sha256: digest,
                  size: size,
                  destinationId: target.destinationId,
                  batchId: batchId);
              if (!exists) {
                await client.uploadFile(
                  deviceId: deviceId,
                  file: file,
                  sha256: digest,
                  mimeType: item.mimeType,
                  destinationId: target.destinationId,
                  batchId: batchId,
                  onProgress: (sent, total) {
                    if (mounted) {
                      setState(() => target.progress =
                          (completed + (total == 0 ? 1 : sent / total)) /
                              batch.length);
                    }
                  },
                  isCancelled: () => _cancelRequested,
                );
                if (_cancelRequested) break;
              }
              _fanoutDone.add(key);
              completed++;
            } catch (error) {
              failures++;
              if (mounted) {
                setState(() => target.status = '${item.name}: $error');
              }
            }
            if (mounted) {
              setState(() => target.progress =
                  batch.isEmpty ? 1 : completed / batch.length);
            }
          }
          if (mounted) {
            setState(() {
              target.status = _cancelRequested
                  ? 'Interrupted ($completed/${batch.length})'
                  : failures == 0
                      ? 'Complete ($completed/${batch.length})'
                      : 'Partial: $completed complete, $failures failed';
            });
          }
        } catch (error) {
          failures++;
          if (mounted) setState(() => target.status = 'Failed: $error');
        } finally {
          client?.close();
        }
      }
      if (!_cancelRequested) {
        for (final item in batch) {
          final allDone = targets.every((target) => _fanoutDone.contains(
              _fanoutKey(
                  target.profile.serverId, target.destinationId, item.path)));
          if (allDone) {
            final file = File(item.path);
            if (await file.exists()) await file.delete();
            for (final target in targets) {
              await _clearBatchMapping(
                serverId: target.profile.serverId,
                destinationId: target.destinationId,
                path: item.path,
              );
            }
            if (mounted) {
              setState(() =>
                  _incoming.removeWhere((entry) => entry.path == item.path));
            }
          }
        }
        await _saveIncomingManifest();
        if (mounted) {
          setState(() {
            _status = _incoming.isEmpty
                ? 'Batch delivered to all selected computers'
                : 'Batch partially delivered; ${_incoming.length} item(s) retained for retry';
          });
        }
      } else if (mounted) {
        setState(() =>
            _status = 'Interrupted; incomplete staged items are retained');
      }
    } catch (error) {
      if (mounted) setState(() => _status = 'Batch transfer error: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadDestinations() async {
    final client = _client;
    if (client == null || client.token == null) return;
    try {
      final destinations = await client.destinations();
      if (!mounted) return;
      setState(() {
        _destinations = destinations;
        if (!_destinations.any((item) => item.id == _selectedDestinationId)) {
          _selectedDestinationId =
              _destinations.isNotEmpty ? _destinations.first.id : 'device';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Cannot load destination folders: $error');
      }
    }
  }

  @override
  void dispose() {
    _client?.close();
    _server.dispose();
    _name.dispose();
    _serverLabel.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _status = 'Checking server identity and connection...';
    });
    try {
      final matches =
          _servers.where((item) => item.serverId == _selectedServerId);
      final profile = matches.isEmpty ? null : matches.first;
      final url = profile?.endpoint.toString() ?? _server.text.trim();
      String? token;
      String? deviceId;
      if (profile != null) {
        token = await _secure.invokeMethod<String>(
            'readServerToken', {'serverId': profile.serverId});
        deviceId = profile.deviceId;
        if (token == null ||
            token.isEmpty ||
            deviceId == null ||
            deviceId.isEmpty) {
          throw StateError(
              'Saved server credentials are missing; pair this server again');
        }
      } else {
        token = _token;
        deviceId = _deviceId;
      }
      final client = PhoneVaultClient(url, token: token, deviceId: deviceId);
      if (!await client.health()) {
        throw StateError('Server health check failed');
      }
      final identity = await client.identity();
      if (profile == null) _pendingServerId = identity.serverId;
      if (profile != null) {
        final session = await client.session();
        if (identity.serverId != profile.serverId ||
            session.serverId != profile.serverId ||
            session.deviceId != profile.deviceId) {
          throw StateError(
              'Saved server identity or device identity changed; refusing to trust endpoint');
        }
      } else if (token != null && deviceId != null) {
        final session = await client.session();
        if (session.serverId != identity.serverId ||
            session.deviceId != deviceId) {
          throw StateError('Legacy pairing identity mismatch');
        }
        await _secure.invokeMethod<bool>('writeServerToken', {
          'serverId': identity.serverId,
          'token': token,
        });
        final migrated = TrustedServer(
          serverId: identity.serverId,
          endpoint: client.baseUri,
          displayName: client.baseUri.host,
          deviceId: deviceId,
          trustedAt: DateTime.now().toUtc(),
        );
        final prefs = _prefs;
        if (prefs == null) throw StateError('Local preferences are not ready');
        final registry = TrustedServerRegistry(prefs);
        await registry.save(migrated);
        _servers = registry.load();
        _selectedServerId = identity.serverId;
        await _secure.invokeMethod<bool>('deleteToken');
        _token = null;
      }
      _client?.close();
      _client = client;
      _deviceId = deviceId;
      await _prefs?.setString('server', url);
      if (mounted) {
        setState(() => _status = token == null
            ? 'Server ${client.baseUri.host} is reachable; pair to add it'
            : 'Connected and authenticated: ${profile?.displayName ?? client.baseUri.host}');
      }
      if (token != null) await _loadDestinations();
    } catch (error) {
      setState(() => _status = 'Connection error: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair() async {
    final client = _client;
    if (client == null) {
      setState(() => _status = 'Connect to a new server first');
      return;
    }
    if (_selectedServerId != null) {
      setState(() => _status =
          'This server is already paired. Select another endpoint to add a server.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Pairing this server...';
    });
    try {
      final pair = await client
          .pair(_name.text.trim().isEmpty ? 'My Phone' : _name.text.trim());
      final serverId = pair.serverId;
      if (serverId == null || serverId.isEmpty) {
        throw StateError('Server did not return a stable identity');
      }
      if (_pendingServerId != null && serverId != _pendingServerId) {
        throw StateError(
            'Server identity changed after connection; pairing was not saved');
      }
      client.token = pair.token;
      client.deviceId = pair.deviceId;
      final pairedSession = await client.session();
      if (pairedSession.serverId != serverId ||
          pairedSession.deviceId != pair.deviceId) {
        throw StateError(
            'Pairing response does not match the authenticated server session');
      }
      await _secure.invokeMethod<bool>('writeServerToken', {
        'serverId': serverId,
        'token': pair.token,
      });
      final profile = TrustedServer(
        serverId: serverId,
        endpoint: client.baseUri,
        displayName: _serverLabel.text.trim().isEmpty
            ? client.baseUri.host
            : _serverLabel.text.trim(),
        deviceId: pair.deviceId,
        trustedAt: DateTime.now().toUtc(),
      );
      final prefs = _prefs;
      if (prefs == null) throw StateError('Local preferences are not ready');
      final registry = TrustedServerRegistry(prefs);
      await registry.save(profile);
      _servers = registry.load();
      _selectedServerId = serverId;
      _pendingServerId = serverId;
      _token = pair.token;
      _deviceId = pair.deviceId;
      client.token = pair.token;
      client.deviceId = pair.deviceId;
      await prefs.setString('server', client.baseUri.toString());
      await prefs.remove('token');
      await prefs.remove('device_id');
      if (mounted) {
        setState(() => _status = 'Paired and saved: ${client.baseUri.host}');
      }
      await _loadDestinations();
    } catch (error) {
      if (mounted) setState(() => _status = 'Pairing error: $error');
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
      final serverId = _selectedServerId ?? client.baseUri.host;
      final batchId = await _batchIdForFiles(
        serverId: serverId,
        destinationId: _selectedDestinationId,
        paths: selected.map((item) => item.path).toList(),
      );
      for (var i = 0; i < selected.length; i++) {
        if (_cancelRequested) break;
        final item = selected[i];
        final file = File(item.path);
        setState(() => _fileName = item.name);
        final digest = await _sha256(file);
        if (_cancelRequested) break;
        if (await client.hasStoredFile(
            sha256: digest,
            size: item.size,
            destinationId: _selectedDestinationId,
            batchId: batchId)) {
          setState(() => _status = 'Skipped ${item.name}: already stored');
          continue;
        }
        await client.uploadFile(
          deviceId: deviceId,
          file: file,
          sha256: digest,
          destinationId: _selectedDestinationId,
          batchId: batchId,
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
        for (final item in selected) {
          await _clearBatchMapping(
            serverId: serverId,
            destinationId: _selectedDestinationId,
            path: item.path,
          );
        }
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
          if (_servers.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              key: ValueKey('server-${_selectedServerId ?? 'new'}'),
              initialValue: _selectedServerId,
              decoration: const InputDecoration(
                  labelText: 'Destination computer',
                  border: OutlineInputBorder()),
              items: _servers
                  .map((server) => DropdownMenuItem(
                        value: server.serverId,
                        child: Text(server.displayName ?? server.endpoint.host,
                            overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: _busy ? null : _selectServer,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _busy ? null : _startAddServer,
                icon: const Icon(Icons.add),
                label: const Text('Add another computer'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_servers.isNotEmpty) ...[
            Card(
              child: ExpansionTile(
                initiallyExpanded: _fanoutTargets.isNotEmpty,
                title: const Text('Send incoming items to multiple computers'),
                subtitle: Text('${_fanoutTargets.length} target(s) selected'),
                children: [
                  for (final profile in _servers)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(children: [
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _fanoutTargets.containsKey(profile.serverId),
                          title: Text(
                              profile.displayName ?? profile.endpoint.host),
                          subtitle: _fanoutLoadingIds.contains(profile.serverId)
                              ? const Text('Checking identity and folders...')
                              : _fanoutTargets[profile.serverId] == null
                                  ? const Text('Not selected')
                                  : Text(
                                      _fanoutTargets[profile.serverId]!.status),
                          secondary: _fanoutLoadingIds
                                  .contains(profile.serverId)
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : null,
                          onChanged: _busy ||
                                  _fanoutLoadingIds.contains(profile.serverId)
                              ? null
                              : (value) =>
                                  _setFanoutTarget(profile, value ?? false),
                        ),
                        if (_fanoutTargets[profile.serverId] case final target?)
                          Padding(
                            padding: const EdgeInsets.only(
                                left: 44, right: 8, bottom: 10),
                            child: Column(children: [
                              DropdownButtonFormField<String>(
                                key: ValueKey(
                                    'fanout-${profile.serverId}-${target.destinationId}'),
                                initialValue: target.destinationId,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                    labelText: 'Destination folder',
                                    isDense: true,
                                    border: OutlineInputBorder()),
                                items: target.destinations
                                    .map((destination) => DropdownMenuItem(
                                        value: destination.id,
                                        child: Text(destination.name,
                                            overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: _busy
                                    ? null
                                    : (value) {
                                        if (value != null) {
                                          setState(() =>
                                              target.destinationId = value);
                                        }
                                      },
                              ),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(value: target.progress),
                            ]),
                          ),
                      ]),
                    ),
                  if (_incoming.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _busy || _fanoutTargets.isEmpty
                                ? null
                                : _uploadIncomingFanout,
                            icon: const Icon(Icons.send_to_mobile),
                            label: Text(
                                'Send ${_incoming.length} item(s) to ${_fanoutTargets.length} computer(s)'),
                          )),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
              controller: _server,
              enabled: _selectedServerId == null && !_busy,
              decoration: const InputDecoration(
                  labelText: 'New server URL', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          if (_selectedServerId == null)
            TextField(
                controller: _serverLabel,
                decoration: const InputDecoration(
                    labelText: 'Computer label (ENG, Lenovo, Work...)',
                    border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: _name,
              decoration: const InputDecoration(
                  labelText: 'Phone device name',
                  border: OutlineInputBorder())),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: FilledButton(
                    onPressed: _busy ? null : _connect,
                    child: const Text('Connect'))),
            const SizedBox(width: 12),
            Expanded(
                child: FilledButton(
                    onPressed:
                        _busy || _selectedServerId != null ? null : _pair,
                    child: const Text('Pair new server')))
          ]),
          if (_destinations.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('destination-$_selectedDestinationId'),
              initialValue: _selectedDestinationId,
              decoration: const InputDecoration(
                  labelText: 'Folder on selected computer',
                  border: OutlineInputBorder()),
              items: _destinations
                  .map((destination) => DropdownMenuItem(
                        value: destination.id,
                        child: Text(destination.name),
                      ))
                  .toList(),
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _selectedDestinationId = value);
                      }
                    },
            ),
          ],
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
                        title: Text(item.name,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle:
                            Text('${item.mimeType} РІР‚Сћ ${item.size} bytes'),
                        trailing: IconButton(
                          tooltip: 'Remove from incoming list',
                          onPressed: _busy
                              ? null
                              : () async {
                                  setState(() => _incoming.removeWhere(
                                      (entry) => entry.path == item.path));
                                  await _saveIncomingManifest();
                                },
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: _busy ? null : _uploadIncoming,
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label:
                          Text('Upload ${_incoming.length} incoming item(s)'),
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
              'Safety: the app never moves or deletes phone originals. Server folders are selected from the server allowlist; arbitrary filesystem paths are not accepted. Uploads use resumable chunks and SHA-256 verification.',
              style: TextStyle(fontSize: 13)),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('LAN Discovery resident agent',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      Switch(
                        value: _lanAgentEnabled,
                        onChanged: _setLanAgent,
                      ),
                    ],
                  ),
                  Text('State: $_lanAgentState'),
                  if (_lanAgentIp.isNotEmpty) Text('LAN IP: $_lanAgentIp'),
                  if (_lanAgentUuid.isNotEmpty)
                    Text('UUID: $_lanAgentUuid',
                        style: Theme.of(context).textTheme.bodySmall),
                  Text(
                      'Peers: $_lanAgentPeers | Coordinator: ${_lanAgentCoordinator.isEmpty ? "unknown" : _lanAgentCoordinator}'),
                  const Text(
                    'Battery-conscious WorkManager heartbeat: about every 15 minutes. Android may defer background work.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ]));
  }
}
