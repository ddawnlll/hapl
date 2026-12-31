/* haplc spawn shim — the one hand-written C file linked into haplc
 * (see ADR-0015 / PLAN G5). Goose stdlib has no subprocess API, so the
 * driver shells out to the C compiler, runs built programs/tests, and
 * runs the optional SMT solver through here.
 *
 * ABI: Goose `const u8[:]` slices are {const unsigned char *data;
 * int64_t len} (same layout the Goose spike probes verified).
 *
 * hapl_spawn(argv_blob, cwd, stdin_path, stdout_path, stderr_path)
 *   argv_blob: NUL-separated arguments argv[0] NUL argv[1] NUL ...
 *              (a trailing NUL after the last argument is expected;
 *              empty blob is an error)
 *   cwd / *_path: empty slice means "inherit" (no chdir / no redirect)
 *   returns: child exit code (>= 0), -1 on setup/spawn failure,
 *            -2 on wait failure. Signaled children report 128+signal.
 *
 * POSIX: fork + chdir + dup2 redirects + execvp (no shell, no quoting).
 * Windows: CreateProcessA with a properly quoted command line;
 * non-ASCII paths go through the ANSI codepage (documented v1 limit).
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const unsigned char *data;
    int64_t len;
} hapl_sl_u8;

static char *hapl_sl_to_cstr(hapl_sl_u8 s) {
    char *buf = (char *)malloc((size_t)s.len + 1);
    if (!buf) {
        return NULL;
    }
    if (s.len > 0) {
        memcpy(buf, s.data, (size_t)s.len);
    }
    buf[s.len] = '\0';
    return buf;
}

#ifdef _WIN32
#include <windows.h>

static int hapl_needs_quote(const char *a) {
    size_t i;
    if (a[0] == '\0') {
        return 1;
    }
    for (i = 0; a[i]; i++) {
        if (a[i] == ' ' || a[i] == '\t' || a[i] == '"') {
            return 1;
        }
    }
    return 0;
}

static char *hapl_quote_arg(const char *a, size_t *out_len) {
    size_t cap = strlen(a) * 2 + 3;
    size_t n = 0;
    size_t i = 0;
    char *buf = (char *)malloc(cap);
    if (!buf) {
        return NULL;
    }
    if (!hapl_needs_quote(a)) {
        memcpy(buf, a, strlen(a));
        *out_len = strlen(a);
        return buf;
    }
    buf[n++] = '"';
    while (a[i]) {
        size_t run = 0;
        while (a[i] == '\\') {
            run++;
            i++;
        }
        if (a[i] == '\0') {
            size_t k;
            for (k = 0; k < run * 2; k++) {
                buf[n++] = '\\';
            }
            break;
        }
        if (a[i] == '"') {
            size_t k;
            for (k = 0; k < run * 2 + 1; k++) {
                buf[n++] = '\\';
            }
            buf[n++] = '"';
            i++;
        } else {
            size_t k;
            for (k = 0; k < run; k++) {
                buf[n++] = '\\';
            }
            buf[n++] = a[i];
            i++;
        }
    }
    buf[n++] = '"';
    *out_len = n;
    return buf;
}

static HANDLE hapl_open_redirect(hapl_sl_u8 path, int is_input) {
    char *p = hapl_sl_to_cstr(path);
    HANDLE h;
    if (!p) {
        return INVALID_HANDLE_VALUE;
    }
    {
        SECURITY_ATTRIBUTES sa;
        sa.nLength = sizeof(sa);
        sa.lpSecurityDescriptor = NULL;
        sa.bInheritHandle = TRUE;
        if (is_input) {
            h = CreateFileA(p, GENERIC_READ, FILE_SHARE_READ, &sa, OPEN_EXISTING,
                            FILE_ATTRIBUTE_NORMAL, NULL);
        } else {
            h = CreateFileA(p, GENERIC_WRITE, FILE_SHARE_READ, &sa, CREATE_ALWAYS,
                            FILE_ATTRIBUTE_NORMAL, NULL);
        }
    }
    free(p);
    return h;
}

int64_t hapl_spawn(hapl_sl_u8 argv_blob, hapl_sl_u8 cwd, hapl_sl_u8 stdin_path,
                   hapl_sl_u8 stdout_path, hapl_sl_u8 stderr_path) {
    char *blob = hapl_sl_to_cstr(argv_blob);
    char *cwd_s = hapl_sl_to_cstr(cwd);
    char *cmdline = NULL;
    size_t cmd_cap = 4096;
    size_t cmd_len = 0;
    char *tok = blob;
    PROCESS_INFORMATION pi;
    STARTUPINFOA si;
    HANDLE h_in = INVALID_HANDLE_VALUE;
    HANDLE h_out = INVALID_HANDLE_VALUE;
    HANDLE h_err = INVALID_HANDLE_VALUE;
    int64_t rc = -1;
    DWORD exit_code = 0;
    int first = 1;

    if (!blob || !cwd_s || argv_blob.len == 0) {
        free(blob);
        free(cwd_s);
        return -1;
    }
    cmdline = (char *)malloc(cmd_cap);
    if (!cmdline) {
        free(blob);
        free(cwd_s);
        return -1;
    }
    cmdline[0] = '\0';

    while (tok && *tok) {
        size_t qlen = 0;
        size_t need;
        char *quoted = hapl_quote_arg(tok, &qlen);
        if (!quoted) {
            free(cmdline);
            free(blob);
            free(cwd_s);
            return -1;
        }
        need = cmd_len + qlen + 2;
        if (need > cmd_cap) {
            char *nb;
            while (cmd_cap < need) {
                cmd_cap *= 2;
            }
            nb = (char *)realloc(cmdline, cmd_cap);
            if (!nb) {
                free(quoted);
                free(cmdline);
                free(blob);
                free(cwd_s);
                return -1;
            }
            cmdline = nb;
        }
        if (!first) {
            cmdline[cmd_len++] = ' ';
        }
        first = 0;
        memcpy(cmdline + cmd_len, quoted, qlen);
        cmd_len += qlen;
        cmdline[cmd_len] = '\0';
        free(quoted);
        tok += strlen(tok) + 1;
    }
    free(blob);
    if (first) { /* blob had no arguments */
        free(cmdline);
        free(cwd_s);
        return -1;
    }

    memset(&si, 0, sizeof(si));
    si.cb = sizeof(si);
    if (stdin_path.len > 0 || stdout_path.len > 0 || stderr_path.len > 0) {
        si.dwFlags |= STARTF_USESTDHANDLES;
        si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
        si.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
        si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
        if (stdin_path.len > 0) {
            h_in = hapl_open_redirect(stdin_path, 1);
            if (h_in == INVALID_HANDLE_VALUE) {
                free(cmdline);
                free(cwd_s);
                return -1;
            }
            si.hStdInput = h_in;
        }
        if (stdout_path.len > 0) {
            h_out = hapl_open_redirect(stdout_path, 0);
            if (h_out == INVALID_HANDLE_VALUE) {
                if (h_in != INVALID_HANDLE_VALUE) CloseHandle(h_in);
                free(cmdline);
                free(cwd_s);
                return -1;
            }
            si.hStdOutput = h_out;
        }
        if (stderr_path.len > 0) {
            h_err = hapl_open_redirect(stderr_path, 0);
            if (h_err == INVALID_HANDLE_VALUE) {
                if (h_in != INVALID_HANDLE_VALUE) CloseHandle(h_in);
                if (h_out != INVALID_HANDLE_VALUE) CloseHandle(h_out);
                free(cmdline);
                free(cwd_s);
                return -1;
            }
            si.hStdError = h_err;
        }
    }

    memset(&pi, 0, sizeof(pi));
    if (!CreateProcessA(NULL, cmdline, NULL, NULL, TRUE, 0, NULL,
                        cwd_s[0] ? cwd_s : NULL, &si, &pi)) {
        rc = -1;
    } else {
        WaitForSingleObject(pi.hProcess, INFINITE);
        if (GetExitCodeProcess(pi.hProcess, &exit_code)) {
            rc = (int64_t)exit_code;
        } else {
            rc = -2;
        }
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
    if (h_in != INVALID_HANDLE_VALUE) CloseHandle(h_in);
    if (h_out != INVALID_HANDLE_VALUE) CloseHandle(h_out);
    if (h_err != INVALID_HANDLE_VALUE) CloseHandle(h_err);
    free(cmdline);
    free(cwd_s);
    return rc;
}

