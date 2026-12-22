; Navo Windows installer — placeholders filled by buildscripts/setup.dart
[Setup]
AppId={{APP_ID}}
AppVersion={{APP_VERSION}}
AppName={{DISPLAY_NAME}}
AppPublisher={{PUBLISHER_NAME}}
AppPublisherURL={{PUBLISHER_URL}}
AppSupportURL={{PUBLISHER_URL}}
AppUpdatesURL={{PUBLISHER_URL}}
DefaultDirName={localappdata}\{{DISPLAY_NAME}}
DisableProgramGroupPage=yes
OutputDir={{OUTPUT_DIR}}
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern
PrivilegesRequired={{PRIVILEGES_REQUIRED}}
; Allow elevating when VC++ redist needs a system-wide install.
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{{EXECUTABLE_NAME}}
; Refresh Explorer/Start icon caches after replacing the executable's icons.
ChangesAssociations=yes

[Code]
var
  FreshInstall: Boolean;

{ User preferences can survive uninstall. Keep the marker on upgrades. }
procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
    FreshInstall := not FileExists(ExpandConstant('{app}\{{EXECUTABLE_NAME}}'))
  else if (CurStep = ssPostInstall) and FreshInstall then
    SaveStringToFile(ExpandConstant('{app}\navo.install'),
      GetDateTimeString('yyyymmddhhnnss', '-', ':'), False);
end;

procedure KillProcesses;
var
  ResultCode: Integer;
begin
  Exec('taskkill', '/f /im {{EXECUTABLE_NAME}}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

function VCRedistNeedsInstall: Boolean;
var
  Installed: Cardinal;
begin
  { VC++ 2015–2022 x64 redistributable (needed by tdjson / OpenSSL DLLs). }
  if RegQueryDWordValue(HKEY_LOCAL_MACHINE,
       'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64',
       'Installed', Installed) and (Installed = 1) then
  begin
    Result := False;
    Exit;
  end;
  if RegQueryDWordValue(HKEY_LOCAL_MACHINE,
       'SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x64',
       'Installed', Installed) and (Installed = 1) then
  begin
    Result := False;
    Exit;
  end;
  { Fallback: system DLL present (may still be an older build). }
  if FileExists(ExpandConstant('{sys}\vcruntime140.dll')) and
     FileExists(ExpandConstant('{sys}\msvcp140.dll')) then
  begin
    Result := False;
    Exit;
  end;
  Result := True;
end;

function LegacyTelegramHandlerIsNavo: Boolean;
var
  Command: String;
  ExecutablePath: String;
begin
  Result := False;
  if not RegQueryStringValue(HKEY_CURRENT_USER,
       'Software\Classes\tg\shell\open\command', '', Command) then
    Exit;
  ExecutablePath := Lowercase(ExpandConstant('{app}\{{EXECUTABLE_NAME}}'));
  Result := Pos(ExecutablePath, Lowercase(Command)) > 0;
end;

function InitializeSetup(): Boolean;
begin
  { In-app upgrades request an orderly shutdown after starting setup. }
  if ExpandConstant('{param:NAVOUPDATE|0}') <> '1' then
    KillProcesses;
  Result := True;
end;

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "chineseSimplified"; MessagesFile: "{{CHINESE_ISL}}"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: {{DESKTOP_ICON_FLAGS}}

[Files]
Source: "{{SOURCE_DIR}}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; NOTE: Don't use "Flags: ignoreversion" on any shared system files
; Visual C++ 2015–2022 (x64) — staged to {tmp}, run once if missing.
Source: "{{VC_REDIST_PATH}}"; DestDir: "{tmp}"; Flags: deleteafterinstall

[UninstallDelete]
Type: files; Name: "{app}\navo.install"

[Icons]
Name: "{autoprograms}\{{DISPLAY_NAME}}"; Filename: "{app}\{{EXECUTABLE_NAME}}"
Name: "{autodesktop}\{{DISPLAY_NAME}}"; Filename: "{app}\{{EXECUTABLE_NAME}}"; Tasks: desktopicon

; Custom URL scheme navo://theme?d=... (browser landing page deep link).
; Use HKCU\Software\Classes — PrivilegesRequired=lowest cannot write HKCR (error 5).
[Registry]
Root: HKCU; Subkey: "Software\Classes\navo"; ValueType: string; ValueData: "URL:Navo Protocol"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\navo"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\navo\DefaultIcon"; ValueType: string; ValueData: "{app}\{{EXECUTABLE_NAME}},0"
Root: HKCU; Subkey: "Software\Classes\navo\shell\open\command"; ValueType: string; ValueData: """{app}\{{EXECUTABLE_NAME}}"" ""%1"""

; Migrate only the legacy generic tg registration if it still belongs to Navo.
; Never touch another app's handler or Windows' protected UserChoice value.
Root: HKCU; Subkey: "Software\Classes\tg"; Flags: deletekey; Check: LegacyTelegramHandlerIsNavo

; Register an application-specific ProgID and advertise it to Default Apps.
; The user remains in control of the actual tg association.
Root: HKCU; Subkey: "Software\Classes\Navo.Telegram"; ValueType: string; ValueData: "URL:Navo Telegram Protocol"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Navo.Telegram"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\Navo.Telegram\DefaultIcon"; ValueType: string; ValueData: "{app}\{{EXECUTABLE_NAME}},0"
Root: HKCU; Subkey: "Software\Classes\Navo.Telegram\shell\open\command"; ValueType: string; ValueData: """{app}\{{EXECUTABLE_NAME}}"" ""%1"""
Root: HKCU; Subkey: "Software\Navo\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "Navo"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Navo\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Open Telegram links in Navo"
Root: HKCU; Subkey: "Software\Navo\Capabilities\UrlAssociations"; ValueType: string; ValueName: "tg"; ValueData: "Navo.Telegram"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "Navo"; ValueData: "Software\Navo\Capabilities"; Flags: uninsdeletevalue

[Run]
; Install CRT before launching the app. UAC may prompt when PrivilegesRequired=lowest.
Filename: "{tmp}\{{VC_REDIST_FILENAME}}"; \
  Parameters: "/install /quiet /norestart"; \
  StatusMsg: "Installing Microsoft Visual C++ Redistributable…"; \
  Flags: waituntilterminated; \
  Check: VCRedistNeedsInstall
Filename: "{app}\{{EXECUTABLE_NAME}}"; Description: "{cm:LaunchProgram,{{DISPLAY_NAME}}}"; Flags: nowait postinstall skipifsilent
