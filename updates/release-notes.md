Steam Mac Manager 0.2.0 adds app updates, clearer game management, diagnostics and storage cleanup.

- **SMM updates:** automatic checks, optional downloads and an opt-in preview channel. Update archives and feeds use the project's Ed25519 update key. Installation waits for active SMM disk operations to finish.
- **Prefixes grouped by game:** game names from local Steam manifests, search by name or app ID, Steam library filtering and archived prefixes under each game.
- **Diagnostics:** review and edit a report before copying or saving it. Personal paths are redacted, and nothing is uploaded automatically. The Status page checks whether Steam's integration needs refreshing.
- **Storage management:** measure caches, runtimes, prefixes and archives across connected libraries. Move individual cached installers, unused managed runtimes and completed prefix archives to Finder's Trash. Selected runtimes, Latest, active prefixes and shared saves are protected. CrossOver files shared with NotProton remain read-only.

### Install or upgrade

Download **SteamMacManager-0.2.0-arm64.zip**, extract it and move **Steam Mac Manager.app** into **Applications**, replacing the previous copy. The first upgrade from 0.1.0 is manual; later releases can use SMM's updater. Runtime choices, prefixes and save-sharing settings are retained.

The app is ad-hoc signed and is not notarized by Apple. If macOS blocks opening it, open **System Settings → Privacy & Security → Open Anyway**, authenticate and confirm **Open**. The same approval may be needed for a downloaded build command. [Installation and usage guide](https://github.com/Destorino5/steam-mac-manager#installation)

If Status reports that Steam's compatibility integration needs refreshing, quit Steam with **⌘Q**, sync the compatibility tools and reopen Steam.

The optional **MacBuildKit.zip** includes the source and prepared build inputs. Extract it and run **Build-for-My-Mac.command** on an Apple Silicon Mac with Apple's Command Line Tools installed.

Supported tools remain Protium, Hadron, Bridgeplay WineCX and CrossOver via NotProton. Their individual macOS requirements and upstream credits are in the README.
