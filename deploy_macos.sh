#!/usr/bin/env bash

export APP_NAME=$(sed -n 's/^project( *\([A-Za-z0-9_-]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export APP_VERSION=$(sed -n 's/^project(.*VERSION \([0-9.]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export GIT_VERSION=$(git rev-parse --short HEAD)

# CMake build directory
BUILD_DIR="${BUILD_DIR:-build}"

# Target architecture(s), from the CMake build configuration (host architecture if not set)
OSX_ARCHS=$(sed -n 's/^CMAKE_OSX_ARCHITECTURES:[A-Z]*=//p' "$BUILD_DIR/CMakeCache.txt" 2>/dev/null)
if [[ "$OSX_ARCHS" == *x86_64* && "$OSX_ARCHS" == *arm64* ]]; then
  PKG_ARCH="universal"
else
  PKG_ARCH="${OSX_ARCHS:-$(uname -m)}"
fi

echo "> $APP_NAME packager (macOS $PKG_ARCH) [v$APP_VERSION]"

## SETTINGS ####################################################################

# Staging directory, populated by 'cmake --install'
APP_DIR="appdir"

## ARGUMENTS ###################################################################

use_contribs=false
notarize_bundle=false
create_package=false
upload_package=false

while [[ $# -gt 0 ]]
do
case $1 in
  -c|--contribs)
  use_contribs=true
  ;;
  -n|--notarize)
  notarize_bundle=true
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

if [ "$(id -u)" == "0" ]; then
  echo "This script MUST NOT be run as root" 1>&2
  exit 1
fi

if [ ! -f CMakeLists.txt ] || [ ! -f "${0##*/}" ] || [ -z "$APP_NAME" ]; then
  echo "This script MUST be run from the project root directory (where CMakeLists.txt is)" 1>&2
  exit 1
fi

if [ ! -f "$BUILD_DIR/cmake_install.cmake" ]; then
  echo "No CMake build found in '$BUILD_DIR/' (configure and build first, or set \$BUILD_DIR)" 1>&2
  exit 1
fi

## PREP WORK ###################################################################

if [[ $use_contribs = true ]] ; then
  export LD_LIBRARY_PATH=$(pwd)/contribs/src/env/macOS_x86_64/usr/lib/:$(pwd)/contribs/src/env/macOS_arm64/usr/lib/:$LD_LIBRARY_PATH
fi

if [[ -n "${QT_ROOT_DIR:-}" ]]; then
  # cleanup undeployable Qt plugins (present, but missing their own dependencies)
  # only if we are on a GitHub Action server, because this remove the plugins from the Qt directory
  echo '---- Remove undeployable Qt plugins'
  sudo rm $QT_ROOT_DIR/plugins/position/libqtposition_nmea.dylib
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlmimer.dylib
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlodbc.dylib
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlpsql.dylib
fi

## APP INSTALL #################################################################

echo '---- Running cmake install'
rm -rf $APP_DIR/
cmake --install $BUILD_DIR --prefix $APP_DIR || exit 1

#echo '---- Installation directory content recap (after cmake install):'
#find $APP_DIR/

## APP DEPLOY ##################################################################

echo '---- Running macdeployqt'
# make sure macdeployqt resolves the Qt frameworks (the installed bundle has no build RPATH)
macdeployqt_libpath=""
if [[ -n "${QT_ROOT_DIR:-}" ]] ; then
  macdeployqt_libpath="-libpath=$QT_ROOT_DIR/lib"
fi
if [[ $notarize_bundle = true && -n "${MACOS_CERTIFICATE_NAME:-}" ]] ; then
  macdeployqt $APP_DIR/$APP_NAME.app -qmldir=qml/ $macdeployqt_libpath -hardened-runtime -timestamp -appstore-compliant -codesign=$MACOS_CERTIFICATE_NAME
else
  macdeployqt $APP_DIR/$APP_NAME.app -qmldir=qml/ $macdeployqt_libpath
fi

#echo '---- Installation directory content recap (after macdeployqt):'
#find $APP_DIR/

## PACKAGE (zip) ###############################################################

if [[ $create_package = true ]] ; then
  echo '---- Compressing package'
  cd $APP_DIR/
  zip -r -y -X ../$APP_NAME-$APP_VERSION-macOS.zip $APP_NAME.app
  cd ..
fi

## UPLOAD ######################################################################

if [[ $upload_package = true ]] ; then
  : # TODO: upload package
fi
