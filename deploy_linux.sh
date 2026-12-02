#!/usr/bin/env bash

export APP_NAME=$(sed -n 's/^project( *\([A-Za-z0-9_-]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export APP_VERSION=$(sed -n 's/^project(.*VERSION \([0-9.]*\).*/\1/p' CMakeLists.txt 2>/dev/null)
export GIT_VERSION=$(git rev-parse --short HEAD)

#export APP_NAME_CASE=${APP_NAME,,}   # lowercase
export APP_NAME_CASE=$APP_NAME        # not lowercase

# Detect the (host) OS architecture
export ARCH=$(uname -m)

# Target architecture for packaging (override with $PKG_ARCH for cross-compilation)
case "${PKG_ARCH:-$ARCH}" in
  x64|x86_64)    PKG_ARCH="x64";   LD_ARCH="x86_64"  ;;
  arm64|aarch64) PKG_ARCH="arm64"; LD_ARCH="aarch64" ;;
  *) echo "Unsupported architecture: ${PKG_ARCH:-$ARCH}" 1>&2; exit 1 ;;
esac

echo "> $APP_NAME packager (Linux $PKG_ARCH) [v$APP_VERSION]"

## HELP ########################################################################

# Usage: ./deploy_linux.sh [--deploy <mode>] [--upload <target>] [-c]
# -c, --contribs                  use the libraries built in contribs/
# --deploy auto                   same as 'unsigned' (default)
# --deploy unsigned               AppImage + tar.gz
# --deploy signed                 not applicable
# --deploy store                  not applicable
# --upload custom                 upload the packages to a custom URL (not implemented yet)
# --upload store                  not applicable

# Environment variables:
# - PKG_ARCH                      target architecture (x64 or arm64, default: host architecture)
# - BUILD_DIR                     CMake build directory (default 'build')
# - QT_ROOT_DIR                   Qt installation path (set on GitHub action runners by install-qt-action)

## SETTINGS ####################################################################

# CMake build directory
BUILD_DIR="${BUILD_DIR:-build}"

# Staging directory, populated by 'cmake --install'
APP_DIR="appdir"

#export MAPLIBRE_VERSION=4.0.0

#export QT_VERSION=6.12.1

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

[[ "$deploy_mode" =~ ^(auto|unsigned)$ ]] || { echo "--deploy <auto|unsigned>" 1>&2; exit 1; }
[[ "$upload_target" =~ ^(none|custom)$ ]] || { echo "--upload <custom>" 1>&2; exit 1; }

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

#unset LD_LIBRARY_PATH; #unset QT_PLUGIN_PATH;

if [[ $use_contribs = true ]] ; then
  export LD_LIBRARY_PATH=$(pwd)/contribs/src/env/linux_$LD_ARCH/usr/lib/:$LD_LIBRARY_PATH
fi

if [[ -n "${QT_ROOT_DIR:-}" ]] ; then
  # make sure linuxdeploy resolves the Qt libraries (the installed binary has no build RPATH)
  export LD_LIBRARY_PATH=$QT_ROOT_DIR/lib/:$LD_LIBRARY_PATH

  # cleanup undeployable Qt plugins (present, but missing their own dependencies)
  # only if we are on a GitHub Action server, because this remove the plugins from the Qt directory
  echo '---- Remove undeployable Qt plugins'
  sudo rm $QT_ROOT_DIR/plugins/position/libqtposition_nmea.so
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlmimer.so
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlmysql.so
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqloci.so
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlodbc.so
  sudo rm $QT_ROOT_DIR/plugins/sqldrivers/libqsqlpsql.so
fi

## linuxdeploy INSTALL #########################################################

echo '---- Prepare linuxdeploy + plugins'

# linuxdeploy and plugins
if [ ! -x contribs/deploy/linuxdeploy-$LD_ARCH.AppImage ]; then
  wget -c -nv "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-$LD_ARCH.AppImage" -P contribs/deploy/
  wget -c -nv "https://github.com/linuxdeploy/linuxdeploy-plugin-appimage/releases/download/continuous/linuxdeploy-plugin-appimage-$LD_ARCH.AppImage" -P contribs/deploy/
  wget -c -nv "https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-$LD_ARCH.AppImage" -P contribs/deploy/
fi
chmod a+x contribs/deploy/linuxdeploy-$LD_ARCH.AppImage
chmod a+x contribs/deploy/linuxdeploy-plugin-appimage-$LD_ARCH.AppImage
chmod a+x contribs/deploy/linuxdeploy-plugin-qt-$LD_ARCH.AppImage

# linuxdeploy-plugin-qt hacks
#export QMAKE="qmake6" # force Qt6, if you have Qt5 installed
#export NO_STRIP=true  # workaround, strip not working on modern binutils

