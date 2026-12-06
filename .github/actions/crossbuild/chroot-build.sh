#!/usr/bin/env bash
# Runs inside the build chroot: creates the Debian packaging metadata and builds the armhf package.
# Required environment: CODENAME, VERSION, BUILD_MESSAGE
set -euo pipefail

export DEBFULLNAME="Hyperion Project"
export DEBEMAIL="admin@hyperion-project.org"

git config --global --add safe.directory '*'
cd /source

mkdir -p debian/source
if [[ ${VERSION} == *-* ]]; then echo "3.0 (quilt)"; else echo "3.0 (native)"; fi > debian/source/format
echo 10 > debian/compat
dch --create --distribution "${CODENAME}" --package hyperion -v "${VERSION}~${CODENAME}" "${BUILD_MESSAGE}"
cp -f LICENSE debian/copyright
sed "s/@ARCHITECTURE@/armhf/g; s/@STANDARDS_VERSION@/${VERSION%[-+]*}/g" debian/control.in > debian/control

# -d: the build dependencies are not declared, the libraries are installed for the target architecture beforehand
dpkg-buildpackage -aarmhf -d -b -uc -us

cp -f ../hyperion_*.deb /deploy/
