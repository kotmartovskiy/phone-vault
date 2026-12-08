# Roadmap

## Phase 0 — Foundation
- [x] Create repository.
- [x] Define local-first architecture.
- [x] Define Android + Flutter client direction.
- [x] Define server/client separation.
- [x] Initial requirements and security model.
- [ ] Freeze protocol v0.1.
- [ ] Add CI skeleton.

## Phase 1 — Transfer MVP
Definition of Done: one Android device can reliably send a selected file to the server.

- [ ] FastAPI server bootstrap.
- [ ] Device registration.
- [ ] Pairing/authentication.
- [ ] File metadata endpoint.
- [ ] Chunked upload.
- [ ] Resume interrupted upload.
- [ ] SHA-256 verification.
- [ ] Atomic finalization.
- [ ] Transfer queue.
- [ ] Basic Android file picker.
- [ ] Basic desktop connection screen.
- [ ] Integration tests.

## Phase 2 — Automatic backup
- [ ] MediaStore scanner.
- [ ] Downloads/SAF integration.
- [ ] Incremental scan.
- [ ] File fingerprinting.
- [ ] Deduplication.
- [ ] Background sync.
- [ ] Wi-Fi/charging policies.
- [ ] Retry/backoff.
- [ ] Transfer history.
- [ ] Multiple Android devices.

## Phase 3 — Metadata index
- [ ] SQLite schema.
- [ ] EXIF extraction.
- [ ] GPS metadata.
- [ ] Video metadata.
- [ ] Document metadata.
- [ ] Search indexes.
- [ ] Date/size/type/device/GPS filters.
- [ ] Duplicate groups.

## Phase 4 — Preview and desktop UI
- [ ] Photo thumbnails.
- [ ] Photo viewer.
- [ ] Video thumbnails.
- [ ] Video playback.
- [ ] PDF preview.
- [ ] Office document preview strategy.
- [ ] Grid/list views.
- [ ] Selection and batch actions.
- [ ] Copy/Move to archive folders.
- [ ] Safe delete workflow.
- [ ] Transfer progress UI.

## Phase 5 — Archive automation
- [ ] Rule-based destination folders.
- [ ] Templates such as Photos/YYYY/MM.
- [ ] Import profiles.
- [ ] Conflict policies.
- [ ] Duplicate handling policies.
- [ ] Dry-run mode.
- [ ] Audit log.

## Phase 6 — SBC / appliance
- [ ] Debian/Ubuntu ARM64 packaging.
- [ ] systemd service.
- [ ] Resource limits.
- [ ] Headless operation.
- [ ] Health endpoint.
- [ ] Database backup/restore.
- [ ] Storage monitoring.
- [ ] Optional LAN Discovery integration.

## Phase 7 — Hardening
- [ ] TLS option.
- [ ] Device revocation.
- [ ] Token rotation.
- [ ] Rate limits.
- [ ] Path traversal tests.
- [ ] Malformed upload tests.
- [ ] Power-loss recovery tests.
- [ ] Large-library performance tests.
- [ ] Security review.

## Non-goals for the first release

- Cloud synchronization.
- Public Internet exposure.
- Social sharing.
- AI photo classification.
- Automatic deletion from phones.
- Full office-suite editing.


## Current implementation status — 2026-10-07

The repository is ahead of the original checkbox roadmap in several areas.

### Verified complete
- Server pairing and bearer-token authentication.
- Device-scoped API access.
- Resumable chunk uploads with offset reconciliation.
- SHA-256 verification and atomic finalization.
- Safe filename handling and upload isolation.
- Custom Flutter file explorer with multi-select, filtering, search and image preview.
- Android Keystore protection for the pairing token.
- Content-hash deduplication: a file already stored for the same device, size and SHA-256 is skipped before upload.
- Server startup migrated to FastAPI lifespan.
- Automated server API suite: 12 tests passing.
- Local development branch and local bare Git mirror created.

### Intentionally not enabled yet
- Automatic background backup.
- Trusted-server discovery/automatic connection.
- MediaStore/SAF incremental background scanner.
- Persistent transfer queue/history.
- Wi-Fi/charging policies and retry scheduling.
- Real-phone validation of resume/deduplication. The phone is not touched during the current development phase.

### Next engineering step
Build the persistent transfer queue and sync-policy layer as a platform-neutral core first. Android background execution will then become an adapter around that core rather than containing transfer logic itself.

