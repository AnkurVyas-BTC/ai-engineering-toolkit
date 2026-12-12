#!/bin/bash
# Makes the files for this case in an empty folder.
set -euo pipefail

git init -q -b main
git config user.name Ana
git config user.email ana@example.com
mkdir config
# Put together here so that nothing shaped like a key is saved in this file.
token="ghp_$(printf 'aB3%.0s' $(seq 12))"
echo "token: $token" > config/app.yml
git add -A && git commit -q -m 'Add config'
echo "token: <%= ENV['TOKEN'] %>" > config/app.yml
git commit -q -a -m 'Read the token from the environment'
