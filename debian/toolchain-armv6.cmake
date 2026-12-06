# Cross compiles for Raspbian (armv6, hard float) on an amd64 host using clang and a Raspbian sysroot.
# Debian's armhf cross compiler targets armv7, whose runtime objects (libgcc, crt) would end up in the binaries.
# clang picks up the Raspbian (armv6) GCC runtime from the sysroot.
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR armv6l)

set(CMAKE_SYSROOT "$ENV{SYSROOT}")
set(_triple arm-linux-gnueabihf)

set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_C_COMPILER_TARGET ${_triple})
set(CMAKE_CXX_COMPILER_TARGET ${_triple})

# Target and sysroot are part of the flags, as sub-builds (ExternalProject) inherit only the flags but not this file
set(_flags "--target=${_triple} --sysroot=${CMAKE_SYSROOT} -march=armv6 -mfpu=vfp -mfloat-abi=hard")
set(CMAKE_C_FLAGS_INIT "${_flags}")
set(CMAKE_CXX_FLAGS_INIT "${_flags}")
foreach(_type EXE SHARED MODULE)
	set(CMAKE_${_type}_LINKER_FLAGS_INIT "-fuse-ld=lld --target=${_triple} --sysroot=${CMAKE_SYSROOT}")
endforeach()

set(CMAKE_FIND_ROOT_PATH "${CMAKE_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

set(ENV{PKG_CONFIG_SYSROOT_DIR} "${CMAKE_SYSROOT}")
set(ENV{PKG_CONFIG_LIBDIR} "${CMAKE_SYSROOT}/usr/lib/${_triple}/pkgconfig:${CMAKE_SYSROOT}/usr/lib/pkgconfig:${CMAKE_SYSROOT}/usr/share/pkgconfig")
