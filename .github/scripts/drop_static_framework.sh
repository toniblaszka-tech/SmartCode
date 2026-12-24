#!/usr/bin/env bash
# SmartCodeKit is linked into the app itself in release builds (project.yml). Xcode still copies its folder; without a
# program file SideStore could not sign it, and nothing in it is used.
set -euo pipefail
APP="$1"; F="$APP/Frameworks/SmartCodeKit.framework"
[ -d "$F" ] || exit 0
if otool -L "$APP/SmartCode" | grep -q SmartCodeKit; then echo "::error::the app still loads SmartCodeKit"; exit 1; fi
echo "removing $(find "$F" -type f | sed "s|$APP/||" | tr '\n' ' ')"
rm -rf "$F"; rmdir "$APP/Frameworks" 2>/dev/null || true
