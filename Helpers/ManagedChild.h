#ifndef SMM_MANAGED_CHILD_H
#define SMM_MANAGED_CHILD_H

#include <errno.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

// Each compatibility entry supervises one launcher. Its Wine server may outlive that launcher.
static volatile sig_atomic_t smm_child_pid;

static inline void smm_forward_signal(int signo) {
    if (smm_child_pid > 0) kill((pid_t)smm_child_pid, signo);
}

static inline pid_t smm_start_child(const char *executable, char *const argv[], int lock_fd) {
    const int signals[] = { SIGTERM, SIGINT, SIGHUP, SIGQUIT };
    sigset_t blocked, original;
    sigemptyset(&blocked);
    for (size_t i = 0; i < sizeof signals / sizeof *signals; ++i) sigaddset(&blocked, signals[i]);
    if (sigprocmask(SIG_BLOCK, &blocked, &original)) return -1;

    pid_t pid = fork();
    if (pid == 0) {
        close(lock_fd);
        sigprocmask(SIG_SETMASK, &original, NULL);
        execv(executable, argv);
        static const char error[] = "Steam Mac Manager: could not start the selected runtime.\n";
        (void)write(STDERR_FILENO, error, sizeof error - 1);
        _exit(126);
    }
    int saved_errno = errno;
    if (pid > 0) {
        smm_child_pid = pid;
        struct sigaction action = {0};
        action.sa_handler = smm_forward_signal;
        sigemptyset(&action.sa_mask);
        for (size_t i = 0; i < sizeof signals / sizeof *signals; ++i) sigaction(signals[i], &action, NULL);
    }
    sigprocmask(SIG_SETMASK, &original, NULL);
    if (pid < 0) errno = saved_errno;
    return pid;
}

static inline int smm_wait_for_child(pid_t pid) {
    int status;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    smm_child_pid = 0;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

#endif
