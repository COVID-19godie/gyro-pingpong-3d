#!/bin/bash
cd "$(dirname "$0")"
/Applications/Godot.app/Contents/MacOS/Godot --path /Users/zmg/Projects/pingpong-3d >/dev/null 2>&1 &
disown
