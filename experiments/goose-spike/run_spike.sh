#!/bin/bash
# Goose capability spike for the haplc Rust->Goose rewrite.
# Run from repo root: bash experiments/goose-spike/run_spike.sh
# Full log: experiments/goose-spike/spike-results.log
set -u
cd "$(dirname "$0")" || exit 1
LOG=spike-results.log
exec > >(tee "$LOG") 2>&1

echo "=== goose version / toolchain ==="
goose --version
goose toolchain

echo "=== build spike_haplc ==="
goose build spike_haplc.goose -o spike_haplc && echo "BUILD_OK" || echo "BUILD_FAILED"

echo "=== spike_haplc version ==="
./spike_haplc version; echo "exit=$?"

echo "=== spike_haplc check corpus a1 (balanced) ==="
./spike_haplc check ../../spec/corpus/a1-semantic-domain.hapl; echo "exit=$?"

printf '{ unbalanced\n' > broken.hapl
echo "=== spike_haplc check broken ==="
./spike_haplc check broken.hapl; echo "exit=$?"

echo "=== spike_haplc check missing file ==="
./spike_haplc check nope.hapl; echo "exit=$?"
./spike_haplc check nope.hapl 2>/dev/null >/dev/null; echo "stdout/stderr suppressed exit=$?"

printf 'main { print("hi\\n") }\n' > hello.hapl
echo "=== spike_haplc emit-c + cc + run ==="
./spike_haplc emit-c hello.hapl --out out_spike; echo "exit=$?"
cat out_spike/prog.c
cc -std=c17 -Wall -Wextra -Werror out_spike/prog.c -o out_spike/prog && ./out_spike/prog; echo "run_exit=$?"

echo "=== build+run probe_extern (sidecar C + real hapl_runtime.c) ==="
goose build probe_extern.goose -o probe_extern && ./probe_extern; echo "exit=$?"

echo "=== build+run probe_spawn (extern shim, system()) ==="
goose build probe_spawn.goose -o probe_spawn && ./probe_spawn; echo "exit=$?"

echo "=== probe_rec_bad (expected compile failure) ==="
goose build probe_rec_bad.goose -o probe_rec_bad; echo "build_exit=$?"

echo "=== probe_rec_ok (recursive, no growable across call) ==="
goose build probe_rec_ok.goose -o probe_rec_ok && echo BUILD_OK || echo BUILD_FAILED
printf '((a)(b(c)))\n' > nest_small.txt
./probe_rec_ok nest_small.txt; echo "exit=$?"
python3 -c "open('nest_1000.txt','w').write('('*1000 + ')'*1000)"
python3 -c "open('nest_100k.txt','w').write('('*100000 + ')'*100000)"
python3 -c "open('nest_1m.txt','w').write('('*1000000 + ')'*1000000)"
echo "--- rec_ok 1000 ---"; timeout 10 ./probe_rec_ok nest_1000.txt; echo "exit=$?"
echo "--- rec_ok 100k ---"; timeout 10 ./probe_rec_ok nest_100k.txt; echo "exit=$?"
echo "--- rec_ok 1m ---"; timeout 10 ./probe_rec_ok nest_1m.txt; echo "exit=$?"

echo "=== probe_rec_iter (explicit stack) ==="
goose build probe_rec_iter.goose -o probe_rec_iter && echo BUILD_OK || echo BUILD_FAILED
./probe_rec_iter nest_small.txt; echo "exit=$?"
echo "--- rec_iter 100k ---"; timeout 10 ./probe_rec_iter nest_100k.txt; echo "exit=$?"
echo "--- rec_iter 1m ---"; timeout 10 ./probe_rec_iter nest_1m.txt; echo "exit=$?"

echo "=== build+run probe_json_dict (json parse/format + dictionary slices) ==="
goose build probe_json_dict.goose -o probe_json_dict && ./probe_json_dict; echo "exit=$?"

echo "=== spike done ==="
