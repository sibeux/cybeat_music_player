# AGENTS.md

Mandatory guidelines for all AI agents and contributors modifying the `cybeat_music_player` repository.

## 1. Versioning (Single Source of Truth: `pubspec.yaml`)

- **Do not rely on `github.run_number`** for `versionCode` / `build-number`. Local, staging, and production builds all read the version directly from `pubspec.yaml`:
  ```yaml
  version: <major>.<minor>.<patch>+<build_number>
  ```
- **Always increment `<build_number>` (+1)** on **every application code change** (feature, bugfix, or refactor) that will be built or released, so new APKs can be installed directly over existing Android installations without hitting `INSTALL_FAILED_VERSION_DOWNGRADE`.
- Follow SemVer rules for `<major>.<minor>.<patch>`:
  - `patch` (+1): bug fixes or small changes (e.g., `2.0.0+31` → `2.0.1+32`).
  - `minor` (+1, reset `patch` to `0`): backwards-compatible new features (e.g., `2.0.0+31` → `2.1.0+32`).
  - `major` (+1, reset `minor` and `patch` to `0`): major / breaking changes.
- **Note**: `<build_number>` must never be reset to `1`, even when `major`, `minor`, or `patch` changes.
- Changes that **only** touch documentation (`*.md`) or comments do not require a version bump unless explicitly requested.

## 2. Android Release Signing

- Release builds use the permanent keystore loaded from `android/key.properties` (see `docs/ANDROID_RELEASE_SIGNING.md`).
- **Never** commit `*.jks`, `*.keystore`, or `key.properties` files to Git.
- Do not change release `signingConfig` back to hardcoding `signingConfigs.debug` without keeping the `key.properties` config.

## 3. Verification Before Finishing

- Run `flutter analyze` on all modified files and ensure there are no new errors or warnings.
- Ensure authenticated API requests use `DioClient().dio` (not raw `http.get`/`http.post`) so Bearer token attachment and automatic token refresh work properly.
