#!/usr/bin/env bash

export APP_NAME=$(sed -n 's/^project( *\([A-Za-z0-9_-]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export APP_VERSION=$(sed -n 's/^project(.*VERSION \([0-9.]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export GIT_VERSION=$(git rev-parse --short HEAD)

# Detect the (host) OS architecture
export ARCH=$(uname -m)

# Target architecture for packaging (override with $PKG_ARCH for cross-compilation)
case "${PKG_ARCH:-$ARCH}" in
  x64|x86_64)    PKG_ARCH="x64";   LD_ARCH="x86_64"  ;;
  arm64|aarch64) PKG_ARCH="arm64"; LD_ARCH="aarch64" ;;
  *) echo "Unsupported architecture: ${PKG_ARCH:-$ARCH}" 1>&2; exit 1 ;;
esac

echo "> $APP_NAME packager (Windows $PKG_ARCH) [v$APP_VERSION]"

## HELP ########################################################################

# Usage: ./deploy_windows.sh [--deploy <mode>] [--upload <target>] [-c]
# -c, --contribs                  use the libraries built in contribs/
# --deploy auto                   same as 'unsigned' (default)
# --deploy unsigned               zip + NSIS installer
# --deploy signed                 Authenticode signed zip + NSIS installer (not implemented yet)
# --deploy store                  MSIX package for the Microsoft Store (unsigned, the Store signs it)
# --upload custom                 upload the packages to a custom URL (not implemented yet)
# --upload store                  upload the store package to the store (implies '--deploy store')

# Environment variables:
# - PKG_ARCH                      target architecture (x64 or arm64, default: host architecture)
# - BUILD_DIR                     CMake build directory (default 'build')
# - QT_ROOT_DIR                   Qt installation path (set on GitHub action runners by install-qt-action)
# - MSIX_IDENTITY_NAME            '--deploy store', Package/Identity/Name (Partner Center, "Product identity")
# - MSIX_PUBLISHER                '--deploy store', Package/Identity/Publisher ("CN=...")
# - MSIX_PUBLISHER_DISPLAY_NAME   '--deploy store', Package/Properties/PublisherDisplayName
# - WINDOWS_CERTIFICATE_FILE      '--deploy store', optional .pfx whose subject matches MSIX_PUBLISHER, signs an additional copy of the MSIX for sideloading
# - WINDOWS_CERTIFICATE_PASSWORD  password of that .pfx

## SETTINGS ####################################################################

# CMake build directory
BUILD_DIR="${BUILD_DIR:-build}"

# Staging directory, populated by 'cmake --install'
APP_DIR="appdir"

# Windows version (for NSIS, MSIX) # the last 0 is padding required for the Microsoft Store
IFS=. read -r VERSION_MAJOR VERSION_MINOR VERSION_PATCH _ <<< "$APP_VERSION"
VERSION_MAJOR=${VERSION_MAJOR:-0}
VERSION_MINOR=${VERSION_MINOR:-0}
VERSION_PATCH=${VERSION_PATCH:-0}
APP_VERSION_WIN="$VERSION_MAJOR.$VERSION_MINOR.$VERSION_PATCH.0"

# MSIX staging directory and packages
MSIX_DIR="$APP_NAME-msix"
PACKAGE_MSIX="$APP_NAME-$APP_VERSION-windows-$PKG_ARCH.msix"
PACKAGE_MSIX_SIDELOAD="$APP_NAME-$APP_VERSION-windows-$PKG_ARCH-sideload.msix"

# Windows SDK tools (makeappx, signtool), from the PATH set by the MSVC environment, or the newest installed SDK
WINSDK_BIN="/c/Program Files (x86)/Windows Kits/10/bin"

## ARGUMENTS ###################################################################

use_contribs=false
deploy_mode="auto"
upload_target="none"

while [[ $# -gt 0 ]]
do
case $1 in
  -c|--contribs)
  use_contribs=true
  ;;
  --deploy)
  deploy_mode="$2"
  shift # skip value
  ;;
  --upload)
  upload_target="$2"
  shift # skip value
  ;;
esac
shift # skip argument or value
done

[[ "$deploy_mode" =~ ^(auto|unsigned|store)$ ]] || { echo "--deploy <auto|unsigned|store>" 1>&2; exit 1; }
[[ "$upload_target" =~ ^(none|custom|store)$ ]] || { echo "--upload <custom|store>" 1>&2; exit 1; }

