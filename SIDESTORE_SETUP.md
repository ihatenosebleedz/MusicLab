# SideStore Update Support & Setup Guide

This document records the architecture, source schema, configuration decisions, and implementation progress for enabling automatic update detection in SideStore for **MusicLab**.

---

## 1. Project Specifications

| Attribute | Value | Description |
|---|---|---|
| **App Name** | `MusicLab` | Native iOS client for personal Navidrome / Apple Music pipelines. |
| **App Bundle Identifier** | `com.nbz.MusicLab` | Must remain identical across all releases so SideStore recognizes updates. |
| **Source Identifier** | `com.nbz.musiclab.source` | Unique reverse-DNS identifier for the SideStore source. |
| **Source Display Name** | `MusicLab` | Name displayed in SideStore's "Sources" list. |
| **Source Description** | Personal Navidrome & Apple Music importer for iOS. | App and repository description. |
| **GitHub Repository** | `https://github.com/ihatenosebleedz/MusicLab` | Public repository hosting code, releases, and source manifest. |
| **Hosting Model** | GitHub Master Branch (Raw & Pages) | Hosted directly in the repository for immutable accessibility. |
| **Source JSON URL** | `https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json` | Direct raw URL for SideStore source import. |
| **One-Click SideStore URL** | `sidestore://source?url=https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json` | Deep link allowing instant source addition inside SideStore. |

---

## 2. SideStore Update Mechanism & AltStore Source Rules

SideStore checks for updates using the following logic:
1. **Bundle Identifier Matching**: SideStore matches installed apps against the `bundleIdentifier` field inside the source's `apps` array (`com.nbz.MusicLab`).
2. **Version Sorting**: SideStore expects the `versions` array to be sorted in **descending chronological order** (most recent version at index `0`).
3. **Version Comparison**: SideStore compares the installed app's `CFBundleShortVersionString` against the `version` field of the first item in the source's `versions` array.
4. **Triggering "Update Available"**: If the source's `version` is newer than the installed version, SideStore displays an **Update** button next to the app in the "My Apps" tab and inside the source view.
5. **Download & Resigning**: Tapping **Update** downloads the `.ipa` from `downloadURL`, resigns it using the user's active Apple ID certificate, and installs it in place without data loss.

---

## 3. Implementation Progress

- [x] **Stage 1: Documentation & Version Metadata Hardening**
  - Inspected bundle ID, versioning, build pipeline, and published release `v1.0.0`.
  - Added explicit `<key>CFBundleIdentifier</key>`, `<key>CFBundleShortVersionString</key>`, and `<key>CFBundleVersion</key>` to `MusicLab/Resources/Info.plist`.
  - Initialized `SIDESTORE_SETUP.md` with architectural decisions.
- [x] **Stage 2: AltStore / SideStore Source JSON Manifest**
  - Created `community-source.json` adhering to the AltStore/SideStore specification.
  - Linked `source.json` and mirrored in `docs/community-source.json` for maximum compatibility (raw GitHub & Pages).
  - Configured app listing with `bundleIdentifier: com.nbz.MusicLab`.
  - Recorded initial release `1.0.0` with exact byte size (`1,071,246`), download URL, and release notes.
  - Verified descending chronological order requirement for versions.
- [x] **Stage 3: Local Release Automation**
  - Implemented `scripts/update_metadata.py` to deterministically update `CFBundleShortVersionString`, increment `CFBundleVersion`, and prepend release objects to `community-source.json` and `docs/community-source.json`.
  - Implemented `scripts/release.sh` to automate app build (`xtool dev build`), IPA packaging, file size calculation, git commit, git tagging, git push, and GitHub Release publication (`gh release create`).
  - Added `--dry-run` and `--skip-build` options and verified execution with a dry-run test.