#elif defined(__unix__) || defined(__APPLE__)
#include <errno.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int64_t hapl_spawn(hapl_sl_u8 argv_blob, hapl_sl_u8 cwd, hapl_sl_u8 stdin_path,
                   hapl_sl_u8 stdout_path, hapl_sl_u8 stderr_path) {
    char *blob = hapl_sl_to_cstr(argv_blob);
    char *cwd_s = hapl_sl_to_cstr(cwd);
    char *in_s = hapl_sl_to_cstr(stdin_path);
    char *out_s = hapl_sl_to_cstr(stdout_path);
    char *err_s = hapl_sl_to_cstr(stderr_path);
    char *argv[512];
    int argc = 0;
    char *tok = blob;
    pid_t pid;
    int status = 0;

    if (!blob || !cwd_s || !in_s || !out_s || !err_s || argv_blob.len == 0) {
        free(blob);
        free(cwd_s);
        free(in_s);
        free(out_s);
        free(err_s);
        return -1;
    }
    while (tok && *tok && argc < 510) {
        argv[argc++] = tok;
        tok += strlen(tok) + 1;
    }
    argv[argc] = NULL;
    if (argc == 0) {
        free(blob);
        free(cwd_s);
        free(in_s);
        free(out_s);
        free(err_s);
        return -1;
    }

    pid = fork();
    if (pid < 0) {
        free(blob);
        free(cwd_s);
        free(in_s);
        free(out_s);
        free(err_s);
        return -1;
    }
    if (pid == 0) {
        int fd;
        if (cwd_s[0] && chdir(cwd_s) != 0) {
            _exit(127);
        }
        if (in_s[0]) {
            fd = open(in_s, O_RDONLY);
            if (fd < 0) _exit(127);
            dup2(fd, STDIN_FILENO);
            close(fd);
        }
        if (out_s[0]) {
            fd = open(out_s, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (fd < 0) _exit(127);
            dup2(fd, STDOUT_FILENO);
            close(fd);
        }
        if (err_s[0]) {
            fd = open(err_s, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (fd < 0) _exit(127);
            dup2(fd, STDERR_FILENO);
            close(fd);
        }
        execvp(argv[0], argv);
        _exit(127);
    }
    free(blob);
    free(cwd_s);
    free(in_s);
    free(out_s);
    free(err_s);
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) {
            return -2;
        }
    }
    if (WIFEXITED(status)) {
        return (int64_t)WEXITSTATUS(status);
    }
    if (WIFSIGNALED(status)) {
        return 128 + (int64_t)WTERMSIG(status);
    }
    return -2;
}

#else
int64_t hapl_spawn(hapl_sl_u8 argv_blob, hapl_sl_u8 cwd, hapl_sl_u8 stdin_path,
                   hapl_sl_u8 stdout_path, hapl_sl_u8 stderr_path) {
    (void)argv_blob;
    (void)cwd;
    (void)stdin_path;
    (void)stdout_path;
    (void)stderr_path;
    return -1;
}
#endif
