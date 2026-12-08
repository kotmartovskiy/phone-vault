import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

class PairInfo {
  final String deviceId;
  final String token;
  final String? serverId;
  const PairInfo({required this.deviceId, required this.token, this.serverId});
}

class ServerSession {
  final String serverId;
  final String version;
  final String deviceId;

  const ServerSession({
    required this.serverId,
    required this.version,
    required this.deviceId,
  });

  factory ServerSession.fromJson(Map<String, dynamic> json) {
    final serverId = json['server_id'];
    final version = json['version'];
    final deviceId = json['device_id'];
    if (serverId is! String ||
        serverId.isEmpty ||
        version is! String ||
        version.isEmpty ||
        deviceId is! String ||
        deviceId.isEmpty) {
      throw const FormatException('Invalid server session');
    }
    return ServerSession(
      serverId: serverId,
      version: version,
      deviceId: deviceId,
    );
  }
}

class ServerIdentityInfo {
  final String serverId;
  final String version;
  const ServerIdentityInfo({required this.serverId, required this.version});

  factory ServerIdentityInfo.fromJson(Map<String, dynamic> json) {
    final id = json['server_id'];
    final version = json['version'];
    if (id is! String || id.isEmpty || version is! String || version.isEmpty) {
      throw const FormatException('Invalid server identity');
    }
    return ServerIdentityInfo(serverId: id, version: version);
  }
}

class ServerDestination {
  final String id;
  final String name;
  const ServerDestination({required this.id, required this.name});

  factory ServerDestination.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      throw const FormatException('Invalid server destination');
    }
    return ServerDestination(id: id, name: name);
  }
}

class UploadInfo {
  final String uploadId;
  final int chunkSize;
  final int receivedBytes;
  final int size;
  final String status;
  const UploadInfo(
      {required this.uploadId,
      required this.chunkSize,
      required this.receivedBytes,
      required this.size,
      required this.status});
  factory UploadInfo.fromJson(Map<String, dynamic> json) => UploadInfo(
      uploadId: json['upload_id'] as String,
      chunkSize: (json['chunk_size'] as num?)?.toInt() ?? 4 * 1024 * 1024,
      receivedBytes: (json['received_bytes'] as num?)?.toInt() ?? 0,
      size: (json['size'] as num?)?.toInt() ?? 0,
      status: json['status'] as String);
}

class PhoneVaultClient {
  final Uri baseUri;
  final http.Client _http;
  final bool _ownsHttp;
  String? token;
  String? deviceId;
  PhoneVaultClient(String baseUrl,
      {http.Client? client, this.token, this.deviceId})
      : baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
        _http = client ?? http.Client(),
        _ownsHttp = client == null;

  /// Creates a client for an already trusted endpoint while preserving the
  /// current device credentials. It shares the HTTP client but does not own
  /// it, so closing the scoped client leaves the UI client usable.
  PhoneVaultClient forEndpoint(Uri endpoint) => PhoneVaultClient(
        endpoint.toString(),
        client: _http,
        token: token,
        deviceId: deviceId,
      );

  Uri _uri(String path) => baseUri.resolve(path);
  Map<String, String> _headers([Map<String, String>? extra]) => {
        if (token != null) 'authorization': 'Bearer $token',
        if (deviceId != null) 'X-Device-ID': deviceId!,
        ...?extra
      };

  Future<bool> health() async {
    final response = await _http.get(_uri('api/v1/health'));
    return response.statusCode == 200 &&
        jsonDecode(response.body)['status'] == 'ok';
  }

