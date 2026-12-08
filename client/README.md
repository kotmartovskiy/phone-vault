# Phone Vault Flutter Client

The Flutter client provides the first safe end-to-end transfer workflow.

## Current MVP

- Connect to a Phone Vault server over the local network.
- Pair a device with an Android Keystore-protected token.
- Browse a custom indexed view of supported shared-storage folders.
- Filter by type, age and filename; multi-select files; preview images.
- Upload files in resumable chunks with SHA-256 verification.
- Detect files already stored for the same device by size + SHA-256 and skip them.
- Show upload progress and allow a safe interruption without modifying the source file.
- Complete the upload through the server API.

## Android LAN Discovery resident agent

The reusable Android module is `android/lan_discovery_agent`; the standalone debug application is `android/lan_discovery_standalone`.

- The agent runs as an Android Foreground Service, not as a 15-minute WorkManager poll.
- Heartbeat target interval: 30 seconds; actual delivery is best-effort and can be delayed by Doze, vendor power management, Wi-Fi loss or VPN policy.
- The service selects a Wi-Fi network whose IPv4 address belongs to the configured allowed subnet and opens coordinator connections on that network. It does not intentionally send LAN heartbeats through the system-default VPN route.
- Coordinator URLs are stored as known peers. The standalone debug app currently seeds the home coordinator `http://192.168.3.235:8766`; the reusable Phone Vault API exposes `LanDiscoveryAgent.addPeer(url)` for application configuration.
- The service starts at app launch and can restart after device boot/package replacement while monitoring remains enabled.
- Android requires a persistent foreground-service notification. The notification is intentionally minimal; the debug UI remains separate from the resident service.
- Health telemetry checks battery and free storage; the network heartbeat is sent every 30 seconds.

### Android compatibility

- Standalone agent: `minSdk 23` (Android 6.0 Marshmallow).
- Phone Vault host application: `minSdk 24` (Android 7.0 Nougat), currently required by the resolved `shared_preferences_android` Flutter plugin.
- The native LAN Discovery library itself is API 23 compatible. Using it inside Phone Vault on Android 6 would require replacing or adapting the host app dependency that currently requires API 24; do not override the dependency manifest blindly.

### Operational limits

A foreground service improves persistence but cannot guarantee a 30-second heartbeat under every Android power policy. Huawei EMUI may require the user to allow background activity/auto-launch and exclude Phone Vault/LAN Discovery from aggressive battery optimization. A VPN that enforces lockdown or disallows LAN split tunneling can prevent binding directly to Wi-Fi; the agent reports that failure rather than silently sending local traffic through the VPN.

## Safety contract

The MVP only reads the selected source file.

It does not:
- delete files on the phone;
- move files on the phone;
- overwrite source files;
- run automatic backup;
- modify the phone library.

## Development

The Android debug APK is built from this directory.

The transport layer is in lib/phone_vault_client.dart. Android MediaStore/SAF background scanning and automatic backup are intentionally deferred to the next phase.

The first real-device test should use a small file, verify size and SHA-256 on the server, and then test interrupted/resumed upload before larger transfers.
