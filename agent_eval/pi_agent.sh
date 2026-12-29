#!/bin/sh
# $AGENT_CMD protocol adapter for the pi CLI: invoked as
# `pi_agent.sh <workdir> <prompt.md>`; runs pi in print mode inside the
# task workdir with the prompt file's contents as the user message.
cd "$1" || exit 1
exec pi -p --no-session "$(cat "$2")"
