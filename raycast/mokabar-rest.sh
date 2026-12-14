#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Riposo
# @raycast.mode compact

# Optional parameters:
# @raycast.icon images/mokabar.png
# @raycast.packageName mokabar
# @raycast.description Normal sleep when the lid closes

# Raycast does not load the shell PATH: look for the app where it is usually installed
bin=$(command -v mokabar || ls {/Applications,~/Applications}/mokabar.app/Contents/MacOS/mokabar 2>/dev/null | head -1)
[ -x "$bin" ] || { echo "mokabar non è installata"; exit 1; }
"$bin" rest | tail -1
