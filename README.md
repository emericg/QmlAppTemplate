# QmlAppTemplate

[![GitHub action](https://img.shields.io/github/actions/workflow/status/emericg/QmlAppTemplate/desktop_builds.yml?style=flat-square)](https://github.com/emericg/QmlAppTemplate/actions/workflows/desktop_builds.yml)
[![GitHub action](https://img.shields.io/github/actions/workflow/status/emericg/QmlAppTemplate/mobile_builds.yml?style=flat-square)](https://github.com/emericg/QmlAppTemplate/actions/workflows/mobile_builds.yml)
[![GitHub issues](https://img.shields.io/github/issues/emericg/QmlAppTemplate.svg?style=flat-square)](https://github.com/emericg/QmlAppTemplate/issues)
[![MIT license](https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square)](LICENSE.md)

## About

A Qt6 / QML application template, with a full set of visual controls, helper modules, as well as build and deploy scripts and CI setups.

#### Prerequisites

You will need a C++17 compiler and Qt 6.8+.  

For macOS and iOS builds, you'll need Xcode (15+) installed.  
For Windows builds, you'll need MSVC 2022 installed.  
For Android builds, you'll need the appropriates JDK (17) SDK (28+) and NDK (28+).  

> https://doc.qt.io/qt-6.8/supported-platforms.html

#### Supported platforms

- Linux (Ubuntu 22.04+)
- macOS 12+
- Windows 10+
- iOS 16+
- Android 9+ (API 28+)

#### Recent changes

> [!NOTE]
> QmlAppTemplate is now **CMake only**.

Qt 6.8 brings big changes and hard platform requirements, so I took this "opportunity" to modernize this template a bit. Let's embrace breaking everything! Again.

Both Qt 6 major and minor versions are full of breakages, it's just too much work to support a matrix of many different versions or build systems.

Maintaining both CMake and QMake variants of many things was just too much work, and both sides were suffering of less than ideal support.
Qt 6 is geared toward CMake, and latest Qt 6 releases are introducing even more tighly coupled features and tooling requirements anyway...

#### Building QmlAppTemplate

```bash
$ git clone https://github.com/emericg/QmlAppTemplate.git --recursive
$ cd QmlAppTemplate/
$ cmake -B build/
$ cmake --build build/
```

To build for Android and iOS, you should use the qt-cmake script from your Qt installation.

```bash
$ /path/to/Qt/bin/qt-cmake -B build/
$ cmake --build build/
```

## Content

#### C++ modules

> [AppUtils](thirdparty/AppUtils/README.md) Various general purpose helpers

> [MobileUI](https://github.com/emericg/MobileUI) Interact with Android and iOS UI

#### QML component library

> [ComponentLibrary](thirdparty/ComponentLibrary/README.md) Many themed or entirely new QML components

#### Icon library

> TODO

#### Deploy scripts

> [Linux](deploy_linux.sh) application ZIP and AppImage

> [macOS](deploy_macos.sh) application ZIP (with code signing available)

> [Windows](deploy_windows.sh) application ZIP and NSIS installer, or MSIX for the Microsoft Store

> [Android](deploy_android.sh) application APK, or AAB with Google Play upload (with code signing available)

> [iOS](deploy_ios.sh) application IPA, with TestFlight upload (code signing required)

#### GitHub CI workflows

These files are also useful to get an idea about the whole build and deploy process.

> [Desktop (CI builds)](.github/workflows/desktop_builds.yml) Linux, macOS and Windows workflow

> [Mobile (CI builds)](.github/workflows/mobile_builds.yml) Android and iOS workflow

> [Linux (CI flatpak build)](.github/workflows/flatpak.yml) "on demand" workflow

> [Desktop (CI app deployments)](.github/workflows/desktop_deployments.yml) Linux, macOS (with notarization) and Windows workflow

> [Mobile (CI app deployments)](.github/workflows/mobile_deployments.yml) Android and iOS workflow (with code signing & store deployment)

## Screenshots

![GUI_MOBILE](https://i.imgur.com/gbwRel0.png)

![GUI_DESKTOP1](https://i.imgur.com/4QGJn5G.png)

![GUI_DESKTOP2](https://i.imgur.com/e0VWdYz.png)

## Licensing

QmlAppTemplate is released under the terms of the [MIT license](LICENSE.md).

> Copyright (c) Emeric Grange <emeric.grange@gmail.com>

* [AppUtils](thirdparty/AppUtils/README.md) uses MIT license

* [MobileUI](thirdparty/MobileUI/README.md) uses MIT license

* [ComponentLibrary](thirdparty/ComponentLibrary/README.md) uses MIT license

* [IconLibrary](thirdparty/IconLibrary/) uses a combination of licenses, see [COPYING](thirdparty/IconLibrary/COPYING)