## CHECKS ######################################################################

if [ ! -f CMakeLists.txt ] || [ ! -f "${0##*/}" ] || [ -z "$APP_NAME" ]; then
  echo "This script MUST be run from the project root directory (where CMakeLists.txt is)" 1>&2
  exit 1
fi

if [ ! -f "$BUILD_DIR/cmake_install.cmake" ]; then
  echo "No CMake build found in '$BUILD_DIR/' (configure and build first, or set \$BUILD_DIR)" 1>&2
  exit 1
fi

if [[ $upload_target = store ]] ; then
  if [[ $deploy_mode = auto ]] ; then
    deploy_mode="store"
  elif [[ $deploy_mode != store ]] ; then
    echo "'--upload store' uploads the store package, it can't be used with '--deploy $deploy_mode'" 1>&2
    exit 1
  fi
fi

## DEPLOY MODE #################################################################

# Find a Windows SDK tool, for the host architecture first
find_winsdk_tool()
{
  command -v "$1" 2>/dev/null && return
  ls "$WINSDK_BIN"/*/x64/"$1" "$WINSDK_BIN"/*/arm64/"$1" 2>/dev/null | sort -V | tail -n 1
}

if [[ $deploy_mode = auto ]]; then
  deploy_mode="unsigned"
fi

if [[ $deploy_mode = store ]]; then
  if [[ -z "${MSIX_IDENTITY_NAME:-}" || -z "${MSIX_PUBLISHER:-}" || -z "${MSIX_PUBLISHER_DISPLAY_NAME:-}" ]]; then
    echo "'--deploy store' needs the MSIX identity (MSIX_IDENTITY_NAME, MSIX_PUBLISHER, MSIX_PUBLISHER_DISPLAY_NAME)" 1>&2
    exit 1
  fi
  MAKEAPPX=$(find_winsdk_tool makeappx.exe)
  if [[ -z "$MAKEAPPX" ]]; then
    echo "makeappx.exe not found (Windows SDK)" 1>&2
    exit 1
  fi
  if [[ -n "${WINDOWS_CERTIFICATE_FILE:-}" ]]; then
    if [[ ! -f "$WINDOWS_CERTIFICATE_FILE" ]]; then
      echo "WINDOWS_CERTIFICATE_FILE '$WINDOWS_CERTIFICATE_FILE' not found" 1>&2
      exit 1
    fi
    SIGNTOOL=$(find_winsdk_tool signtool.exe)
    if [[ -z "$SIGNTOOL" ]]; then
      echo "signtool.exe not found (Windows SDK)" 1>&2
      exit 1
    fi
  fi
fi

if [[ $upload_target = store ]]; then
  echo "'--upload store' isn't implemented on Windows yet" 1>&2
  exit 1
fi

if [[ $deploy_mode = store ]]; then
  echo "> Deploy mode: store (MSIX $APP_VERSION_WIN, $PKG_ARCH)"
else
  echo "> Deploy mode: unsigned (zip + NSIS installer)"
fi

## PREP WORK ###################################################################

if [[ -n "${QT_ROOT_DIR:-}" ]]; then
  # cleanup undeployable Qt plugins (present, but missing their own dependencies)
  # only if we are on a GitHub Action server, because this remove the plugins from the Qt directory
  echo '---- Remove undeployable Qt plugins'
  sudo rm $QT_ROOT_DIR/plugins/position/qtposition_nmea.dll
fi

## APP INSTALL #################################################################

echo '---- Running cmake install'
rm -rf $APP_DIR/ $APP_NAME/
cmake --install $BUILD_DIR --prefix $APP_DIR || exit 1

#echo '---- Installation directory content recap (after cmake install):'
#find $APP_DIR/

## APP DEPLOY ##################################################################

echo '---- Running windeployqt'
windeployqt $APP_DIR/bin/ --qmldir qml/

#echo '---- MapLibre deployment hack'
#cp $QT_ROOT_DIR/bin/QMapLibre.dll $APP_DIR/bin/QMapLibre.dll
#cp $QT_ROOT_DIR/bin/QMapLibreLocation.dll $APP_DIR/bin/QMapLibreLocation.dll

