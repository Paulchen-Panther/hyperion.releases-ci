#!/usr/bin/env bash
# Cross compiles the Hyperion DEB package for armhf on an amd64 host (no Docker and no emulated compiler).
#
#  ubuntu      : Debian multiarch cross build (armv7) inside an amd64 chroot of the target codename
#  debian      : Raspbian (armv6) sysroot + clang inside an amd64 Debian chroot of the target codename,
#                because Debian's armhf cross compiler generates armv7 code
#
# Required environment: DISTRIBUTION, CODENAME, SOURCE_DIR, DEPLOY_DIR, VERSION, BUILD_MESSAGE
# Optional environment: CMAKE_VERSION
set -euo pipefail

: "${DISTRIBUTION:?}" "${CODENAME:?}" "${SOURCE_DIR:?}" "${DEPLOY_DIR:?}" "${VERSION:?}" "${BUILD_MESSAGE:?}"
CMAKE_VERSION="${CMAKE_VERSION:-3.28.3}"
ACTION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

WORK_DIR="/var/tmp/hyperion-crossbuild"
CHROOT="${WORK_DIR}/chroot"
KEYRING_DIR="${WORK_DIR}/keyrings"
export DEBIAN_FRONTEND=noninteractive

mkdir -p "${KEYRING_DIR}" "${DEPLOY_DIR}"

in_chroot() { chroot "${CHROOT}" /usr/bin/env -i HOME=/root LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'exec "$@"' sh "$@"; }

cleanup() {
  for mount_point in source deploy dev/pts dev proc; do
    mountpoint -q "${CHROOT}/${mount_point}" && umount -l "${CHROOT}/${mount_point}" || true
  done
}
trap cleanup EXIT

# Extracts the newest <package> from <mirror> into <dir>
fetch_keyring() { # <mirror> <pool path> <package> <dir>
  local file
  file=$(curl -fsSL "$1/$2/" | grep -o "$3_[0-9][^\"]*_all\.deb" | sort -uV | tail -1)
  curl -fsSL "$1/$2/${file}" -o "${KEYRING_DIR}/$3.deb"
  mkdir -p "$4" && dpkg-deb -x "${KEYRING_DIR}/$3.deb" "$4"
}

# --- mirrors -------------------------------------------------------------------------------------
if [[ ${DISTRIBUTION} == ubuntu ]]; then
  BUILD_MIRROR="http://archive.ubuntu.com/ubuntu"
  TARGET_MIRROR="http://ports.ubuntu.com/ubuntu-ports"
  COMPONENTS="main universe"
  SUITES="${CODENAME} ${CODENAME}-updates ${CODENAME}-security"
  KEYRING="/usr/share/keyrings/ubuntu-archive-keyring.gpg"
else
  BUILD_MIRROR="http://deb.debian.org/debian"
  TARGET_MIRROR="${BUILD_MIRROR}"
  COMPONENTS="main"
  SUITES="${CODENAME}"
  # The keyring of the runner does not know the keys of recent Debian releases
  fetch_keyring "${BUILD_MIRROR}" pool/main/d/debian-archive-keyring debian-archive-keyring "${KEYRING_DIR}/debian"
  KEYRING="${KEYRING_DIR}/debian/usr/share/keyrings/debian-archive-keyring.gpg"
fi

deb822() { # <uri> <suites> <components> <architectures> <signed-by>
  printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: %s\nArchitectures: %s\nSigned-By: %s\n\n' "$@"
}

# --- packages ------------------------------------------------------------------------------------
if [[ ${CODENAME} == jammy ]]; then
  SERIALPORT="libqt6serialport6-dev"
  WEBSOCKETS="libqt6websockets6-dev"
else
  SERIALPORT="qt6-serialport-dev"
  WEBSOCKETS="qt6-websockets-dev"
fi

# Same set as the Docker images
TARGET_DEV_PACKAGES=(
  qt6-base-dev "${SERIALPORT}" "${WEBSOCKETS}" libqt6sql6-sqlite libxkbcommon-dev libvulkan-dev libgl1-mesa-dev
  libpython3-dev libusb-1.0-0-dev libcec-dev libp8-platform-dev libudev-dev libavahi-core-dev
  libavahi-compat-libdnssd-dev zlib1g-dev libasound2-dev libjpeg-dev libturbojpeg0-dev libmbedtls-dev
  libftdi1-dev libssl-dev libglib2.0-dev libdrm-dev libpipewire-0.3-dev libspa-0.2-dev
)
if [[ ${DISTRIBUTION} == ubuntu ]]; then
  TARGET_DEV_PACKAGES+=(libxcb-util0-dev libxcb-randr0-dev libxcb-shm0-dev libxcb-render0-dev libxcb-image0-dev libxrandr-dev libxrender-dev)
fi

# Tools running on the build machine
HOST_PACKAGES=(
  apt build-essential devscripts fakeroot debhelper libdistro-info-perl git curl ca-certificates xz-utils
  ninja-build pkg-config python3 python3-jsonschema python3-jinja2 qt6-base-dev-tools
)
if [[ ${DISTRIBUTION} == ubuntu ]]; then
  HOST_PACKAGES+=(crossbuild-essential-armhf)
else
  HOST_PACKAGES+=(clang lld)
fi

