; Neon DL — Windows installer (Inno Setup 6).
; Built by .github/workflows/windows.yml:
;   iscc /DAppVersion=1.8.5 /DSourceDir=<release dir> [/DWithPersian] windows\installer\neondl.iss
; Per-user install by default (no admin); the first page lets the user pick
; "install for all users" (admin) instead.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\installer"
#endif

#define AppName "Neon DL"
#define AppExe "NeonDL.exe"
#define AppId "NeonTeam.NeonDL"

[Setup]
AppId={{8E4C2B71-5D3A-4F0E-9B6C-2A7D1E9F4C35}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Saeed Bz (Neon Team)
AppPublisherURL=https://github.com/saeedBzdev/NeonDL
AppSupportURL=https://t.me/neondownloadupdate
AppUpdatesURL=https://github.com/saeedBzdev/NeonDL/releases
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} Setup
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=NeonDL-Setup-v{#AppVersion}-x64
SetupIconFile=neondl.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; English is the default (first entry, no locale detection); Persian can be picked.
ShowLanguageDialog=yes
LanguageDetectionMethod=none
CloseApplications=yes
RestartApplications=no
UsedUserAreasWarning=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
#ifdef WithPersian
Name: "fa"; MessagesFile: "Persian.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
; The AppUserModelID matches the one the app registers for its toast notifications.
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"; AppUserModelID: "{#AppId}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon; AppUserModelID: "{#AppId}"

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /IM {#AppExe} /F"; Flags: runhidden; RunOnceId: "KillNeonDL"

[UninstallDelete]
; Toast registration written by the app at first start (per user).
Type: filesandordirs; Name: "{app}"

[Registry]
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppId}"; Flags: uninsdeletekey dontcreatekey
