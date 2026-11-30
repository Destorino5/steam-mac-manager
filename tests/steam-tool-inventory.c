// Exercise only NotProton's on-disk tool inventory, with the released test stubs.
#define main upstream_compatcheck_main
#include "dylib/tests/compatcheck.c"
#undef main

int main(int argc, char **argv) {
    if (argc < 6 || (argc - 3) % 3 != 0) return 2;
    const char *names[32], *builds[32], *archs[32], *fex[16];
    // Initialise the fixture's empty default profile before loading our own.
    np_compat_tool_builds(names, builds, archs, 32);
    if (np_compat_load_tool_list(argv[1], argv[2]) < 1 || np_compat_adopt_tools(argv[2]) < 1) return 3;
    size_t count = np_compat_tool_builds(names, builds, archs, 32);
    size_t fex_count = np_compat_fex_tools(fex, 16);
    for (int i = 3; i < argc; i += 3) {
        const char *alias = argv[i], *build = argv[i+1], *arch = argv[i+2];
        int match = 0, arm = 0;
        for (size_t j = 0; j < count; j++)
            if (!strcmp(alias, names[j]) && !strcmp(build, builds[j]) && !strcmp(arch, archs[j])) match++;
        for (size_t j = 0; j < fex_count; j++)
            if (!strcmp(alias, fex[j])) arm++;
        if (match != 1 || arm != (!strcmp(arch, "aarch64"))) {
            fprintf(stderr, "Incorrect panel metadata for %s (%s, %s)\n", alias, build, arch);
            return 1;
        }
    }
    puts("PASS released NotProton discovered the SMM manifests with the exact CrossOver build and translator for the Steam panel");
    return 0;
}
