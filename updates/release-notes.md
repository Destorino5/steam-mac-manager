## Steam Mac Manager 0.4.0

Save a game’s compatibility setup as a small JSON file and review it before applying it on another Mac. This release also adds CrossOver Preview 20261223 through NotProton 1.3.3.

### Game Settings

- Open **Prefixes → Game Settings…** next to the game title. Export its selected SMM tool and supported per-game overrides for CrossOver, Hadron, Bridgeplay WineCX or Protium.
- Pinned choices keep the exact tool ID. **Latest** follows the matching family, translator and channel installed on the destination Mac. SMM identifies missing tools and leaves the existing selection in place.
- Review the required tool and changed controls, including resets to defaults. When several local Steam accounts exist, select the account whose launch options to use. The compatibility mapping is shared across accounts.
- SMM checks that Steam is closed, backs up affected Steam settings and checks for changes before writing. It keeps ordinary local arguments. Custom command wrappers that cannot be edited safely stop the import.
- Exports exclude account details, paths, custom commands, plugins, game files, saves and prefixes. Continue using **Save History** to manage save data.

### CrossOver via NotProton

- Updated the Steam integration, importer and verified components to [NotProton 1.3.3](https://github.com/NotProtonNot/NotProton/releases/tag/v1.3.3) by NotProtonNot and contributors. SMM continues checking for compatible upstream updates.
- Added [CrossOver Preview 20261223 for ARM64](https://www.codeweavers.com/preview/download/crossover-preview-arm64-20261223.zip), build 27.0.0.41531. FEX and Rosetta have separate dated and Latest choices. The x86 Preview also supports Rosetta.
- Kept previously imported runtimes separate from the new bridge. Existing games can remain pinned to earlier builds. The standalone NotProton app and its Steam patches remain optional.

### Install or update

1. Use **Check for SMM Updates…** or extract **SteamMacManager-0.4.0-arm64.zip** and move **Steam Mac Manager.app** into Applications. If macOS blocks first launch, go to **System Settings → Privacy & Security → Open Anyway**.
2. Finish Steam Cloud sync and quit Steam with **⌘Q**. Open SMM and let the Steam tools refresh. Use **Status → Sync Steam Compatibility Tools** if prompted.
3. Select your activated Preview in **Runtimes → CrossOver via NotProton → Add CrossOver App…**. For an existing build, **Update Components** refreshes the launcher. On a first installation, use **Status → Set Up Steam…** after adding a runtime.
4. Reopen Steam and choose the tool in the game’s **Properties → Compatibility**.

[Setup and credits](https://github.com/Destorino5/steam-mac-manager#readme) · [Changes since 0.3.0](https://github.com/Destorino5/steam-mac-manager/compare/v0.3.0...v0.4.0)
