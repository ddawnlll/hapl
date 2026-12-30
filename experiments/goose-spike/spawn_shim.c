/* Spike probe C shim: run a shell command line, return its exit status.
 * The Goose slice ABI for `const u8[:]` is {data, len} (see sample
 * 24_call_c.goose / call_c.h sl_u8). POSIX system() returns a wait-style
 * status; decode it. Windows system() returns the status directly.
 * A production version should fork/execvp an argv array instead. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#else
#include <sys/wait.h>
#endif

typedef struct { const unsigned char *data; int64_t len; } spike_sl_u8;

int64_t spike_spawn_status(spike_sl_u8 cmd) {
    char buf[8192];
    if (cmd.len < 0 || cmd.len >= (int64_t)sizeof(buf)) {
        return -1;
    }
    memcpy(buf, cmd.data, (size_t)cmd.len);
    buf[cmd.len] = '\0';
    int rc = system(buf);
    if (rc == -1) {
        return -2;
    }
#ifdef _WIN32
    return rc;
#else
    if (WIFEXITED(rc)) {
        return WEXITSTATUS(rc);
    }
    return -3;
#endif
}
