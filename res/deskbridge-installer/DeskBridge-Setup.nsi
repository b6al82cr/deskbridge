Unicode true
SetCompressor /SOLID lzma
RequestExecutionLevel user

; Build inputs can be overridden with /DSOURCE_DIR=... /DICON_FILE=... /DOUT_FILE=...
!ifndef SOURCE_DIR
!define SOURCE_DIR "..\..\flutter\build\windows\x64\runner\Release"
!endif
!ifndef ICON_FILE
!define ICON_FILE "..\..\flutter\windows\runner\resources\app_icon.ico"
!endif
!ifndef OUT_FILE
!define OUT_FILE "DeskBridge-1.1.8-Windows11-x64-Setup.exe"
!endif

!define MUI_ICON "${ICON_FILE}"
!define MUI_UNICON "${ICON_FILE}"

!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

!define APP_NAME "DeskBridge"
!define APP_VERSION "1.1.8"
!define APP_PUBLISHER "DeskBridge"
!define APP_EXE "DeskBridge.exe"
!define PRIVACY_BROKER "RuntimeBroker_rustdesk.exe"
!define APP_DIR "DeskBridge"
!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\DeskBridge"
!define RUN_KEY "Software\Microsoft\Windows\CurrentVersion\Run"

Name "${APP_NAME} ${APP_VERSION}"
BrandingText "${APP_NAME} ${APP_VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\${APP_DIR}"
; Upgrades default to the previous install directory when that copy still
; exists, so a normal overwrite install lands in place. The LocalSystem
; service is later re-registered from whichever directory is used here.
ShowInstDetails hide
ShowUninstDetails hide

VIProductVersion "1.1.8.0"
VIAddVersionKey "ProductName" "${APP_NAME}"
VIAddVersionKey "ProductVersion" "${APP_VERSION}"
VIAddVersionKey "FileDescription" "${APP_NAME} Setup"
VIAddVersionKey "FileVersion" "1.1.8.0"
VIAddVersionKey "CompanyName" "${APP_PUBLISHER}"
VIAddVersionKey "LegalCopyright" "Copyright © 2026 ${APP_PUBLISHER}"

LangString SecMain 2052 "DeskBridge 程序文件（必需）"
LangString SecMain 1033 "DeskBridge program files (required)"
LangString SecDesktop 2052 "创建桌面快捷方式"
LangString SecDesktop 1033 "Create a desktop shortcut"
LangString SecStartMenu 2052 "创建开始菜单快捷方式"
LangString SecStartMenu 1033 "Create a Start Menu shortcut"
LangString SecAutoStart 2052 "开机自启（当前用户登录后）"
LangString SecAutoStart 1033 "Start with Windows (current user sign-in)"
LangString SecAutoStartDesc 2052 "登录 Windows 后自动运行 DeskBridge。"
LangString SecAutoStartDesc 1033 "Launch DeskBridge automatically after this user signs in to Windows."
LangString SecService 2052 "安装后台服务（支持锁屏和登录前远控）"
LangString SecService 1033 "Install background service (lock screen and pre-sign-in access)"
LangString SecServiceDesc 2052 "注册 DeskBridge 系统服务，需要管理员权限。安装后锁屏和登录界面也可被远控。"
LangString SecServiceDesc 1033 "Registers the DeskBridge system service. Administrator approval is required. Enables remote access on the lock and sign-in screens."
LangString ServiceFailed 2052 "新后台服务未能从本次安装目录启动。请允许管理员授权后重试安装。"
LangString ServiceFailed 1033 "The new service did not start from this installation directory. Run Setup again and approve the administrator request."
LangString UninstallServiceFailed 2052 "后台服务未能移除（可能取消了管理员授权）。请以管理员身份运行安装目录中的 DeskBridge.exe --uninstall-service 后再卸载。"
LangString UninstallServiceFailed 1033 "The background service could not be removed (administrator approval may have been cancelled). Run DeskBridge.exe --uninstall-service as administrator, then uninstall again."
LangString ServiceStopFailed 2052 "未能确认旧后台服务已停止。安装尚未覆盖程序文件，请允许管理员授权后重试。"
LangString ServiceStopFailed 1033 "Setup could not confirm that the old service stopped. Program files have not been replaced. Run Setup again and approve the administrator request."
LangString CopyFailed 2052 "程序文件未能完整写入。请关闭剩余的 DeskBridge 窗口并重新运行安装包。"
LangString CopyFailed 1033 "Setup could not copy all program files. Close any remaining DeskBridge windows and run Setup again."
LangString FilesBusy 2052 "无法替换 $R1。程序文件尚未覆盖。请关闭其他 DeskBridge 窗口并重试；若出现管理员授权，请选择允许。"
LangString FilesBusy 1033 "Unable to replace $R1. Program files have not been replaced. Close other DeskBridge windows and retry. If prompted, approve the administrator request."