# linuxdeploy-plugin-qt settings
export EXTRA_QT_MODULES="svg;waylandcompositor;"
export EXTRA_QT_PLUGINS=""
export EXTRA_PLATFORM_PLUGINS="libqwayland.so" # Qt 6.10+
#export EXTRA_PLATFORM_PLUGINS="libqwayland-egl.so;libqwayland-generic.so" # Qt 5+
export QML_SOURCES_PATHS="$(pwd)/qml/"
export QML_MODULES_PATHS=""

## APP INSTALL #################################################################

echo '---- Running cmake install'
rm -rf $APP_DIR/
cmake --install $BUILD_DIR --prefix $APP_DIR/usr || exit 1

#echo '---- Installation directory content recap (after cmake install):'
#find $APP_DIR/

## PACKAGE (AppImage) ##########################################################

echo '---- Running AppImage packager'
export LDAI_NO_APPSTREAM=1 # skip appimagetool's AppStream metadata validation (appstreamcli)
./contribs/deploy/linuxdeploy-$LD_ARCH.AppImage --appdir $APP_DIR --plugin qt --output appimage
mv $APP_NAME-$LD_ARCH.AppImage $APP_NAME-$APP_VERSION-linux-$PKG_ARCH.AppImage

#echo '---- Installation directory content recap (after linuxdeploy):'
#find $APP_DIR/

## PACKAGE (archive) ###########################################################

echo '---- Reorganize appdir into a regular directory'
mkdir $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/bin/* $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/lib/* $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/plugins $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/qml $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/share/metainfo/$APP_NAME_CASE.metainfo.xml $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/share/applications/$APP_NAME_CASE.desktop $APP_DIR/$APP_NAME/
mv $APP_DIR/usr/share/pixmaps/$APP_NAME_CASE.svg $APP_DIR/$APP_NAME/
printf '[Paths]\nPrefix = .\nPlugins = plugins\nImports = qml\n' > $APP_DIR/$APP_NAME/qt.conf
printf '#!/bin/sh\nappname=`basename $0 | sed s,\.sh$,,`\ndirname=`dirname $0`\nexport LD_LIBRARY_PATH=$dirname\n$dirname/$appname' > $APP_DIR/$APP_NAME/$APP_NAME_CASE.sh
chmod +x $APP_DIR/$APP_NAME/$APP_NAME_CASE.sh

#echo '---- MapLibre deployment hack'
#cp -r $QT_ROOT_DIR/qml/MapLibre/ $APP_DIR/$APP_NAME/qml/MapLibre/
#cp $QT_ROOT_DIR/plugins/geoservices/libqtgeoservices_maplibre.so $APP_DIR/$APP_NAME/plugins/geoservices/libqtgeoservices_maplibre.so
#cp $QT_ROOT_DIR/lib/libQMapLibre.so.$MAPLIBRE_VERSION            $APP_DIR/$APP_NAME/libQMapLibre.so.4
#cp $QT_ROOT_DIR/lib/libQMapLibreLocation.so.$MAPLIBRE_VERSION    $APP_DIR/$APP_NAME/libQMapLibreLocation.so.4

#echo '---- WebEngine deployment hack'
#mkdir -p $APP_DIR/$APP_NAME/plugins/webview
#cp $QT_ROOT_DIR/plugins/webview/libqtwebview_webengine.so  $APP_DIR/$APP_NAME/plugins/webview/libqtwebview_webengine.so
#cp $QT_ROOT_DIR/lib/libQt6WebEngineCore.so.$QT_VERSION     $APP_DIR/$APP_NAME/libQt6WebEngineCore.so.6
#cp $QT_ROOT_DIR/lib/libQt6WebEngineQuick.so.$QT_VERSION    $APP_DIR/$APP_NAME/libQt6WebEngineQuick.so.6
#cp $QT_ROOT_DIR/lib/libQt6WebChannel.so.$QT_VERSION        $APP_DIR/$APP_NAME/libQt6WebChannel.so.6
#cp $QT_ROOT_DIR/lib/libQt6WebChannelQuick.so.$QT_VERSION   $APP_DIR/$APP_NAME/libQt6WebChannelQuick.so.6
#cp $QT_ROOT_DIR/libexec/QtWebEngineProcess                 $APP_DIR/$APP_NAME/QtWebEngineProcess
#cp -r $QT_ROOT_DIR/resources $APP_DIR/$APP_NAME/resources
#rm $APP_DIR/$APP_NAME/resources/qtwebengine_devtools_resources.pak

echo '---- Compressing package'
cd $APP_DIR
tar zcvf ../$APP_NAME-$APP_VERSION-linux-$PKG_ARCH.tar.gz $APP_NAME/
cd ..

## UPLOAD ######################################################################

case "$upload_target" in
  custom)
  : # TODO
  ;;
esac
