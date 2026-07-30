#!/bin/sh

set -eu

repository_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
install_root=${MWM_INSTALL_ROOT:-"${HOME}/Applications"}
app_bundle="${install_root}/mwm.app"

cd "${repository_root}"
swift build -c release

/usr/bin/install -d "${app_bundle}/Contents/MacOS"
/usr/bin/install -m 755 .build/release/mwm "${app_bundle}/Contents/MacOS/mwm"
/usr/bin/install -m 644 packaging/Info.plist "${app_bundle}/Contents/Info.plist"
/usr/bin/codesign --force --sign - "${app_bundle}"

echo "Installed ${app_bundle}"
echo "Run it with: open '${app_bundle}'"
