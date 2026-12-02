This preview tests SMM's signed app updates. The current stable release remains **0.1.0**.

The 0.2.0 preview adds prefixes grouped by game, name/App ID search, library filtering, expandable archives, diagnostic report preview/export and Steam integration health checks. The maintainer's alpha.1 checks passed.

For the update test:

1. Download **SteamMacManager-0.2.0-alpha.2-arm64.zip** below, extract it and place **Steam Mac Manager.app** in **Applications**. If macOS blocks it, use **System Settings → Privacy & Security → Open Anyway**.
2. Once the signed preview feed is active, open **Status → Steam Mac Manager updates**. With preview releases disabled, alpha.3 should not be offered.
3. Enable preview releases and check for updates. Install alpha.3 through SMM and confirm that it relaunches as alpha.3 with your existing settings and game groups.
4. Check again: the same build should not be offered. Automatic-check and download preferences should persist.

**SteamMacManager-0.2.0-alpha.3-arm64.zip** is the update target. Alpha.2 and alpha.3 contain the same compiled app code with different version metadata and app signatures. The target and feed are signed with the maintainer's separate Ed25519 update key. The app itself remains ad-hoc signed, with the initial macOS approval instructions above.

Native compilation, core regressions, importer/source-kit checks and the macOS 27 Hadron, Protium and Bridgeplay runtime checks passed. Real update installation, relaunch and deferral during an SMM disk operation remain the purpose of this preview test.
