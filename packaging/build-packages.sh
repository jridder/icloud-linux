#!/usr/bin/env bash
# Build iCloud Drive as a .deb (Ubuntu, Debian) and an .rpm (Fedora):
#
#   packaging/build-packages.sh [VERSION]      -> dist/iCloudDrive-VERSION.{deb,rpm}
#
# Both hold the same files, installed system-wide instead of under ~/.local
# (gnome/install.sh's per-user install):
#
#   /usr/lib/icloud-drive/                   driver, icloudctl, app, and a Python venv
#   /usr/bin/icloud-drive, /usr/bin/icloudctl
#   /usr/share/applications, icons, gnome-shell/extensions
#
# Each user's own setup (config, sign-in, the systemd user service, the
# mount) is made by the app on first run, as before; the app also switches
# the panel extension on the first time.
#
# The venv is built here, against this machine's Python, so the packages
# need the same Python minor version (3.14 at the time of writing; Ubuntu
# 26.04+ and Fedora 43+). It includes fuse-python, compiled against libfuse 2
# (pkg-config fuse; on Ubuntu, libfuse-dev). No distro packages it for 3.14.
#
# The .rpm needs rpmbuild. On Ubuntu without root, packaging/rpmbuild.sh
# fetches Ubuntu's rpm packages and runs rpmbuild from them unpacked.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-$(sed -n 's/^VERSION = "\(.*\)"/\1/p' "$SRC/gnome/icloud_gnome/main.py")}"
NAME=icloud-drive
APP_ID=io.github.jridder.ICloudLinux
UUID=icloud-linux@jridder.local
LIB=/usr/lib/$NAME
PY=python3.14
BUILD="$SRC/build/packages"
ROOT="$BUILD/root"
DIST="$SRC/dist"
MAINTAINER="Jeff Ridder <jridder@users.noreply.github.com>"
HOMEPAGE=https://github.com/jridder/icloud-linux
SUMMARY="iCloud Drive for GNOME: sync your iCloud Drive files"

command -v "$PY" >/dev/null || { echo "Needs $PY to build the venv." >&2; exit 1; }
pkg-config --exists fuse || { echo "Needs libfuse 2 headers (libfuse-dev) to build fuse-python." >&2; exit 1; }

rm -rf "$BUILD"
mkdir -p "$ROOT$LIB/gnome/icloud_gnome" "$DIST"

echo "== Files"
for f in driver.py photos.py auth.py hydrate.py hydrate_dir.py sync.py fix_filenames.py icloudctl \
         requirements.txt config.example.yaml; do
  install -m "$( [[ -x "$SRC/$f" ]] && echo 755 || echo 644 )" "$SRC/$f" "$ROOT$LIB/$f"