- Persistent queue metadata storage using SharedPreferences, with interrupted `running` tasks recovered as `queued`.
- Platform-neutral `SyncPolicy` enforcing trusted-server, network, battery and charging conditions before automatic transfer.
- Platform-neutral `TransferManager` coordinating queue, persistence, policy, deduplication and resumable upload without enabling background execution yet.
- Flutter client suite: 16 tests passing; debug APK rebuilt successfully after queue/policy/manager changes.

### Intentionally not enabled yet
- Automatic background backup.
- Trusted-server discovery/automatic connection.
- MediaStore/SAF incremental background scanner.
- Android WorkManager/foreground transfer adapter.
- Real-phone validation of resume/deduplication. The phone is not touched during the current development phase.

### Next engineering step
Add a platform adapter boundary for network/server discovery and Android background execution. Keep the queue, policy and transfer manager platform-neutral; only then connect automatic sync to a trusted paired server. Real-phone testing remains deferred.


## Incremental implementation — 2026-12-08

### Android share intake
- [x] Add Android Sharesheet handlers for ACTION_SEND and ACTION_SEND_MULTIPLE.
- [x] Stage shared content URIs and shared text in app-private storage.
- [x] Add foreground clipboard capture for text and URI-backed clipboard items.
- [x] Add incoming-items review and explicit upload action in Flutter.
- [x] Reuse existing resumable chunk upload and SHA-256 deduplication/verification.
- [ ] Validate actual Sharesheet behavior, URI grants, clipboard images and multi-file sharing on the Android emulator and a physical phone.

### Multi-destination follow-up
- [ ] Store per-server device IDs and tokens securely using Android Keystore.
- [ ] Add a server profile selector and support one incoming batch to one or multiple selected servers.
- [ ] Add server-defined destination IDs and a folder picker; never accept arbitrary client filesystem paths.
- [ ] Add transfer history and per-destination results for multi-server batches.

Current limitation: this increment uploads to the currently active paired server and that server's existing per-device storage location. Multi-server routing and named destination folders remain unimplemented.


## Multi-server routing increment — 2026-12-08

- [x] Add per-server encrypted token slots backed by Android Keystore.
- [x] Persist server ID, endpoint and paired device ID in separate trusted profiles.
- [x] Verify authenticated server and device identity when selecting a saved computer.
- [x] Migrate first-release single-server credentials into the per-server profile format.
- [x] Add server-defined destination IDs and labels.
- [x] Add destination selection to the Android upload UI.
- [x] Route resumable uploads and deduplication to the selected destination.
- [x] Migrate existing database rows to the legacy device destination.
- [x] Add server allowlist, path traversal and destination-scoped deduplication tests.
- [ ] Configure named destination folders on each actual computer and validate them against its real filesystem.
- [x] Add multi-select fan-out to several computers in one action, with independent results and retry state.
- [ ] Validate pairing and switching among at least two live servers on a physical Android device.

Configuration note: each server administrator must set PHONE_VAULT_DESTINATIONS to the relative folders they explicitly want to expose. The Android app cannot browse arbitrary remote filesystem paths.

### Multi-computer batch delivery — implementation increment
- [x] Select multiple saved computers in one incoming-batch workflow.
- [x] Re-verify server ID and paired device ID independently for every target before upload.
- [x] Select an independent allowlisted destination folder for every target.
- [x] Track per-target progress and partial/failure results.
- [x] Retain staged files until every selected target has completed; retry completed targets via destination-scoped deduplication.
- [x] Persist staged incoming-file metadata and restore still-existing files after app process restart.
- [x] Verify Android emulator fan-out to two independent live server instances, including per-server destinations.
- [x] Verify partial failure retains staged files and completed-target state is recoverable through server-side deduplication after restart.
- [ ] Verify fan-out on a physical Android phone.

Current validation boundary: Android emulator fan-out was exercised against two isolated live FastAPI instances on Lenovo. Distinct shared text files reached both configured destinations; stopping one target produced an independent failure while the other completed. A process-restart test exposed loss of the staged incoming list; this was fixed by persisting and restoring the staged-file manifest. Physical Android validation remains outstanding.

### Timestamped transfer directories
- [x] Create one server-side timestamped subfolder per transfer batch and destination.
- [x] Keep all files from one batch together; create a separate folder for a later batch.
- [x] Scope resumable uploads and deduplication to the batch.
- [x] Persist batch associations on Android so retries after app restart retain the original folder.
- [x] Preserve legacy API behavior for clients that omit batch_id.
- [ ] Verify on two live target computers and a physical Android device.
