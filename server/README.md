# Server

Initial target: Python 3.11+ and FastAPI.

## Run

The server is platform-neutral and uses `pathlib`; it does not depend on Windows-specific paths. By default, runtime data is stored in `runtime/` next to the server project. Override it with `PHONE_VAULT_ROOT`.

Example:

```text
PHONE_VAULT_ROOT=/path/to/phone-vault-runtime uvicorn app.main:app --host 0.0.0.0 --port 8766
```

On Windows PowerShell:

```text
$env:PHONE_VAULT_ROOT='D:\\phone-vault-runtime'
python -m uvicorn app.main:app --host 0.0.0.0 --port 8766
```

The application itself only relies on the configured runtime root. The HTTP host and port are deployment settings supplied to Uvicorn.

Planned modules:
- API and authentication
- upload/session manager
- storage manager
- metadata extractor
- index/database
- preview worker
- search/filter service
- archive operations

First executable milestone: one-file upload with verification and indexing.


## Server-side destination folders

The server exposes a destination allowlist at GET /api/v1/destinations. The default destination ID "device" preserves the existing layout under runtime/storage/devices/<device-id>/.

Additional destinations are configured by the server administrator through PHONE_VAULT_DESTINATIONS, a JSON object whose keys are stable destination IDs and whose values contain a display name and a relative path below the configured storage directory.

PowerShell example:
$env:PHONE_VAULT_DESTINATIONS='{"eng":{"name":"ENG inbox","path":"ENG"},"work":{"name":"Work files","path":"Work"},"archive":{"name":"Archive","path":"Archive"}}'

Linux example:
export PHONE_VAULT_DESTINATIONS='{"eng":{"name":"ENG inbox","path":"ENG"},"work":{"name":"Work files","path":"Work"},"archive":{"name":"Archive","path":"Archive"}}'

Configured paths are resolved beneath PHONE_VAULT_ROOT/storage; absolute paths and .. traversal are rejected. The Android client receives only destination IDs and display names. It cannot submit an arbitrary filesystem path. Restart the server after changing the environment variable.
