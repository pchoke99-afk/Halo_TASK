; One-file installer for Windows. Installs for the signed-in user only, so it
; needs no administrator password. Tasks and sign-in live outside this folder,
; so installing over an older copy or uninstalling keeps them.
[Setup]
AppId={{B0C6B5D1-5C1E-4E0B-9B37-6A5E0F2D7C41}
AppName=Halo
AppVersion={#Version}
AppVerName=Halo
DefaultDirName={localappdata}\Programs\Halo
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
CloseApplications=yes
RestartApplications=no
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\sync_task_app.exe
UninstallDisplayName=Halo
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir=..\installer
OutputBaseFilename=Halo-Setup

[Tasks]
Name: desktop; Description: "Add a desktop shortcut"

[InstallDelete]
; Leaves no files behind from an older version.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Halo"; Filename: "{app}\sync_task_app.exe"
Name: "{autodesktop}\Halo"; Filename: "{app}\sync_task_app.exe"; Tasks: desktop

[Run]
Filename: "{app}\sync_task_app.exe"; Description: "Open Halo"; Flags: nowait postinstall skipifsilent
