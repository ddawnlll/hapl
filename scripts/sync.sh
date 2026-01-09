#!/bin/bash
set -e

echo "Syncing compiler..."
git subtree push --prefix=compiler git@codeberg.org:dawn_ll/haplc.git main

echo "Syncing docs..."
git subtree push --prefix=docs git@codeberg.org:dawn_ll/holy-apl-docs.git main

echo "Syncing vscode..."
git subtree push --prefix=vscode git@codeberg.org:dawn_ll/hapl-vscode.git main

echo "Syncing website..."
git subtree push --prefix=website git@codeberg.org:dawn_ll/holy-apl-website.git main

echo "Syncing monorepo root..."
git push origin main


echo "All synced!"
