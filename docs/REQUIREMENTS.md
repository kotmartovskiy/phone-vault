# Functional Requirements

FR-001 Device pairing: a new Android device can pair with a server using a short-lived pairing flow.

FR-002 Manual transfer: the user can select one or more files and transfer them to the server.

FR-003 Automatic transfer: the user can configure Camera, Pictures, Movies, Downloads and Documents for automatic backup.

FR-004 Resume: interrupted transfers resume without restarting already verified chunks.

FR-005 Integrity: the server verifies completed files before exposing them as complete.

FR-006 Deduplication: repeated synchronization does not create unnecessary duplicate files.

FR-007 Index: every accepted file receives an index record.

FR-008 Search: the desktop UI can filter by date, size, extension/MIME, device and GPS.

FR-009 Preview: image, video and supported document previews are available.

FR-010 Archive operations: the user can Copy or Move selected files to configured computer folders.

FR-011 Safety: automatic backup never deletes the source file on the phone.

FR-012 Multi-device: multiple phones can share one server while preserving device identity.

FR-013 Offline operation: the server remains usable without Internet access.

FR-014 Audit: transfer and destructive archive operations are logged.

Non-functional requirements:
- Local-first.
- No mandatory cloud dependency.
- Works on modest ARM Linux hardware.
- Recoverable after process restart and power interruption.
- Large files are streamed/chunked rather than loaded into memory.
- API versioning from the first public protocol.


## Manual Android intake (2026-12-08)

- The Android app MUST appear as a target for single and multiple shared files, photos and text where the source app exposes a content URI or text payload.
- The app MUST copy granted shared content into app-private staging before upload; it MUST NOT move or delete the source.
- The app MUST support foreground, user-triggered clipboard capture for text and URI-backed content exposed by Android.
- Sharing or clipboard capture MUST NOT trigger an upload without an explicit user action.
- Interrupted transfers MUST retain the staged copy for retry; staged copies may be deleted only after confirmed completion or confirmed server-side deduplication.
- Background clipboard monitoring is explicitly out of scope.
- Multi-server routing requires per-server device identity and credentials stored using Android Keystore, plus an explicit server selector.
- Destination folder selection MUST use server-defined destination IDs/allowlists; the client MUST NOT submit arbitrary filesystem paths.


## Multi-server profiles and destination routing (2026-12-08)

- The client MUST support multiple independently paired servers.
- Each server profile MUST bind stable server ID, stored endpoint and the device ID issued by that server.
- Each server bearer token MUST be stored separately and encrypted using Android Keystore; tokens MUST NOT be stored in SharedPreferences as plaintext.
- Before using a saved profile, the client MUST authenticate and verify both server ID and device ID. Discovery results MUST NOT silently overwrite a trusted endpoint.
- The client MUST show the user a selectable list of saved destination computers.
- The server MUST publish a destination allowlist with stable IDs and display labels.
- Upload requests MUST select a server-defined destination ID, never a client-supplied filesystem path.
- Destination paths MUST remain beneath the configured server storage root after canonicalization.
- Deduplication MUST be destination-scoped so sending to a second folder is not skipped because the same bytes exist elsewhere.
- Existing uploads without destination IDs MUST migrate to the legacy device destination.

FR-015 Timestamped transfer grouping: each new transfer batch MUST be stored in a dedicated subdirectory beneath the selected destination. The directory name MUST contain the receiving computer's local date and time; all files in that batch MUST share the same directory. Interrupted uploads MUST resume into the same batch directory. A separate transfer MUST receive a separate directory. Legacy files and pre-batch API clients MUST remain accessible.

FR-016 Staged intake recovery: metadata for every app-private staged incoming file MUST be persisted locally. After process restart, the client MUST restore still-existing staged files to the incoming queue, discard stale manifest entries for missing files, and preserve the original per-target batch IDs until all selected targets confirm delivery.


## LAN Discovery resident agent

- Android must run a battery-conscious resident heartbeat independently of the visible Phone Vault screen.
- The implementation uses WorkManager at a 15-minute cadence, a persistent app-private UUID, UDP discovery and plain HTTP heartbeats to the trusted home subnet.
- The agent must not scan storage or duplicate Phone Vault file-index work.
- WorkManager may be deferred by Doze/OEM power management; force-stop prevents execution until the app is opened again.
- The current Android implementation is peer-only and is not coordinator-capable; an always-reachable Android coordinator would require a foreground service and is deferred.
- See [LAN Discovery Android agent](LAN_DISCOVERY_AGENT.md).