#echo '---- Clean installation directory'
#rm $APP_DIR/bin/qmltooling
#rm $APP_DIR/bin/generic
#rm $APP_DIR/bin/Qt6QuickControls2WindowsStyleImpl.dll
#rm $APP_DIR/bin/Qt6QuickControls2Windows.dll
#rm $APP_DIR/bin/Qt6QuickControls2UniversalStyleImpl.dll
#rm $APP_DIR/bin/Qt6QuickControls2Universal.dll
#rm $APP_DIR/bin/Qt6QuickControls2ImagineStyleImpl.dll
#rm $APP_DIR/bin/Qt6QuickControls2Imagine.dll
#rm $APP_DIR/bin/Qt6QuickControls2FusionStyleImpl.dll
#rm $APP_DIR/bin/Qt6QuickControls2Fusion.dll
#rm $APP_DIR/bin/Qt6QuickControls2BasicStyleImpl.dll
#rm $APP_DIR/bin/Qt6QuickControls2Basic.dll

#echo '---- Installation directory content recap (after windeployqt):'
#find $APP_DIR/bin/

mv $APP_DIR/bin $APP_NAME

## PACKAGE (zip) ###############################################################

if [[ $deploy_mode = unsigned ]]; then
  echo '---- Compressing package'
  7z a $APP_NAME-$APP_VERSION-windows-$PKG_ARCH.zip $APP_NAME
fi

## PACKAGE (NSIS) ##############################################################

if [[ $deploy_mode = unsigned ]]; then
  echo '---- Creating installer'
  rm -rf platforms/windows/nsis/$APP_NAME/ platforms/windows/nsis/*.exe
  mv $APP_NAME platforms/windows/nsis/$APP_NAME
  makensis -DAPPNAME=$APP_NAME -DPKG_ARCH=$PKG_ARCH \
           -DVERSIONMAJOR=$VERSION_MAJOR -DVERSIONMINOR=$VERSION_MINOR -DVERSIONBUILD=$VERSION_PATCH \
           platforms/windows/nsis/setup.nsi || exit 1
  mv platforms/windows/nsis/*.exe $APP_NAME-$APP_VERSION-windows-$PKG_ARCH.exe
fi

## PACKAGE (MSIX) ##############################################################

if [[ $deploy_mode = store ]]; then
  echo '---- Creating MSIX package'
  rm -rf $MSIX_DIR/ "$PACKAGE_MSIX" "$PACKAGE_MSIX_SIDELOAD"
  mv $APP_NAME $MSIX_DIR

  # Store packages get the MSVC runtime from the Microsoft.VCLibs dependency, not from vc_redist
  rm -f $MSIX_DIR/vc_redist*.exe
  cp -r platforms/windows/msix/Assets $MSIX_DIR/Assets
  sed -e "s|@MSIX_IDENTITY_NAME@|$MSIX_IDENTITY_NAME|" \
      -e "s|@MSIX_PUBLISHER@|$MSIX_PUBLISHER|" \
      -e "s|@MSIX_PUBLISHER_DISPLAY_NAME@|$MSIX_PUBLISHER_DISPLAY_NAME|" \
      -e "s|@MSIX_VERSION@|$APP_VERSION_WIN|" \
      -e "s|@MSIX_ARCH@|$PKG_ARCH|" \
      platforms/windows/msix/AppxManifest.xml.in > $MSIX_DIR/AppxManifest.xml || exit 1

  MSYS_NO_PATHCONV=1 "$MAKEAPPX" pack /o /d $MSIX_DIR /p "$PACKAGE_MSIX" || exit 1

  if [[ -n "${WINDOWS_CERTIFICATE_FILE:-}" ]]; then
    echo '---- Signing MSIX package (sideload copy)'
    cp "$PACKAGE_MSIX" "$PACKAGE_MSIX_SIDELOAD"
    MSYS_NO_PATHCONV=1 "$SIGNTOOL" sign /fd SHA256 \
      /f "$WINDOWS_CERTIFICATE_FILE" /p "$WINDOWS_CERTIFICATE_PASSWORD" \
      "$PACKAGE_MSIX_SIDELOAD" || exit 1
  fi
fi

## UPLOAD ######################################################################

case "$upload_target" in
  custom)
  : # TODO
  ;;
  store)
  : # TODO
  ;;
esac
