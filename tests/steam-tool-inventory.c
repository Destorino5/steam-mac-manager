// Exercise only NotProton's on-disk tool inventory, with the released test stubs.
// The unused original test main also exercises its obsolete stock-file cleanup.
static void remove_unlisted_tools(const char *unused) { (void)unused; }
#define main upstream_compatcheck_main
#include "dylib/tests/compatcheck.c"
#undef main

int main(int argc, char **argv) {
    tool_entry_t pro;
    char pin[] = "smm-proton-protium-0.7.0\t-\tprotium\tSMM Protium 0.7.0\t-";
    char latest[] = "smm-proton-protium-latest\t-\tprotium\tSMM Protium Latest\t-";
    char wrong[] = "smm-proton-protium-latest\t-\thadron\tSMM Protium Latest\t-";
    if (!parse_tool_line(pin, &pro) || strcmp(pro.flavor, "protium") || pro.build[0] ||
        !parse_tool_line(latest, &pro) || parse_tool_line(wrong, &pro)) return 8;
    if (argc < 8) return 2;
    int bridgeplay_count = atoi(argv[3]);
    int first_cross = 4 + bridgeplay_count;
    if (bridgeplay_count < 0 || first_cross > argc || (argc - first_cross) % 4 != 0) return 2;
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
    int found = 0;
    const char *prefix = "smm-proton-bridgeplay-";
    for (int i = 0; i < g_tool_count; i++)
        if (!strncmp(g_tools[i].name, prefix, strlen(prefix))) found++;
    if (found != bridgeplay_count) return 6;
    for (int i = 4; i < first_cross; i++)
        if (!listed_tool(argv[i])) return 7;
    for (int i = first_cross; i < argc; i += 4) {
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
    puts("PASS SMM provider only registered its inventory, selected Hadron Latest and loaded the expected Bridgeplay and CrossOver entries");
    return 0;
}
