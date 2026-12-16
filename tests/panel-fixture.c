// Extend the upstream test emitter with one command that reads our real plugin file.
#define main upstream_panel_main
#include "dylib/tests/panel-behavior/emit.c"
#undef main

// Native inventory tests verify these source IDs against the published TSV.
const char *smm_compat_plugin_source(const char *name) {
    if (!strcmp(name, "smm-proton-cx-fex-preview-latest")) return "notproton-fex-41303";
    if (!strcmp(name, "smm-proton-cx-rosetta-preview-latest")) return "notproton-rosetta-41303";
    return "";
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "read-plugin")) {
        char *ready = NULL, *rows = NULL;
        np_refused_t why = {0};
        if (!feat_rows(argv[2], &ready, &rows, &why)) return 1;
        puts(ready);
        puts(rows);
        free(ready);
        free(rows);
        return 0;
    }
    return upstream_panel_main(argc, argv);
}
