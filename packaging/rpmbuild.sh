#!/usr/bin/env bash
# rpmbuild on Ubuntu without installing anything: fetches Ubuntu's rpm
# packages (apt-get download, no root), unpacks them under build/rpmtools,
# and runs rpmbuild from there. build-packages.sh uses it when rpmbuild
# isn't installed.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS="$SRC/build/rpmtools"
if [[ ! -x "$TOOLS/root/usr/bin/rpmbuild" ]]; then
  rm -rf "$TOOLS"
  mkdir -p "$TOOLS/debs" "$TOOLS/root"
  (cd "$TOOLS/debs" && apt-get download -q rpm rpm-common librpm10 librpmbuild10 librpmio10 \
    librpm-sequoia-1 librpmsign10 libfsverity0 liblua5.3-0 debugedit >/dev/null)
  for deb in "$TOOLS"/debs/*.deb; do dpkg-deb -x "$deb" "$TOOLS/root"; done
fi
export LD_LIBRARY_PATH="$TOOLS/root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export RPM_CONFIGDIR="$TOOLS/root/usr/lib/rpm"
exec "$TOOLS/root/usr/bin/rpmbuild" "$@"
