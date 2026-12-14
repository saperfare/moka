#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Sveglio
# @raycast.mode compact

# Optional parameters:
# @raycast.icon images/mokabar.png
# @raycast.packageName mokabar
# @raycast.description Keep the Mac awake with the lid closed

# Raycast does not load the shell PATH: look for the app where it is usually installed
bin=$(command -v mokabar || ls {/Applications,~/Applications}/mokabar.app/Contents/MacOS/mokabar 2>/dev/null | head -1)
[ -x "$bin" ] || { echo "mokabar non è installata"; exit 1; }
"$bin" awake | tail -1
