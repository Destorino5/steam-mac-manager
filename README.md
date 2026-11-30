# Steam Mac Manager

Choose a Windows runtime in the Mac Steam client and configure each game in **Properties → Compatibility**. Steam Mac Manager uses NotProton's Steam integration for the settings page and registers a separately named Hadron tool. The manager can be closed during play.

## First testing build

The Apple Silicon prototype targets NotProton 1.2.9 and Hadron 0.4.1. Hadron requires macOS 27 or later. Download the arm64 app ZIP from the [testing releases](https://github.com/Destorino5/steam-mac-manager/releases). Extract the app and open it. This testing build is ad-hoc signed. If macOS requires Developer ID verification, you can build the same commit locally with Apple's command-line tools using `sh scripts/package.sh`; the ZIP is in `dist/`.

1. Install the upstream apps into `/Applications` or your user's `Applications` folder. **Runtimes** can check official GitHub releases and download verified packages for NotProton, Hadron, Bridgeplay and Protium. Open the package in Finder to install an upstream app. Bridgeplay and Protium are download-only in this release.
2. Quit Steam with **⌘Q**. If **Status → Steam settings provider** shows Hadron or a changed integration, use **Open NotProton**. In NotProton, use its **Install**, **Update** or **Repair** action for the Steam integration. Enable the CrossOver variants you want there. Return to the manager and click **Refresh local status**. Choose **Register Hadron** once the provider reads **NotProton**. A clean setup may download Hadron's required Steam files from Valve.
3. Reopen Steam. On a test game choose **Properties → Compatibility → Force the use of a specific Steam Play compatibility tool**. Select **Hadron (Steam Mac Manager)**. Its controls appear under **Developer**. Select an installed CrossOver variant to see NotProton's usual controls. The Status window verifies files on disk. The release checklist verifies what Steam displays and what the game actually uses.

### Prefixes and removal

The managed Hadron tool creates a separate Windows prefix at `steamapps/compatdata/<appID>/smm-hadron/pfx` in the game's Steam library. NotProton and existing stock tools keep their original location. Existing Hadron progress may therefore appear only under the default prefix. Use a disposable save for the first switch and the Steam Cloud test. Automatic save transfer, Cloud parity and cross-runtime prefix conversion are outside this alpha's verified behaviour.

**Prefixes** can reveal either directory or make a backup with the game and Steam closed. Each backup is a new folder. To remove integration, switch any affected games to another tool in Steam, quit Steam, then choose **Remove Registration**. This removes the managed Hadron registration and plugin. To return the panel itself to stock Hadron, run Hadron's own **Repair** after removal.

For a CrossOver FEX launch failure, open **Prefixes → Game State → Copy Switch Report** before recovery. It records the FEX module in each prefix and the recent exit codes. **Restore Missing FEX DLL** can restore an absent module from a verified local copy of the same CrossOver build. **Archive Default & Start Fresh** retains both the old Default prefix and its NotProton records, including the log, before the next CrossOver launch creates fresh state. Archives appear in Prefixes and live outside the active app-ID folder under `steamapps/compatdata/smm-default-archives/<appID>`. Local-only saves stay with their original prefix.

## Releases and research

Each version has its own [Mac acceptance checklist](releases/v0.1.0-alpha.3.md). Builds require a checklist matching `VERSION`. The CI job tests the launcher, NotProton's released settings parser, registration and prefix handling before producing an arm64 app. Long-form research and live test reports are retained on the [feature research branch](https://github.com/Destorino5/steam-mac-manager/tree/feature/research-notproton-hadron/research). Use the release tag to reproduce a testing build.
