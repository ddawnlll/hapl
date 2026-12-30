// Probe: subprocess spawn has no Goose stdlib API. This proves the
// workaround shape: extern fn to a small C shim (spawn_shim.c, linked via
// probe_spawn.build) that runs a command line with system(3); output is
// captured by shell redirection into a file the Goose side then reads.
// NOTE: system() takes a shell string — the production shim should use
// fork/execvp with an argv array to avoid shell quoting entirely.

import std;
import os;

extern fn spike_spawn_status(cmd: const u8[:]) -> i64 = "spike_spawn_status";

fn run_capture(cmdline: u8[:], capfile: u8[:]) -> i64 {
    var cmd: u8[>..] = [];
    cmd.append(cmdline);
    cmd.append(" > ");
    cmd.append(capfile);
    cmd.append(" 2>&1");
    return spike_spawn_status(cmd);
}

fn main() {
    let st = run_capture("printf 'spawned-ok\\n'", "goose_spike_cap.txt");
    var out: u8[>..] = [];
    guard read_file("goose_spike_cap.txt", out) else { print("no capture file"); exit(3); };
    print("status=", st, " captured=", out);
    let st7 = run_capture("exit 7", "goose_spike_cap7.txt");
    print("exit7 status=", st7);
    if st != 0 || st7 != 7 { exit(1); }
}