!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "运行 DeskBridge / Run DeskBridge"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  ; Selecting the current-user auto-start entry only; no system-wide changes.
  SetShellVarContext current
  ; Prefill the directory page with the previous install when its executable
  ; is still there, so distributed packages upgrade in place by default.
  ReadRegStr $0 HKCU "${UNINST_KEY}" "InstallLocation"
  ${If} $0 != ""
  ${AndIf} ${FileExists} "$0\${APP_EXE}"
    StrCpy $INSTDIR "$0"
  ${EndIf}
FunctionEnd

Function un.onInit
  SetShellVarContext current
FunctionEnd

Function QueryDeskBridgeService
  ; Returns the SCM state on the stack: 0 = missing, -1 = query failed.
  Push $0
  Push $1
  Push $2
  Push $3
  Push $4
  StrCpy $4 -1
  System::Call 'advapi32::OpenSCManagerW(p 0, p 0, i 1) p.r0'
  ${If} $0 P<> 0
    System::Call 'advapi32::OpenServiceW(p r0, w "DeskBridge", i 4) p.r1 ?e'
    Pop $2
    ${If} $1 P= 0
      ${If} $2 == 1060
        StrCpy $4 0
      ${EndIf}
    ${Else}
      System::Call '*(&i4 0, &i4 0, &i4 0, &i4 0, &i4 0, &i4 0, &i4 0) p.r2'
      System::Call 'advapi32::QueryServiceStatus(p r1, p r2) i.r3'
      ${If} $3 != 0
        System::Call '*$2(&i4, &i4 .r4)'
      ${EndIf}
      System::Free $2
      System::Call 'advapi32::CloseServiceHandle(p r1)'
    ${EndIf}
    System::Call 'advapi32::CloseServiceHandle(p r0)'
  ${EndIf}
  StrCpy $0 $4
  Pop $4
  Pop $3
  Pop $2
  Pop $1
  Exch $0
FunctionEnd

Function CanReplaceUpgradeFile
  ; Check the actual write lock without truncating the old binary. Missing
  ; files are normal on a fresh install. Leave the path in the caller's $R1.
  Exch $0
  Push $1
  ${IfNot} ${FileExists} "$0"
    StrCpy $0 1
  ${Else}
    System::Call 'kernel32::CreateFileW(w r0, i 0x40000000, i 7, p 0, i 3, i 0x80, p 0) p.r1'
    ${If} $1 P= -1
      StrCpy $0 0
    ${Else}
      System::Call 'kernel32::CloseHandle(p r1)'
      StrCpy $0 1
    ${EndIf}
  ${EndIf}
  Pop $1
  Exch $0
FunctionEnd

Section "$(SecMain)" SEC_MAIN
  SectionIn RO
  Call QueryDeskBridgeService
  Pop $0
  ${If} $0 == -1
    Goto svc_stop_failed
  ${EndIf}
  ${If} $0 > 1
    ; Stop by service name through Windows, even when the old binary was
    ; registered from another folder. Do not elevate that old binary.
    ClearErrors
    ExecShell "runas" "$SYSDIR\sc.exe" "stop DeskBridge" SW_HIDE
    ${If} ${Errors}
      Goto svc_stop_failed
    ${EndIf}
    StrCpy $R0 0
    svc_stop_wait:
      Sleep 1000
      Call QueryDeskBridgeService
      Pop $0
      ${If} $0 == 0
      ${OrIf} $0 == 1
        Goto svc_stop_ok
      ${EndIf}
      IntOp $R0 $R0 + 1
      ${If} $R0 < 40
        Goto svc_stop_wait
      ${EndIf}
    svc_stop_failed:
      MessageBox MB_ICONSTOP|MB_OK "$(ServiceStopFailed)" /SD IDOK
      SetErrorLevel 2
      Quit
  ${EndIf}
  svc_stop_ok:
  ; Like 1.1.6's --uninstall-service, close the old session/UI and the
  ; separate privacy broker. Stopping the SCM service alone leaves the
  ; broker running with WindowInjection.dll still mapped.
  nsExec::Exec '"$SYSDIR\taskkill.exe" /F /IM ${APP_EXE}'
  Pop $0
  nsExec::Exec '"$SYSDIR\taskkill.exe" /F /IM ${PRIVACY_BROKER}'
  Pop $0
  StrCpy $R1 "$INSTDIR\WindowInjection.dll"
  StrCpy $R0 0
  StrCpy $R2 0
  broker_wait:
    Push $R1
    Call CanReplaceUpgradeFile
    Pop $0
    ${If} $0 == 1
      Goto broker_clear
    ${EndIf}
    IntOp $R0 $R0 + 1
    ${If} $R0 == 4
    ${AndIf} $R2 == 0
      ; A broker started from an elevated session may need elevation to
      ; exit. Invoke only the Windows tool and the DeskBridge-specific name.
      StrCpy $R2 1
      ClearErrors
      ExecShell "runas" "$SYSDIR\taskkill.exe" "/F /IM ${PRIVACY_BROKER}" SW_HIDE
      ${If} ${Errors}
        Goto files_busy
      ${EndIf}
    ${EndIf}
    ${If} $R0 >= 20
      Goto files_busy
    ${EndIf}
    Sleep 500
    Goto broker_wait
  broker_clear:
  StrCpy $R1 "$INSTDIR\${APP_EXE}"
  Push $R1
  Call CanReplaceUpgradeFile
  Pop $0
  ${If} $0 != 1
    Goto files_busy
  ${EndIf}
  StrCpy $R1 "$INSTDIR\librustdesk.dll"
  Push $R1
  Call CanReplaceUpgradeFile
  Pop $0
  ${If} $0 != 1
    Goto files_busy
  ${EndIf}
  Goto copy_payload
  files_busy:
    MessageBox MB_ICONSTOP|MB_OK "$(FilesBusy)" /SD IDOK
    SetErrorLevel 5
    Quit
  copy_payload:
  ClearErrors
  SetOutPath "$INSTDIR"
  SetOverwrite on
  File /r "${SOURCE_DIR}\*"
  ${If} ${Errors}
    MessageBox MB_ICONSTOP|MB_OK "$(CopyFailed)" /SD IDOK
    SetErrorLevel 3
    Quit
  ${EndIf}
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  WriteRegStr HKCU "${UNINST_KEY}" "DisplayName" "${APP_NAME} ${APP_VERSION}"
  WriteRegStr HKCU "${UNINST_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "${UNINST_KEY}" "Publisher" "${APP_PUBLISHER}"
  WriteRegStr HKCU "${UNINST_KEY}" "DisplayIcon" "$INSTDIR\${APP_EXE},0"
  WriteRegStr HKCU "${UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINST_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINST_KEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINST_KEY}" "NoRepair" 1