- [x] **Stage 4: Documentation & SideStore Verification Guide**
  - Updated `README.md` with 1-tap `sidestore://source?url=...` install badge, manual source URL, and update capabilities.
  - Documented end-user setup steps and maintainer release procedures.
  - Verified local build, metadata updates, JSON schema compliance, and version sorting.

---

## 4. End-User SideStore Instructions

### Method A: One-Tap Installation (On iOS Device)
Tap this link or button on your iPhone to directly add the source to SideStore:
👉 **[Add MusicLab to SideStore](sidestore://source?url=https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json)**

### Method B: Manual Source Configuration
1. Open **SideStore** on your iOS device.
2. Navigate to the **Sources** tab.
3. Tap the **(+)** button in the top corner.
4. Paste the source URL:
   ```text
   https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json
   ```
5. Tap **Add**. MusicLab will appear with icon, metadata, and version `1.0.0`.
6. Tap **Free** / **Install** to download and resign with your Apple ID certificate.

### Receiving Updates
Whenever a new version is released:
1. Open SideStore and pull down to refresh the **Sources** or **My Apps** tab.
2. SideStore detects the newer semantic version and displays an **Update** button next to MusicLab.
3. Tap **Update** — SideStore downloads the new IPA directly from GitHub Releases, resigns it, and upgrades the app in place.

---

## 5. Maintainer Workflow: Publishing Future Updates

To publish a new version (for example, `1.0.1`):

```bash
# Basic release:
./scripts/release.sh 1.0.1 -m "Add new features and bug fixes"

# Or previewing without git commit or pushing:
./scripts/release.sh 1.0.1 --dry-run -m "Test release"

# Or if you already have a built IPA:
./scripts/release.sh 1.0.1 --skip-build -m "Release notes"
```

### What `./scripts/release.sh` Does Automatically:
1. Compiles the iOS app bundle using `xtool dev build` in `MusicLab/`.
2. Packages `MusicLab.app` into `Builds/MusicLab.ipa`.
3. Measures the exact file size (in bytes) of `Builds/MusicLab.ipa`.
4. Updates `CFBundleShortVersionString` and increments `CFBundleVersion` in `MusicLab/Resources/Info.plist`.
5. Updates `community-source.json` and `docs/community-source.json`:
   - Prepends the new version entry at index `0` of the `versions` array.
   - Sets the date to current ISO date (`YYYY-MM-DD`).
   - Updates legacy AltStore properties (`version`, `versionDate`, `versionDescription`, `downloadURL`, `size`).
6. Commits modified files (`chore(release): v1.0.1`).
7. Creates git tag `v1.0.1`.
8. Pushes master branch and tag to GitHub.
9. Publishes the GitHub Release via `gh release create` and attaches `Builds/MusicLab.ipa`.

---

## 6. Verification and Testing Summary

The following checks have been executed and verified:
- [x] **Bundle Identifier Match**: Confirmed `com.nbz.MusicLab` matches between `xtool.yml`, `Info.plist`, compiled app, existing release `v1.0.0`, and `community-source.json`.
- [x] **Info.plist Validation**: Validated `MusicLab/Resources/Info.plist` with Python's plist parser to ensure XML structure integrity.
- [x] **JSON Schema Compliance**: Validated `community-source.json` against SideStore source schema specifications (required fields: `name`, `identifier`, `apps`, `versions`, `downloadURL`, `size`, `date`).
- [x] **Version Order Validation**: Tested and confirmed automated updater prepends new versions to guarantee newer versions always appear before older versions.
- [x] **Local Release Pipeline Dry-Run**: Executed `./scripts/release.sh 1.0.1 --skip-build --dry-run` to confirm size computation, metadata manipulation, and file synchronization work cleanly without errors.
  - Implement `scripts/release.sh` to bump version in `Info.plist`, build unsigned IPA via `xtool`, prepend new release entry to `community-source.json`, and publish to GitHub via `gh release create`.
- [x] **Stage 4: Documentation & SideStore Verification Guide**
  - Updated `README.md` with 1-tap `sidestore://source?url=...` install badge, manual source URL, and update capabilities.
  - Documented end-user setup steps and maintainer release procedures.
  - Verified local build, metadata updates, JSON schema compliance, and version sorting.

---

## 4. End-User SideStore Instructions

### Method A: One-Tap Installation (On iOS Device)
Tap this link or button on your iPhone to directly add the source to SideStore:
👉 **[Add MusicLab to SideStore](sidestore://source?url=https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json)**

### Method B: Manual Source Configuration
1. Open **SideStore** on your iOS device.
2. Navigate to the **Sources** tab.
3. Tap the **(+)** button in the top corner.
4. Paste the source URL:
   ```text
   https://raw.githubusercontent.com/ihatenosebleedz/MusicLab/master/community-source.json
   ```
5. Tap **Add**. MusicLab will appear with icon, metadata, and version `1.0.0`.
6. Tap **Free** / **Install** to download and resign with your Apple ID certificate.

### Receiving Updates
Whenever a new version is released:
1. Open SideStore and pull down to refresh the **Sources** or **My Apps** tab.
2. SideStore detects the newer semantic version and displays an **Update** button next to MusicLab.
3. Tap **Update** — SideStore downloads the new IPA directly from GitHub Releases, resigns it, and upgrades the app in place.

---

## 5. Maintainer Workflow: Publishing Future Updates

To publish a new version (for example, `1.0.1`):

```bash
# Basic release:
./scripts/release.sh 1.0.1 -m "Add new features and bug fixes"

# Or previewing without git commit or pushing:
./scripts/release.sh 1.0.1 --dry-run -m "Test release"

# Or if you already have a built IPA:
./scripts/release.sh 1.0.1 --skip-build -m "Release notes"
```

### What `./scripts/release.sh` Does Automatically:
1. Compiles the iOS app bundle using `xtool dev build` in `MusicLab/`.
2. Packages `MusicLab.app` into `Builds/MusicLab.ipa`.
3. Measures the exact file size (in bytes) of `Builds/MusicLab.ipa`.
4. Updates `CFBundleShortVersionString` and increments `CFBundleVersion` in `MusicLab/Resources/Info.plist`.
5. Updates `community-source.json` and `docs/community-source.json`:
   - Prepends the new version entry at index `0` of the `versions` array.
   - Sets the date to current ISO date (`YYYY-MM-DD`).
   - Updates legacy AltStore properties (`version`, `versionDate`, `versionDescription`, `downloadURL`, `size`).
6. Commits modified files (`chore(release): v1.0.1`).
7. Creates git tag `v1.0.1`.
8. Pushes master branch and tag to GitHub.
9. Publishes the GitHub Release via `gh release create` and attaches `Builds/MusicLab.ipa`.

---

## 6. Verification and Testing Summary

The following checks have been executed and verified:
- [x] **Bundle Identifier Match**: Confirmed `com.nbz.MusicLab` matches between `xtool.yml`, `Info.plist`, compiled app, existing release `v1.0.0`, and `community-source.json`.
- [x] **Info.plist Validation**: Validated `MusicLab/Resources/Info.plist` with Python's plist parser to ensure XML structure integrity.
- [x] **JSON Schema Compliance**: Validated `community-source.json` against SideStore source schema specifications (required fields: `name`, `identifier`, `apps`, `versions`, `downloadURL`, `size`, `date`).
- [x] **Version Order Validation**: Tested and confirmed automated updater prepends new versions to guarantee newer versions always appear before older versions.
- [x] **Local Release Pipeline Dry-Run**: Executed `./scripts/release.sh 1.0.1 --skip-build --dry-run` to confirm size computation, metadata manipulation, and file synchronization work cleanly without errors.
  - Update `README.md` with SideStore source badges, deep links, and manual source URL.
  - Document update testing workflow and release instructions.
