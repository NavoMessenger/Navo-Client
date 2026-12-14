# Public client build repository

Use the export command to create a fresh client-only build snapshot from a
reviewed commit. Initialize a new Git repository from the extracted files before
publishing it. The export contains no Git history or local files.

```sh
mkdir -p dist
python3 scripts/export-public-build.py dist/navo-public-build.tar.gz
```

The snapshot includes the client, four platform projects, runtime assets, vendored
Flutter packages and their notices, native build patches, release workflows, and
client tests used by CI. It excludes the backend and database seeds, admin panel,
website, store submission material, screenshots, build caches, and machine-local
files. The badge cross-service test and website check run in the full project,
where their backend and site inputs are present.

## Sync the public client repository

The local remote `navo-test` points to [Navo-Client](https://github.com/NavoMessenger/Navo-Client).
Commit the development changes locally, then use the same filter to preview
and publish build-only trees to the existing build remote.

```sh
python3 scripts/export-public-build.py --sync navo-test
python3 scripts/export-public-build.py --sync navo-test --push
```

The sync updates `main` and `release` together with ordinary fast-forward
pushes. Each snapshot uses the corresponding remote branch tip as its parent.
This keeps the full local development history and excluded files off future
uploads while retaining the repository's existing Secrets and environments.
Use the sync command for this remote. Pushing a full development branch
directly could upload its contents and history. In the original development
checkout, the local pre-push hook enforces the build filter for `navo-test`.
A new checkout does not install that hook automatically.

If the target repository already contains full project commits, these remain
reachable in its history. Keep such a repository private. A public repository
should start from the clean archive with fresh history.

Set signing credentials and build configuration in the new repository's GitHub
Secrets. Follow the [build guide](BUILD.md) for the required names. The Flutter
client's Firebase options and public client identifiers are build inputs.
The AI settings can use an account's own API key with the NVIDIA preset or another
OpenAI-compatible provider. An explicitly configured deployment key also enables
the built-in NVIDIA mode and is embedded in the binary.

Review the exported tree before publishing. The full development repository
contains historical credentials and internal material. Revoke or rotate any old
credentials that were checked in and keep the full Git history private.
