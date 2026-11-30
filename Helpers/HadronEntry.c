// Installed at Builds/<build>/scripts/steam-run. Steam's existing adapter supplies the
// managed compatdata path. Hold a shared lock in the parent until the upstream runner ends.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t child_pid;
static void forward(int signo) {
    if (child_pid > 0) kill((pid_t)child_pid, signo);
}
static void fail(const char *message) {
    fprintf(stderr, "Steam Mac Manager: %s\n", message);
    exit(1);
}
static void parent_dir(char *path) {
    char *slash = strrchr(path, '/');
    if (!slash || slash == path) fail("Invalid managed Hadron layout.");
    *slash = '\0';
}
static void join(char *result, const char *base, const char *suffix) {
    if (snprintf(result, PATH_MAX, "%s/%s", base, suffix) >= PATH_MAX)
        fail("The managed runtime path is too long.");
}

int main(int argc, char **argv) {
    if (argc < 2) fail("Missing Steam launch verb.");
    char executable[PATH_MAX], build[PATH_MAX], lock_path[PATH_MAX], upstream[PATH_MAX], support[PATH_MAX];
    uint32_t size = sizeof executable;
    if (_NSGetExecutablePath(executable, &size) != 0 || !realpath(executable, build))
        fail("Could not locate the managed Hadron entry.");
    parent_dir(build);
    parent_dir(build);
    join(lock_path, build, "../../launch.lock");
    int fd = open(lock_path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    struct stat info;
    if (fd < 0 || fstat(fd, &info) < 0 || !S_ISREG(info.st_mode) || flock(fd, LOCK_SH | LOCK_NB) < 0)
        fail("Hadron is switching builds. Retry the launch.");
    join(upstream, build, "Hadron.app/Contents/SharedSupport/runtime/scripts/steam-run");
    join(support, build, "Support");
    if (setenv("HADRON_SUPPORT", support, 1) || setenv("HADRON_RUNTIME_CHOSEN", "1", 1))
        fail("Could not select this Hadron runtime.");

    // Steam can terminate the tool. Pass signals on and preserve the child's exit status.
    const int signals[] = { SIGTERM, SIGINT, SIGHUP, SIGQUIT };
    sigset_t blocked, original;
    sigemptyset(&blocked);
    for (size_t i = 0; i < sizeof signals / sizeof *signals; ++i) sigaddset(&blocked, signals[i]);
    if (sigprocmask(SIG_BLOCK, &blocked, &original)) fail("Could not prepare the launch.");
    pid_t pid = fork();
    if (pid < 0) fail("Could not start Hadron.");
    if (pid == 0) {
        close(fd);
        sigprocmask(SIG_SETMASK, &original, NULL);
        argv[0] = upstream;
        execv(upstream, argv);
        perror("Steam Mac Manager: cannot start upstream Hadron");
        _exit(126);
    }
    child_pid = pid;
    struct sigaction action = {0};
    action.sa_handler = forward;
    sigemptyset(&action.sa_mask);
    for (size_t i = 0; i < sizeof signals / sizeof *signals; ++i) sigaction(signals[i], &action, NULL);
    sigprocmask(SIG_SETMASK, &original, NULL);

    // Record only the build and verb in the managed game folder; argv may contain private paths.
    const char *data = getenv("STEAM_COMPAT_DATA_PATH");
    if (data && (!strcmp(argv[1], "run") || !strcmp(argv[1], "waitforexitandrun"))) {
        char note[PATH_MAX], temp[PATH_MAX];
        join(note, data, "smm-hadron-build");
        join(temp, data, ".smm-hadron-build.XXXXXX");
        int marker = mkstemp(temp);
        if (marker >= 0) {
            int wrote = dprintf(marker, "%s\n%s\n", strrchr(build, '/') + 1, argv[1]);
            if (close(marker) == 0 && wrote > 0) rename(temp, note);
            unlink(temp);
        }
    }
    int status;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) fail("Could not wait for Hadron.");
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
