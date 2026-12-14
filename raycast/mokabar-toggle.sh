#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Accendi o spegni
# @raycast.mode compact

# Optional parameters:
# @raycast.icon images/mokabar.png
# @raycast.packageName mokabar
# @raycast.description Toggle between Riposo and Sveglio

# Raycast does not load the shell PATH: look for the app where it is usually installed
bin=$(command -v mokabar || ls {/Applications,~/Applications}/mokabar.app/Contents/MacOS/mokabar 2>/dev/null | head -1)
[ -x "$bin" ] || { echo "mokabar non è installata"; exit 1; }
"$bin" toggle | tail -1
