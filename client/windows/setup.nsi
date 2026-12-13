Unicode true
!include "MUI2.nsh"
!include "x64.nsh"
Name "Порядок"
OutFile "../dist/Poryadok-${APP_VERSION}-Windows-x64.exe"
InstallDir "$LOCALAPPDATA\Programs\Poryadok"
RequestExecutionLevel user
SetCompressor /SOLID zlib
!define MUI_ICON "../dist/icon.ico"
!define MUI_UNICON "../dist/icon.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\Poryadok.exe"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Russian"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Poryadok"
Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "Нужна 64-разрядная версия Windows."
    Abort
  ${EndIf}
FunctionEnd
Section
  SetOutPath "$INSTDIR"
  File /r "../dist/win/*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Порядок.lnk" "$INSTDIR\Poryadok.exe"
  CreateShortcut "$DESKTOP\Порядок.lnk" "$INSTDIR\Poryadok.exe"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "Порядок"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\Poryadok.exe"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
SectionEnd
Section "Uninstall"
  Delete "$SMPROGRAMS\Порядок.lnk"
  Delete "$DESKTOP\Порядок.lnk"
  !include "../dist/uninstall.nsh"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "${UNINSTALL_KEY}"
SectionEnd
