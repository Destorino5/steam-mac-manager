#ifndef SMM_MANAGED_CHILD_H
#define SMM_MANAGED_CHILD_H

#include <sys/types.h>

// The parent retains the runtime lock while the launcher is active and forwards Steam's stop signals.
pid_t smm_start_child(const char *executable, char *const argv[], int lock_fd);
int smm_wait_for_child(pid_t pid);

#endif