SectionEnd

Section "$(SecDesktop)" SEC_DESKTOP
  CreateShortCut "$DESKTOP\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0
SectionEnd

Section "$(SecStartMenu)" SEC_STARTMENU
  CreateDirectory "$SMPROGRAMS\${APP_NAME}"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk" "$INSTDIR\Uninstall.exe"
SectionEnd

Section "$(SecAutoStart)" SEC_AUTOSTART
  WriteRegStr HKCU "${RUN_KEY}" "${APP_NAME}" '"$INSTDIR\${APP_EXE}"'
SectionEnd

Section "$(SecService)" SEC_SERVICE
  SectionIn RO
  ClearErrors
  ExecShell "runas" "$INSTDIR\${APP_EXE}" "--install-service --silent-install-service"
  ${If} ${Errors}
    Goto svc_failed
  ${EndIf}
  StrCpy $R0 0
  svc_wait:
    Sleep 1000
    Call QueryDeskBridgeService
    Pop $0
    ${If} $0 == 4
      ReadRegStr $1 HKLM "SYSTEM\CurrentControlSet\Services\DeskBridge" "ImagePath"
      ${If} $1 == '$\"$INSTDIR\${APP_EXE}$\" --service'
        Goto svc_ok
      ${EndIf}
    ${EndIf}
    IntOp $R0 $R0 + 1
    ${If} $R0 < 60
      Goto svc_wait
    ${EndIf}
  svc_failed:
    MessageBox MB_ICONSTOP|MB_OK "$(ServiceFailed)" /SD IDOK
    SetErrorLevel 4
    Quit
  svc_ok:
    ; The service publishes its own startup shortcut; avoid a duplicate login start.
    DeleteRegValue HKCU "${RUN_KEY}" "${APP_NAME}"
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_MAIN} "$(SecMain)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_DESKTOP} "$(SecDesktop)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_STARTMENU} "$(SecStartMenu)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_AUTOSTART} "$(SecAutoStartDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_SERVICE} "$(SecServiceDesc)"
!insertmacro MUI_FUNCTION_DESCRIPTION_END

Section "Uninstall"
  ; Remove the LocalSystem service first, otherwise its executable stays locked.
  ExecShell "runas" "$INSTDIR\${APP_EXE}" "--uninstall-service"
  StrCpy $R0 0
  un_wait:
    Sleep 1000
    nsExec::ExecToStack 'cmd /C sc query DeskBridge'
    Pop $0
    Pop $1
    ${If} $0 != 0
      Goto un_done
    ${EndIf}
    IntOp $R0 $R0 + 1
    ${If} $R0 < 20
      Goto un_wait
    ${EndIf}
    MessageBox MB_ICONEXCLAMATION|MB_OK "$(UninstallServiceFailed)"
  un_done:

  Delete "$DESKTOP\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${APP_NAME}"
  ReadEnvStr $R1 "PROGRAMDATA"
  Delete "$R1\Microsoft\Windows\Start Menu\Programs\Startup\${APP_NAME} Tray.lnk"

  DeleteRegValue HKCU "${RUN_KEY}" "${APP_NAME}"
  DeleteRegKey HKCU "${UNINST_KEY}"

  RMDir /r "$INSTDIR"
SectionEnd
