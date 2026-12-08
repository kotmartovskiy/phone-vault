import 'package:flutter/services.dart';

class LanDiscoveryAgentStatus {
  final bool enabled;
  final String agentUuid;
  final String name;
  final String lastStatus;
  final int lastRunEpoch;
  final String lastIp;
  final int peerCount;
  final String coordinatorName;
  final String lastError;

  const LanDiscoveryAgentStatus({
    required this.enabled,
    required this.agentUuid,
    required this.name,
    required this.lastStatus,
    required this.lastRunEpoch,
    required this.lastIp,
    required this.peerCount,
    required this.coordinatorName,
    required this.lastError,
  });

  factory LanDiscoveryAgentStatus.fromMap(Map<String, dynamic> value) {
    return LanDiscoveryAgentStatus(
      enabled: value['enabled'] == true,
      agentUuid: value['agentUuid'] as String? ?? '',
      name: value['name'] as String? ?? '',
      lastStatus: value['lastStatus'] as String? ?? 'not_run',
      lastRunEpoch: (value['lastRunEpoch'] as num?)?.toInt() ?? 0,
      lastIp: value['lastIp'] as String? ?? '',
      peerCount: (value['peerCount'] as num?)?.toInt() ?? 0,
      coordinatorName: value['coordinatorName'] as String? ?? '',
      lastError: value['lastError'] as String? ?? '',
    );
  }
}

class LanDiscoveryAgent {
  static const MethodChannel _channel = MethodChannel('lan_discovery_agent');

  Future<LanDiscoveryAgentStatus> status() async {
    final value =
        await _channel.invokeMapMethod<String, dynamic>('status') ?? {};
    return LanDiscoveryAgentStatus.fromMap(value);
  }

  Future<LanDiscoveryAgentStatus> start({
    required String name,
    List<String> allowedSubnets = const ['192.168.3.0/24'],
  }) async {
    final value = await _channel.invokeMapMethod<String, dynamic>(
          'start',
          {'name': name, 'allowedSubnets': allowedSubnets},
        ) ??
        {};
    return LanDiscoveryAgentStatus.fromMap(value);
  }

  Future<LanDiscoveryAgentStatus> stop() async {
    final value = await _channel.invokeMapMethod<String, dynamic>('stop') ?? {};
    return LanDiscoveryAgentStatus.fromMap(value);
  }
}
