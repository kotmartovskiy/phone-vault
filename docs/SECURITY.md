# Security Model

Phone Vault is intended for a trusted home LAN, but the LAN itself is not treated as a security boundary.

Threats:
- unauthorized LAN client;
- stolen pairing token;
- malicious filename/path;
- forged MIME type;
- corrupted upload;
- malicious preview payload;
- accidental destructive archive operation;
- server exposed beyond the LAN.

Rules:
1. Pairing credentials are short-lived.
2. Devices receive revocable identities.
3. Uploads are written below configured storage roots only.
4. Paths are canonicalized before filesystem access.
5. Uploaded files remain temporary until verification succeeds.
6. Preview generation runs in a controlled worker.
7. Archive Move/Delete operations require explicit authorization.
8. Destructive operations can be disabled globally.
9. TLS should be available.
10. Logs must not contain authentication secrets.

GPS and other sensitive metadata remain local by default and are never sent to third-party services.


## Multi-server credentials and destination boundaries

- Every server issues its own device ID and bearer token; credentials are not reused across servers.
- Android stores each server token encrypted with AES-GCM using an Android Keystore-managed key. SharedPreferences stores only the encrypted token blob; the trusted-server registry stores endpoint, server ID and device ID, never the token.
- Before a saved profile is used, the client authenticates to its stored endpoint and verifies both server_id and device_id. LAN discovery is not allowed to silently replace the endpoint.
- Servers expose only their configured destination IDs. Each configured path must be relative to the server's storage root and is canonicalized before use.
- Arbitrary paths sent by the phone are rejected. A server administrator must explicitly configure a new destination and restart the service.
- Destination-scoped deduplication avoids silently treating an upload to one folder as an upload to every folder.