# --- build chroot (amd64, target codename) -------------------------------------------------------
echo "::group::Create ${CODENAME} build chroot"
rm -rf "${CHROOT}"
mmdebstrap --variant=minbase --arch=amd64 --keyring="${KEYRING}" --components="${COMPONENTS}" \
  --include="$(IFS=,; echo "${HOST_PACKAGES[*]}")" \
  "${CODENAME}" "${CHROOT}" "${BUILD_MIRROR}"

mkdir -p "${CHROOT}"/{source,deploy,proc,dev/pts}
mount --bind "${SOURCE_DIR}" "${CHROOT}/source"
mount --bind "${DEPLOY_DIR}" "${CHROOT}/deploy"
mount --bind /dev "${CHROOT}/dev"
mount --bind /dev/pts "${CHROOT}/dev/pts"
mount -t proc proc "${CHROOT}/proc"
echo "::endgroup::"

# CMake from Kitware, the distributions ship partly older versions than required
echo "::group::Install CMake ${CMAKE_VERSION}"
curl -fsSL "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-linux-x86_64.sh" -o "${CHROOT}/tmp/cmake.sh"
in_chroot sh /tmp/cmake.sh --skip-license --prefix=/usr/local --exclude-subdir
rm -f "${CHROOT}/tmp/cmake.sh"
echo "::endgroup::"

# --- target libraries ----------------------------------------------------------------------------
if [[ ${DISTRIBUTION} == ubuntu ]]; then
  # Multiarch: armv7 libraries are installed next to the amd64 build tools
  echo "::group::Install armhf libraries"
  install -D -m644 "${KEYRING}" "${CHROOT}/usr/share/keyrings/hyperion-archive-keyring.gpg"
  rm -f "${CHROOT}"/etc/apt/sources.list "${CHROOT}"/etc/apt/sources.list.d/*
  {
    deb822 "${BUILD_MIRROR}"  "${SUITES}" "${COMPONENTS}" amd64 /usr/share/keyrings/hyperion-archive-keyring.gpg
    deb822 "${TARGET_MIRROR}" "${SUITES}" "${COMPONENTS}" armhf /usr/share/keyrings/hyperion-archive-keyring.gpg
  } > "${CHROOT}/etc/apt/sources.list.d/hyperion.sources"
  in_chroot dpkg --add-architecture armhf
  in_chroot apt-get update
  in_chroot apt-get -y dist-upgrade
  in_chroot apt-get -y install crossbuild-essential-armhf "${TARGET_DEV_PACKAGES[@]/%/:armhf}"
  echo "::endgroup::"
  BUILD_ENV=()
else
  # Raspbian (armv6) sysroot, package installation runs under QEMU but nothing is compiled with it
  echo "::group::Create Raspbian ${CODENAME} sysroot"
  fetch_keyring "http://archive.raspbian.org/raspbian" pool/main/r/raspbian-archive-keyring raspbian-archive-keyring "${KEYRING_DIR}/raspbian"
  fetch_keyring "http://archive.raspberrypi.org/debian" pool/main/r/raspberrypi-archive-keyring raspberrypi-archive-keyring "${KEYRING_DIR}/raspberrypi"
  RASPBIAN_KEYRING="${KEYRING_DIR}/raspbian/usr/share/keyrings/raspbian-archive-keyring.gpg"
  RASPBERRYPI_KEYRING="${KEYRING_DIR}/raspberrypi/usr/share/keyrings/raspberrypi-archive-keyring.gpg"

  RASPBIAN_SUITES="${CODENAME}"
  if curl -fsSL "http://archive.raspbian.org/raspbian/dists/${CODENAME}/Release" | grep -qx "Suite: testing"; then
    RASPBIAN_SUITES="${CODENAME} ${CODENAME}-staging"
  fi

  SYSROOT_PACKAGES=("${TARGET_DEV_PACKAGES[@]}" g++ libc6-dev)
  # libraspberrypi-dev (DispmanX) is not available for trixie and newer
  if [[ ${CODENAME} != @(trixie|forky) ]]; then
    SYSROOT_PACKAGES+=(libraspberrypi-dev)
  fi

  rm -rf "${CHROOT}/sysroot"
  {
    deb822 "http://archive.raspbian.org/raspbian/" "${RASPBIAN_SUITES}" main armhf "${RASPBIAN_KEYRING}"
    [[ ${CODENAME} == @(trixie|forky) ]] || deb822 "http://archive.raspberrypi.org/debian/" "${CODENAME}" main armhf "${RASPBERRYPI_KEYRING}"
  } > "${WORK_DIR}/raspbian.sources"
  mmdebstrap --variant=minbase --arch=armhf \
    --include="$(IFS=,; echo "${SYSROOT_PACKAGES[*]}")" \
    "${CODENAME}" "${CHROOT}/sysroot" "${WORK_DIR}/raspbian.sources"
  echo "::endgroup::"
  BUILD_ENV=(SYSROOT=/sysroot CROSS_TOOLCHAIN_FILE=/source/debian/toolchain-armv6.cmake)
fi

# --- build ---------------------------------------------------------------------------------------
install -m755 "${ACTION_DIR}/chroot-build.sh" "${CHROOT}/usr/local/bin/hyperion-chroot-build"
echo "::group::Build Hyperion ${VERSION} (${DISTRIBUTION} ${CODENAME} armhf)"
in_chroot env "${BUILD_ENV[@]}" \
  CODENAME="${CODENAME}" VERSION="${VERSION}" BUILD_MESSAGE="${BUILD_MESSAGE}" \
  hyperion-chroot-build
echo "::endgroup::"
