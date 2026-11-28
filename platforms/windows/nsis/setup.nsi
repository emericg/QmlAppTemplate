
Unicode True

!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

!define /ifndef APPNAME              "QmlAppTemplate"
!define /ifndef VERSIONMAJOR         0
!define /ifndef VERSIONMINOR         9
!define /ifndef VERSIONBUILD         0
!define /ifndef PKG_ARCH             "x64"

!define EXECNAME                     "${APPNAME}"
!define COMPANYNAME                  "Emeric Grange"
!define DESCRIPTION                  "A Qt6 / QML application template"
!define INSTALL_DIR_DEFAULT          "$PROGRAMFILES64\${APPNAME}"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT      "Run ${APPNAME}"
!define MUI_FINISHPAGE_RUN_FUNCTION  "RunApplication"
!define MUI_FINISHPAGE_LINK          "Visit project website"
!define MUI_FINISHPAGE_LINK_LOCATION "https://emeric.io/${APPNAME}/"
!define MUI_WELCOMEPAGE_TITLE        "Welcome to the ${APPNAME} installer!"
!define MUI_WELCOMEFINISHPAGE_BITMAP "banner-nsis.bmp"
!define MUI_ICON                     "..\${APPNAME}.ico"
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE DirectoryLeave

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_WELCOME
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

!macro VerifyUserIsAdmin
UserInfo::GetAccountType
pop $0
${If} $0 != "admin"
  messageBox mb_iconstop "Administrator rights required!"
  setErrorLevel 740
  quit
${EndIf}
!macroend

; Put the last "\${APPNAME}" sized chunk of $INSTDIR into _out
!macro GetInstallDirTail _out
StrLen ${_out} "\${APPNAME}"
StrCpy ${_out} "$INSTDIR" "" -${_out}
!macroend

Name "${APPNAME}"
ManifestDPIAware true
InstallDir "${INSTALL_DIR_DEFAULT}"
RequestExecutionLevel admin
OutFile "${EXECNAME}-${VERSIONMAJOR}.${VERSIONMINOR}.${VERSIONBUILD}-${PKG_ARCH}.exe"

VIProductVersion "${VERSIONMAJOR}.${VERSIONMINOR}.${VERSIONBUILD}.0"
VIAddVersionKey "ProductName"     "${APPNAME}"
VIAddVersionKey "CompanyName"     "${COMPANYNAME}"
VIAddVersionKey "FileDescription" "${DESCRIPTION} (installer)"
VIAddVersionKey "FileVersion"     "${VERSIONMAJOR}.${VERSIONMINOR}.${VERSIONBUILD}"
VIAddVersionKey "ProductVersion"  "${VERSIONMAJOR}.${VERSIONMINOR}.${VERSIONBUILD}"

Function .onInit
  setShellVarContext all
  !insertmacro VerifyUserIsAdmin
FunctionEnd

; Always install into a dedicated "${APPNAME}" directory, the uninstaller removes it recursively
Function DirectoryLeave
  StrCpy $1 "$INSTDIR" 1 -1
  ${If} $1 == "\"
    StrCpy $INSTDIR "$INSTDIR" -1
  ${EndIf}
  !insertmacro GetInstallDirTail $0
  ${If} $0 != "\${APPNAME}"
    StrCpy $INSTDIR "$INSTDIR\${APPNAME}"
  ${EndIf}
FunctionEnd

Section "${APPNAME} (required)" SecDummy
  SectionIn RO
  SetOutPath "$INSTDIR"
  File /r "${APPNAME}\*"
  
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  
  DeleteRegKey HKCU "Software\${COMPANYNAME}\${APPNAME}"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}"

  WriteUninstaller "$INSTDIR\uninstall.exe"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "DisplayName"      "${APPNAME}"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "UninstallString"  "$INSTDIR\uninstall.exe"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "InstallLocation"  "$INSTDIR"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "Publisher"        "${COMPANYNAME}"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "Comments"         "${DESCRIPTION}"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "DisplayIcon"      "$INSTDIR\${EXECNAME}.exe,0"
  WriteRegStr   HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "DisplayVersion"   ${VERSIONMAJOR}.${VERSIONMINOR}.${VERSIONBUILD}
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "VersionMajor"     ${VERSIONMAJOR}
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "VersionMinor"     ${VERSIONMINOR}
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "NoModify"         1
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "NoRepair"         1
  WriteRegDWORD HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}" "EstimatedSize"    "$0"
SectionEnd

Section "Install Visual C++ Redistributable"
  ${If} ${FileExists} "$INSTDIR\vc_redist.${PKG_ARCH}.exe"
    ExecWait '"$INSTDIR\vc_redist.${PKG_ARCH}.exe" /quiet /norestart'
    Delete "$INSTDIR\vc_redist.${PKG_ARCH}.exe"
  ${EndIf}
SectionEnd

Section "Start Menu Shortcuts"
  CreateShortCut "$SMPROGRAMS\${APPNAME}.lnk" "$INSTDIR\${EXECNAME}.exe" "" "$INSTDIR\${EXECNAME}.exe" 0
SectionEnd

Function RunApplication
  ExecShell "" "$INSTDIR\${EXECNAME}.exe"
FunctionEnd

Function un.onInit
  SetShellVarContext all
  !insertmacro GetInstallDirTail $0
  ${If} $0 != "\${APPNAME}"
  ${OrIfNot} ${FileExists} "$INSTDIR\${EXECNAME}.exe"
    MessageBox MB_OK|MB_ICONSTOP "$INSTDIR does not look like a ${APPNAME} installation directory, aborting."
    Abort
  ${EndIf}
  !insertmacro VerifyUserIsAdmin
FunctionEnd

Section "Uninstall"
  RMDir /r "$INSTDIR"
  Delete "$SMPROGRAMS\${APPNAME}.lnk"
  DeleteRegKey HKCU "Software\${COMPANYNAME}\${APPNAME}"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\${COMPANYNAME} ${APPNAME}"
SectionEnd
