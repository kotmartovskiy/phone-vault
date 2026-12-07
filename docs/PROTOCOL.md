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