  Future<PairInfo> pair(String deviceName) async {
    final response = await _http.post(_uri('api/v1/devices/pair'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'name': deviceName}));
    _expect(response, 200);
    final j = jsonDecode(response.body);
    return PairInfo(
        deviceId: j['device_id'] as String,
        token: j['token'] as String,
        serverId: j['server_id'] as String?);
  }

  Future<ServerIdentityInfo> identity() async {
    final response = await _http.get(_uri('api/v1/identity'));
    _expect(response, 200);
    return ServerIdentityInfo.fromJson(jsonDecode(response.body));
  }

  Future<List<ServerDestination>> destinations() async {
    final response =
        await _http.get(_uri('api/v1/destinations'), headers: _headers());
    _expect(response, 200);
    final items = jsonDecode(response.body)['items'];
    if (items is! List) throw const FormatException('Invalid destination list');
    return items
        .whereType<Map>()
        .map((item) =>
            ServerDestination.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false);
  }

  Future<ServerSession> session() async {
    final response = await _http.get(
      _uri('api/v1/session'),
      headers: _headers(),
    );
    _expect(response, 200);
    return ServerSession.fromJson(jsonDecode(response.body));
  }

  Future<bool> hasStoredFile(
      {required String sha256,
      required int size,
      String destinationId = 'device',
      String? batchId}) async {
    final query = Uri(queryParameters: {
      'sha256': sha256,
      'size': '$size',
      'destination_id': destinationId,
      if (batchId != null) 'batch_id': batchId,
    }).query;
    final response =
        await _http.get(_uri('api/v1/files/check?$query'), headers: _headers());
    _expect(response, 200);
    return jsonDecode(response.body)['exists'] == true;
  }

  Future<UploadInfo> resumeOrCreateUpload(
      {required String deviceId,
      required String filename,
      required int size,
      String sourcePath = '',
      required String sha256,
      String? mimeType,
      String destinationId = 'device',
      String? batchId}) async {
    final body = <String, dynamic>{
      'device_id': deviceId,
      'filename': filename,
      'source_path': sourcePath,
      'size': size,
      'sha256': sha256,
      'destination_id': destinationId,
      if (batchId != null) 'batch_id': batchId,
      if (mimeType != null) 'mime_type': mimeType
    };
    final response = await _http.post(_uri('api/v1/uploads/resume'),
        headers: _headers({'content-type': 'application/json'}),
        body: jsonEncode(body));
    _expect(response, 200);
    return UploadInfo.fromJson(jsonDecode(response.body));
  }

  Future<UploadInfo> uploadChunk(
      {required String uploadId,
      required int chunkNumber,
      required int offset,
      required List<int> bytes}) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final response = await _http.put(
            _uri('api/v1/uploads/$uploadId/chunks/$chunkNumber'),
            headers: _headers({'X-Upload-Offset': offset.toString()}),
            body: bytes);
        if (response.statusCode == 409) {
          throw UploadOffsetException(
              offset:
                  (jsonDecode(response.body)['received_bytes'] as num).toInt());
        }
        _expect(response, 200);
        return UploadInfo.fromJson(jsonDecode(response.body));
      } catch (e) {
        if (e is UploadOffsetException || attempt == 2) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    throw StateError('unreachable');
  }

  Future<String> complete(String uploadId) async {
    final response = await _http.post(_uri('api/v1/uploads/$uploadId/complete'),
        headers: _headers());
    _expect(response, 200);
    return jsonDecode(response.body)['file_id'] as String;
  }

  Future<String> uploadFile(
      {required String deviceId,
      required File file,
      required String sha256,
      String? mimeType,
      String destinationId = 'device',
      String? batchId,
      void Function(int sent, int total)? onProgress,
      bool Function()? isCancelled}) async {
    final length = await file.length();
    final info = await resumeOrCreateUpload(
        deviceId: deviceId,
        filename: file.uri.pathSegments.last,
        sourcePath: file.path,
        size: length,
        sha256: sha256,
        mimeType: mimeType,
        destinationId: destinationId,
        batchId: batchId);
    var offset = info.receivedBytes;
    if (offset > length) {
      throw StateError('Server offset exceeds local file size');
    }
    var chunkNumber = offset ~/ info.chunkSize;
    final handle = await file.open();
    try {
      while (offset < length) {
        if (isCancelled?.call() ?? false) return info.uploadId;
        await handle.setPosition(offset);
        final count = (length - offset) < info.chunkSize
            ? (length - offset)
            : info.chunkSize;
        final bytes = await handle.read(count);
        if (bytes.isEmpty) throw StateError('Unexpected EOF at offset $offset');
        try {
          final next = await uploadChunk(
              uploadId: info.uploadId,
              chunkNumber: chunkNumber,
              offset: offset,
              bytes: bytes);
          offset = next.receivedBytes;
        } on UploadOffsetException catch (e) {
          offset = e.offset;
        }
        onProgress?.call(offset, length);
        chunkNumber = offset ~/ info.chunkSize;
        if (isCancelled?.call() ?? false) return info.uploadId;
      }
    } finally {
      await handle.close();
    }
    return complete(info.uploadId);
  }

  void close() {
    if (_ownsHttp) _http.close();
  }

  static void _expect(http.Response response, int expected) {
    if (response.statusCode != expected) {
      throw HttpException(
          'Phone Vault HTTP ${response.statusCode}: ${response.body}',
          uri: response.request?.url);
    }
  }
}

class UploadOffsetException implements Exception {
  final int offset;
  const UploadOffsetException({required this.offset});
}
