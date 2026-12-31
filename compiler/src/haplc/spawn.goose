// Subprocess spawning via the hapl_spawn C shim (compiler/src/
// spawn_shim.c, linked through main.build c_sources). Goose stdlib
// has no subprocess API; argv is passed as a NUL-separated blob so
// no shell quoting is involved on POSIX (execvp) and the shim does
// MSVC-style quoting itself on Windows (CreateProcess).

import std;
import os;

extern fn hapl_spawn(blob: const u8[:], cwd: const u8[:], stdin_path: const u8[:], stdout_path: const u8[:], stderr_path: const u8[:]) -> i64 = "hapl_spawn";

fn spawn_blob(argv: const u8[:][>..]&, blob: u8[>..]&) {
    var i = 0;
    while i < argv.len {
        blob.append(argv[i]);
        blob.push(0);
        i += 1;
    }
}

// Run argv[0] with args, inheriting stdio. cwd "" = current directory.
// Returns child exit code, or -1/-2 on spawn/wait failure.
fn spawn_run(argv: const u8[:][>..]&, cwd: u8[:]) -> i64 {
    var blob: u8[>..] = [];
    spawn_blob(argv, blob);
    return hapl_spawn(blob, cwd, "", "", "");
}

// Run argv with stdin redirected from stdin_path ("" = inherit) and
// stdout/stderr captured into out/err (appended). cwd "" = current.
fn spawn_capture(argv: const u8[:][>..]&, cwd: u8[:], stdin_path: u8[:], out: u8[>..]&, err: u8[>..]&) -> i64 {
    var blob: u8[>..] = [];
    spawn_blob(argv, blob);
    var tag: u8[>..] = [];
    format(tag, ".hapl_spawn_", time_ns());
    var opath: u8[>..] = [];
    var epath: u8[>..] = [];
    if cwd.len > 0 {
        opath.append(cwd);
        opath.push('/');
    }
    opath.append(tag);
    opath.append("_out.tmp");
    if cwd.len > 0 {
        epath.append(cwd);
        epath.push('/');
    }
    epath.append(tag);
    epath.append("_err.tmp");
    let rc = hapl_spawn(blob, cwd, stdin_path, opath, epath);
    var tmp: u8[>..] = [];
    if read_file(opath, tmp) { out.append(tmp); }
    tmp.clear();
    if read_file(epath, tmp) { err.append(tmp); }
    delete_file(opath);
    delete_file(epath);
    return rc;
}
