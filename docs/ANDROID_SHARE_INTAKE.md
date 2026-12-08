# Android share intake

## Scope

Phone Vault can receive user-selected content through Android's standard Sharesheet and stage it inside the app's private storage before upload. This is a manual, user-initiated path; it does not replace the background backup pipeline.

## Supported input paths

- Android `ACTION_SEND` and `ACTION_SEND_MULTIPLE` intents for shared content URIs.
- Text shared by another application; text is staged as a UTF-8 `.txt` file.
- Foreground clipboard capture through the app UI, including clipboard text and URI-backed items when the Android clipboard exposes them.
- Incoming items are copied into the app-private `files/shared-inbox` directory. The source item on the phone is not modified.
- The user reviews the incoming list and explicitly starts upload.

## Transfer behavior

- Existing Phone Vault upload protocol is reused: resumable chunks, SHA-256 verification and server-side atomic finalization.
- Staged copies are removed only after the client observes successful completion or a confirmed duplicate.
- An interrupted upload leaves the staged copy available for retry.
- Removing an item from the visible list is not intended to delete the original shared source.

## Current limitations

- The current client UI still uses its active single server connection. Multi-server credential profiles and destination selection are a separate next increment.
- The server currently stores uploads in its configured per-device storage area; named destination folders are not yet exposed as user-selectable server-side destinations.
- Clipboard access is foreground-only. Android does not permit reliable silent background clipboard monitoring.
- ADB/emulator validation of real Sharesheet intents and URI grants is still required; Flutter static analysis and Dart tests do not prove Android intent behavior.

## Security notes

- The Android app copies shared content through ContentResolver into app-private storage; it does not request broad filesystem access for this feature.
- No clipboard content is read automatically in the background.
- No file is uploaded merely because it was shared; the user must press the upload action.
- The original file/photo is never moved or deleted by the intake path.
