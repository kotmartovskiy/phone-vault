# Protocol

Initial principles:
- REST/HTTPS control plane.
- Resumable chunked file transfer.
- Explicit upload session state.
- Idempotent operations where practical.
- API versioning under /api/v1/.
- Server is authoritative for stored-file state.

This document will become the canonical protocol contract before Phase 1 implementation is frozen.


## Server identity, pairing and destinations

- GET /api/v1/identity returns the unauthenticated stable server_id and API version. This is discovery metadata only; it does not authenticate a server.
- POST /api/v1/devices/pair issues an independent device identity and bearer token on each server.
- The Android client stores one token per server_id, encrypted with an Android Keystore AES-GCM key. A trusted profile binds server ID, endpoint and device ID.
- GET /api/v1/session verifies the authenticated server and device identity before the client uses a saved profile.
- GET /api/v1/destinations returns the authenticated server's allowlisted destination IDs and labels.
- Upload create/resume requests carry destination_id; omitted values default to device for backward compatibility.
- File deduplication is scoped to the destination ID. The same bytes may intentionally be sent to a second destination.
- Destination IDs are server-defined. Client-supplied absolute paths are never accepted.

## Timestamped transfer batches

- Every new Android upload flow generates one opaque 128-bit batch_id per target computer and destination.
- The server binds a batch ID to the authenticated device and destination; it cannot be reused by another device or for another destination.
- The server creates one subdirectory beneath the selected allowlisted destination when the batch is first checked or uploaded.
- Directory format is YYYY-MM-DD_HH-MM-SS_<8-hex-suffix>, using the receiving server's local time. The suffix prevents collisions for batches created within the same second.
- All files in the same transfer batch are stored in that subdirectory. A different transfer creates a different directory.
- Resumable upload and deduplication are scoped to the batch as well as the destination. The Android client persists per-staged-file batch associations so interrupted batches keep their folder after app restart.
- Legacy API clients that omit batch_id retain the pre-batch destination behavior.


## LAN Discovery heartbeat

The Android resident module uses the separate LAN Discovery agent protocol, not the Phone Vault upload/session protocol:

- UDP beacon: port 37654.
- Heartbeat: unauthenticated HTTP POST /v1/heartbeat to coordinator-capable peers on TCP 8766.
- Device identity: stable app-private UUID; IP is a current address, not identity.
- Android cadence: 900 seconds; server OFFLINE threshold is at least 2700 seconds.
- Android advertises coordinator_capable=false in this release and does not host the coordinator API.
- Traffic is restricted to the configured home subnet; no TLS or shared credential is used.

See [LAN Discovery Android agent](LAN_DISCOVERY_AGENT.md) for the runtime and power-management constraints.
