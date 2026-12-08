# LAN Discovery resident agent for Android

## Components

The Android implementation is a shared native Kotlin library:

- `client/android/lan_discovery_agent` — UUID storage, WorkManager scheduling, UDP peer discovery and HTTP heartbeat.
- Phone Vault integration — `MainActivity` exposes the `lan_discovery_agent` MethodChannel; the Flutter screen shows state and provides an enable/pause switch.
- Standalone application — `client/android/lan_discovery_standalone`, built from the same library as a separate APK.

## Runtime model

- A stable UUID is generated once and stored in app-private SharedPreferences.
- WorkManager schedules an initial one-shot job and a periodic job with a 15-minute interval.
- The worker requires network connectivity, then checks whether the device has an IPv4 address inside the configured home subnet.
- Outside the home subnet it does not broadcast or send heartbeats; it records `outside_home_lan`.
- On the home LAN it sends a UDP beacon on port 37654, listens for coordinator-capable peers for up to 10 seconds, and posts a heartbeat to discovered/saved peers on TCP 8766.
- Heartbeat interval is 900 seconds. The server-side OFFLINE timeout is therefore at least 2700 seconds (three intervals).
- Battery <=15% or free storage <=5% changes health status to WARNING.
- No foreground service, permanent wake lock, notification, or battery-optimization exemption is requested.

## Explicit Android limitation

Version 0.1.3 is a peer-only agent: it advertises `coordinator_capable=false` and does not host the HTTP coordinator API. This is intentional for battery and background-execution reasons. Android may defer WorkManager jobs under Doze/OEM power management; force-stop prevents jobs until the user launches the app again. A continuously reachable Android coordinator would require a foreground service and persistent HTTP listener, which is a separate, higher-power operating mode and is not enabled in this implementation.

## Network and trust

The agent is intended only for the trusted home LAN. Default allowed subnet is `192.168.3.0/24`. It uses plain HTTP and unauthenticated UDP/HTTP; no TLS, certificates, account, password, shared token, HMAC or nonce. It does not send data outside the configured subnet. Any device on the trusted LAN may potentially forge a heartbeat; this is an explicit simplicity trade-off.

## Build and compatibility

- Flutter Android app and standalone app share the same Kotlin library.
- Android Gradle Plugin 9.1.0; built-in Kotlin is enabled.
- Kotlin Gradle Plugin is pinned to 2.4.0 through the Kotlin Compose plugin marker so the Flutter tool sees a compatible Kotlin version; KGP is not applied to the app/library modules.
- The legacy Android Gradle DSL compatibility flag remains disabled for the new DSL (`android.newDsl=false`) pending Flutter/AGP migration; Gradle reports deprecation warnings for this setting.
- WorkManager 2.10.5; minSdk 23.
- Debug APKs are generated separately.

From `client`:

- `D:\flutter\bin\flutter.bat analyze`
- `D:\flutter\bin\flutter.bat test`
- `D:\flutter\bin\flutter.bat build apk --debug`

From `client\android`:

- `gradlew.bat :app:assembleDebug :lan_discovery_standalone:assembleDebug`

The Phone Vault and standalone APKs are separate outputs. Physical-device validation on Huawei P60 Pro remains pending while ADB reports no connected device.
