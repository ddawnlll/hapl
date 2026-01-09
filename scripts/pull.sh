#!/bin/bash
set -e

echo "Pulling compiler..."
git subtree pull --prefix=compiler git@codeberg.org:dawn_ll/haplc.git main

echo "Pulling docs..."
git subtree pull --prefix=docs git@codeberg.org:dawn_ll/holy-apl-docs.git main

echo "Pulling vscode..."
git subtree pull --prefix=vscode git@codeberg.org:dawn_ll/hapl-vscode.git main

echo "Pulling website..."
git subtree pull --prefix=website git@codeberg.org:dawn_ll/holy-apl-website.git main

echo "All subtrees pulled! You may want to commit the merge if unrelated histories were joined."
