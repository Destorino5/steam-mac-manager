## Steam Mac Manager 0.3.0

This release adds Save History and brings CrossOver via NotProton up to date with CrossOver Preview 20261211.

### Save History

- Find a game under **Prefixes**, then choose **Save Sharing → Save History…** on the tool you’re using. The newest backups appear first. Each shows its source tool and date.
- With sharing on, SMM keeps the previous checkpoint when progress changes, even across sessions in a single tool. Repeated backups of the same files from the same tool reuse the existing copy.
- **Back Up [tool] Save Now** creates a local backup even when sharing is off. **Open in Finder** still lets you inspect a backup directly.
- **Restore…** shows the file count, size and affected tools before anything changes. With sharing on it updates the shared checkpoint and existing tool profiles. With sharing off it restores only the tool whose menu you opened.
- SMM keeps the selected backup and saves any different local progress before replacing it. The game lock, Wine checks, file fingerprints and a second check at confirmation protect against concurrent changes.
- Older HoloCure backups are supported. Restoration respects the current Local or LocalLow folder and leaves Steam’s per-folder Cloud markers alone.

### CrossOver via NotProton

- Updated the Steam integration, importer and verified component package to [NotProton 1.3.1](https://github.com/NotProtonNot/NotProton/releases/tag/v1.3.1) by NotProtonNot and contributors. SMM still checks for newer compatible packages.
- Added support for [CrossOver Preview 20261211](https://www.codeweavers.com/preview) build 27.0.0.41428. The ARM64 distribution supplies separate FEX and Rosetta entries. The x86 distribution supplies Rosetta. Each **Latest** follows the newest imported Preview for that translator.
- The Steam Compatibility page shows D3DMetal on supported ARM64 builds and offers Automatic, FEX and CrossArch under CPU Emulation when supported. SMM leaves these builds’ automatic CPU selection to CrossOver.
- The new runtime files live in SMM’s own folder alongside earlier installations. SMM can reuse verified Valve downloads and keeps stock NotProton’s files and older pinned builds in place.
- Retained separate controls for Hadron, Protium and Bridgeplay WineCX. SMM’s launch handling stays scoped to SMM tools. The standalone NotProton app and its Steam setup remain optional.

### Install or update

1. On 0.2.0, use **Check for SMM Updates…**. For a manual install, extract **SteamMacManager-0.3.0-arm64.zip** and move **Steam Mac Manager.app** into **Applications**. The optional **SteamMacManager-0.3.0-MacBuildKit.zip** is for building from source.
2. If macOS blocks the downloaded app, try opening it once, then use **System Settings → Privacy & Security → Open Anyway**. Authenticate and confirm **Open**. The app is ad-hoc signed and has no Apple notarization.
3. Let Steam Cloud finish and quit Steam with **⌘Q**. Open SMM and allow it to refresh the Steam tools. If prompted, use **Status → Sync Steam Compatibility Tools**. For a first installation, add a runtime and choose **Set Up Steam**.
4. To use the new Preview, choose **Runtimes → CrossOver via NotProton → Add CrossOver App…** and select your activated Preview app. Import checks for compatible components automatically. Reopen Steam and choose the desired tool under **Properties → Compatibility**.

Save History covers recognised local save folders, including folders added in SMM. Backups occupy space on the game’s Steam library. Steam Cloud operates separately and may ask you to choose a version after a restore.

[Setup and credits](https://github.com/Destorino5/steam-mac-manager#readme) · [Changes since 0.2.0](https://github.com/Destorino5/steam-mac-manager/compare/v0.2.0...v0.3.0)