done
install -m 644 "$SRC/gnome/auth_helper.py" "$ROOT$LIB/gnome/"
install -m 644 "$SRC"/gnome/icloud_gnome/*.py "$ROOT$LIB/gnome/icloud_gnome/"
# Tells icloudctl the venv came with the package (it won't pip install into it).
echo "$VERSION" > "$ROOT$LIB/.packaged"

echo "== Python environment"
# Built in place under the staging root; only bin/python (a link to the
# system's python3) and site-packages are used, so it works once moved.
"$PY" -m venv "$ROOT$LIB/.venv"
"$ROOT$LIB/.venv/bin/pip" install -q --disable-pip-version-check -r "$SRC/requirements.txt"
"$ROOT$LIB/.venv/bin/pip" uninstall -q -y pip
find "$ROOT$LIB/.venv/bin" -mindepth 1 ! -name 'python*' -delete
sed -i '/^command = /d' "$ROOT$LIB/.venv/pyvenv.cfg"
find "$ROOT$LIB" -name __pycache__ -prune -exec rm -rf {} +
# Compiled now, recorded under their installed paths: /usr/lib is read-only
# for the users running it, so Python couldn't cache them later.
"$PY" -m compileall -q -j0 -s "$ROOT" -p / "$ROOT$LIB" >/dev/null

echo "== Launchers, desktop entry, icons, extension"
mkdir -p "$ROOT/usr/bin"
cat > "$ROOT/usr/bin/icloud-drive" <<EOF
#!/usr/bin/python3
import sys
sys.path.insert(0, "$LIB/gnome")
from icloud_gnome.main import main
sys.exit(main())
EOF
cat > "$ROOT/usr/bin/icloudctl" <<EOF
#!/bin/sh
exec $LIB/icloudctl "\$@"
EOF
chmod 755 "$ROOT/usr/bin/icloud-drive" "$ROOT/usr/bin/icloudctl"

mkdir -p "$ROOT/usr/share/applications"
cat > "$ROOT/usr/share/applications/$APP_ID.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=iCloud Drive
Comment=Sync your iCloud Drive files
Exec=icloud-drive
Icon=$APP_ID
Categories=Network;FileTransfer;GTK;
Keywords=icloud;apple;cloud;sync;drive;
StartupNotify=true
DBusActivatable=false
EOF

ICONS="$ROOT/usr/share/icons/hicolor"
mkdir -p "$ICONS/scalable/apps" "$ICONS/symbolic/apps"
install -m 644 "$SRC/gnome/data/icons/$APP_ID.svg" "$ICONS/scalable/apps/"
install -m 644 "$SRC"/gnome/data/icons/*-symbolic.svg "$ICONS/symbolic/apps/"

EXT="$ROOT/usr/share/gnome-shell/extensions/$UUID"
mkdir -p "$EXT/icons"
install -m 644 "$SRC/gnome/extension/$UUID"/{metadata.json,extension.js,stylesheet.css} "$EXT/"
install -m 644 "$SRC"/gnome/data/icons/*-symbolic.svg "$SRC"/gnome/data/icons/sync-frames/*-symbolic.svg "$EXT/icons/"

DOC="$ROOT/usr/share/doc/$NAME"
mkdir -p "$DOC"
install -m 644 "$SRC/README.md" "$SRC/LICENSE" "$DOC/"

chmod -R u+rwX,go+rX,go-w "$ROOT"
SIZE_KB=$(du -sk "$ROOT" | cut -f1)

echo "== .deb"
DEB="$BUILD/deb"
cp -a "$ROOT" "$DEB"
mkdir -p "$DEB/DEBIAN"
cat > "$DEB/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION
Architecture: amd64
Maintainer: $MAINTAINER
Installed-Size: $SIZE_KB
Depends: python3 (>= 3.14~), python3 (<< 3.15), python3-gi, python3-yaml, gir1.2-gtk-4.0, gir1.2-adw-1, gir1.2-secret-1, libfuse2t64 | libfuse2, fuse3 | fuse, libsecret-tools, systemd
Section: net
Priority: optional
Homepage: $HOMEPAGE
Description: $SUMMARY
 Mounts your iCloud Drive as a folder in your home and keeps it in sync,
 with an app to sign in and choose what syncs, and a panel icon in GNOME.
EOF
(cd "$DEB" && find usr -type f -exec md5sum {} + > DEBIAN/md5sums)
dpkg-deb --root-owner-group -Zxz --build "$DEB" "$DIST/iCloudDrive-$VERSION.deb" >/dev/null
echo "   $DIST/iCloudDrive-$VERSION.deb"

echo "== .rpm"
SPEC="$BUILD/$NAME.spec"
cat > "$SPEC" <<EOF
Name:           $NAME
Version:        $VERSION
Release:        1
Summary:        $SUMMARY
License:        MIT and Proprietary
URL:            $HOMEPAGE
BuildArch:      x86_64
# The venv's libraries are private: don't advertise or chase what's in them.
AutoReqProv:    no
Requires:       python(abi) = 3.14
Requires:       python3-gobject, python3-pyyaml, gtk4, libadwaita, libsecret
Requires:       fuse, fuse-libs, systemd

%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none

%description
Mounts your iCloud Drive as a folder in your home and keeps it in sync,
with an app to sign in and choose what syncs, and a panel icon in GNOME.

%install
cp -a "$ROOT"/. %{buildroot}/

%files
$LIB
/usr/bin/icloud-drive
/usr/bin/icloudctl
/usr/share/applications/$APP_ID.desktop
/usr/share/icons/hicolor/scalable/apps/$APP_ID.svg
/usr/share/icons/hicolor/symbolic/apps/*.svg
/usr/share/gnome-shell/extensions/$UUID
%doc /usr/share/doc/$NAME
EOF
RPMBUILD="${RPMBUILD:-$(command -v rpmbuild || echo "$SRC/packaging/rpmbuild.sh")}"
"$RPMBUILD" -bb --quiet --define "_topdir $BUILD/rpm" --define "_dbpath $BUILD/rpmdb" --define "_rpmdir $BUILD/rpm/out" "$SPEC" >/dev/null
mv "$BUILD"/rpm/out/*/"$NAME-$VERSION-1".*.rpm "$DIST/iCloudDrive-$VERSION.rpm"
echo "   $DIST/iCloudDrive-$VERSION.rpm"
