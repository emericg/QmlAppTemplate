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

## ARGUMENTS ###################################################################

use_contribs=false
create_package=false
upload_package=false

while [[ $# -gt 0 ]]
do
case $1 in
  -c|--contribs)
  use_contribs=true
  ;;
  -p|--package)
  create_package=true
  ;;
  -u|--upload)
  upload_package=true
  ;;
  *)
  echo "> Unknown argument '$1'"
  ;;
esac
shift # skip argument or value
done

## CHECKS ######################################################################

if [ ! -f CMakeLists.txt ] || [ ! -f "${0##*/}" ] || [ -z "$APP_NAME" ]; then
  echo "This script MUST be run from the project root directory (where CMakeLists.txt is)" 1>&2
  exit 1
fi

if [ ! -f "$BUILD_DIR/cmake_install.cmake" ]; then
  echo "No CMake build found in '$BUILD_DIR/' (configure and build first, or set \$BUILD_DIR)" 1>&2
  exit 1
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

#echo '---- Installation directory content recap (after windeployqt):'
#find $APP_DIR/bin/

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

mv $APP_DIR/bin $APP_NAME

## PACKAGE (zip) ###############################################################

if [[ $create_package = true ]] ; then
  echo '---- Compressing package'
  7z a $APP_NAME-$APP_VERSION-windows-$PKG_ARCH.zip $APP_NAME
fi

## PACKAGE (NSIS) ##############################################################

if [[ $create_package = true ]] ; then
  echo '---- Creating installer'
  rm -rf platforms/windows/nsis/$APP_NAME/ platforms/windows/nsis/*.exe
  mv $APP_NAME platforms/windows/nsis/$APP_NAME
  makensis -DAPPNAME=$APP_NAME -DPKG_ARCH=$PKG_ARCH \
           -DVERSIONMAJOR=$VERSION_MAJOR -DVERSIONMINOR=$VERSION_MINOR -DVERSIONBUILD=$VERSION_PATCH \
           platforms/windows/nsis/setup.nsi || exit 1
  mv platforms/windows/nsis/*.exe $APP_NAME-$APP_VERSION-windows-$PKG_ARCH.exe
fi

## UPLOAD ######################################################################

if [[ $upload_package = true ]] ; then
  : # TODO: upload package
fi
