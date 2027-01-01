# Published v0.2.0 release verification

Live public GitHub API snapshot: [`release-v0.2.0-api.json`](release-v0.2.0-api.json), fetched from `https://api.github.com/repos/ddawnlll/hapl/releases/tags/v0.2.0`.

The API reports release ID `505321626`, tag `v0.2.0`, `draft=false`, `prerelease=false`, published `2026-12-31T12:20:48Z`, and the public release URL <https://github.com/ddawnlll/hapl/releases/tag/v0.2.0>. GitHub's source archives are exposed by the release API at `tarball_url` and `zipball_url` in that snapshot.

All three uploaded binary archives were downloaded from the public release with `gh release download v0.2.0 -R ddawnlll/hapl`, listed with `tar -tzf`, and hashed locally. Their sizes and SHA-256 values match the live API's `assets[].size` and `assets[].digest` fields:

| Asset | Bytes | SHA-256 | Contents check |
|---|---:|---|---|
| `haplc-v0.2.0-linux-x64.tar.gz` | 845489 | `f4852cb5362dccfbf2abcb57d8392c7e93c3a9483962149729c45ecca36c97c9` | `haplc` + `std/` + `runtime/`; smoke-run evidence in [`release-asset-smoke-v0.2.0.log`](release-asset-smoke-v0.2.0.log) |
| `haplc-v0.2.0-macos-arm64.tar.gz` | 834757 | `f638e4fe3a3c0176f13eb3ed724db17874399b8540414dc2a4d614e5aa028299` | `std/` + `runtime/` archive entries verified |
| `haplc-v0.2.0-windows-x64.tar.gz` | 981186 | `512afc8ecccc535de88edb743f8ec5aece3141f42b3f4bc618b8721b7ca37e78` | `haplc.exe` + `std/` + `runtime/` archive entries verified |

The Linux asset itself (not a locally rebuilt binary) was fetched and run by the Ubuntu `smoke-published-release-asset` job in CI run `53113651129`. The checked-in smoke log records `haplc 0.2.0` and `published release smoke ok`.
