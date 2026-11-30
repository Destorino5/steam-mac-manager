// Exercise only NotProton's on-disk tool inventory, with the released test stubs.
// The unused original test main also exercises its obsolete stock-file cleanup.
static void remove_unlisted_tools(const char *unused) { (void)unused; }
#define main upstream_compatcheck_main
#include "dylib/tests/compatcheck.c"
#undef main

int main(int argc, char **argv) {
    if (argc < 7 || (argc - 3) % 4 != 0) return 2;
    const char *names[32], *builds[32], *archs[32], *fex[16];
    // Initialise the fixture's empty default profile before loading our own.
    np_compat_tool_builds(names, builds, archs, 32);
    if (np_compat_load_tool_list(argv[1], argv[2]) < 1) return 3;
    if (strcmp(np_compat_fallback_tool_name(), "smm-proton-hadron-latest") ||
        !np_compat_runs_tool("'/Users/test/Steam Mac Manager/compatibilitytools.d/smm-proton-hadron-latest'/run waitforexitandrun game.exe") ||
        np_compat_runs_tool("'/Users/test/Steam/compatibilitytools.d/notproton'/run waitforexitandrun game.exe")) return 4;
    if (np_compat_ensure_tool_manifest() != 0) return 5;
    size_t count = np_compat_tool_builds(names, builds, archs, 32);
    size_t fex_count = np_compat_fex_tools(fex, 16);
    for (int i = 3; i < argc; i += 4) {
        const char *alias = argv[i], *build = argv[i+1], *arch = argv[i+2];
        int match = 0, arm = 0;
        for (size_t j = 0; j < count; j++)
            if (!strcmp(alias, names[j]) && !strcmp(build, builds[j]) && !strcmp(arch, archs[j])) match++;
        for (size_t j = 0; j < fex_count; j++)
            if (!strcmp(alias, fex[j])) arm++;
        if (match != 1 || arm != (!strcmp(arch, "aarch64")) || strcmp(smm_compat_plugin_source(alias), argv[i+3])) {
            fprintf(stderr, "Incorrect panel metadata for %s (%s, %s)\n", alias, build, arch);
            return 1;
        }
    }
    puts("PASS SMM provider only registered its inventory, selected Hadron Latest and distinguished each CrossOver translator");
    return 0;
}
