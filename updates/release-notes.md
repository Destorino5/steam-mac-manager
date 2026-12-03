Steam Mac Manager 0.2.0 adds built-in app updates, prefixes organised by game, diagnostic reports and storage management.

## Full changelog since 0.1.0

### SMM app updates

- Added **Check for SMM Updates…** to the app menu and update controls to **Status**.
- Added automatic update checks, optional automatic downloads and an opt-in preview channel. Stable releases are the default.
- Integrated Sparkle 2.10.1, with Ed25519 signatures required for both the update feed and app archive. Archive verification happens before extraction.
- Update installation waits for active SMM disk operations to finish, then resumes. SMM also prevents quitting while one of those operations is running.
- SMM updates have their own controls, separate from compatibility-runtime updates.

### Prefixes organised by game

- Grouped live and archived prefixes under each game instead of showing a flat list of tool prefixes.
- Added game names from Steam's local manifests, search by name or app ID, and filtering by Steam library.
- Kept copies of the same game in different libraries separate. Missing or unreadable manifests fall back to the app ID.
- Added an expandable **Archived prefixes** section under each game, retaining the existing reveal, backup, archive, restore and save-sharing actions.

### Diagnostics and Steam integration health

- Added **Diagnostics…** to game cards and **Preview Diagnostic Report…** to Status.
- Reports can be reviewed and edited before copying or saving. A game report includes only the selected game's details.
- Added redaction for personal paths and common credential/account patterns. Reports exclude complete logs, save contents, registry files and environment variables; nothing is uploaded automatically.
- Added a read-only Steam integration health check covering the installed compatibility panel, registered launchers, staged tool choices and save-sharing registration.
- Status now explains when Steam needs setting up again or compatibility tools need syncing after an SMM update or another installer's changes.

### Storage management

- Added a **Storage** page covering cached downloads, runtime versions, game prefixes, shared saves, archives and support files across connected Steam libraries.
- Added search by game name, app ID, runtime or path, plus a **Removable only** filter.
- Added individual **Move to Trash…** actions for cached installers, unused SMM-managed runtime versions and completed prefix archives, with the item name and path shown before confirmation.
- Protected active prefixes, shared-save history, unfinished recovery data, runtimes selected by a game or Steam's default, and the version behind each **Latest** choice.
- Kept CrossOver files shared with NotProton read-only. Runtime removal is unavailable when Steam's compatibility selections cannot be checked.
- Added fresh ownership, file-identity and runtime-use checks before removal. Cleanup requires Steam to be closed.
- Runtime cleanup refreshes Steam's compatibility choices, including retiring removed Hadron version entries.
- Storage measurement skips symbolic-link targets, including Wine's host-drive links. Displayed sizes estimate file contents; APFS sharing/compression can change the space recovered. Space is reclaimed when Finder's Trash is emptied.

### Build and release packaging

- Added versioned update metadata, a publisher-key setup command and local Keychain signing tools.
- Added a SigningKit containing the exact compiled release and pinned Sparkle tools, allowing update signing without rebuilding or transferring a private key.
- Updated the offline MacBuildKit with the updater framework, matching provider/helper inputs and automated checks.
- Improved Mac CI support for native checks on Intel runners while continuing to distribute an Apple Silicon app. Additional official-runtime image checks remain available separately.
- Added regression coverage for game grouping, diagnostic redaction, update handling and metadata, storage accounting and protected cleanup.
- Updated the README with app updates, grouped prefixes, diagnostics and storage instructions, while retaining upstream credits and macOS approval steps.

## Install or upgrade

1. Download **SteamMacManager-0.2.0-arm64.zip**, extract it and move **Steam Mac Manager.app** into **Applications**, replacing your previous copy.
2. If macOS blocks it, open **System Settings → Privacy & Security → Open Anyway**, authenticate and confirm **Open**. The app remains ad-hoc signed and is not Apple-notarized.
3. If Status reports that Steam's integration needs refreshing, quit Steam with **⌘Q**, choose **Sync Steam Compatibility Tools** and reopen Steam.

**Upgrading from 0.1.0 is manual.** Once 0.2.0 is installed, later releases can use the built-in updater. Existing runtime choices, prefixes and save-sharing settings are retained. Users of the signed 0.2.0 previews can check for the stable update in SMM.

The optional **SteamMacManager-0.2.0-MacBuildKit.zip** includes source and prepared build inputs. Extract it and run **Build-for-My-Mac.command** on an Apple Silicon Mac with Apple's Command Line Tools installed. Use the same **Open Anyway** steps if macOS blocks the command.

Supported tools remain **Protium**, **Hadron**, **Bridgeplay WineCX** and **CrossOver via NotProton**. Runtime-specific macOS requirements, setup instructions and upstream credits are in the [README](https://github.com/Destorino5/steam-mac-manager#readme).

**Full source comparison:** [v0.1.0…v0.2.0](https://github.com/Destorino5/steam-mac-manager/compare/v0.1.0...v0.2.0)
