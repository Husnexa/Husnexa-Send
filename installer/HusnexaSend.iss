; Husnexa Send installer (Inno Setup 6). Build it with:  py -3.11 tools/build.py windows installer
#ifndef AppVersion
  #define AppVersion "1.0.2"
#endif
#ifndef VcRuntime
  #error Give the folder of the Microsoft VC++ runtime files with /DVcRuntime=...
#endif

[Setup]
; Keep this GUID forever: a newer installer finds the older install by it.
AppId={{5C0E7A54-91D3-4B7C-8F26-2A6D0B8E43F1}
AppName=Husnexa Send
AppVersion={#AppVersion}
AppPublisher=M. Husnan
AppPublisherURL=https://github.com/Husnexa
AppCopyright=Copyright (C) 2026 M. Husnan
DefaultDirName={autopf}\Husnexa Send
DisableProgramGroupPage=yes
DisableDirPage=auto
; Only for the current user, so that neither the setup nor an update asks for an administrator.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
; The app looks for "-Setup.exe" in a release when it updates itself.
OutputBaseFilename=HusnexaSend-{#AppVersion}-Setup
SetupIconFile=..\husnexa\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\HusnexaSend.exe
LicenseFile=..\LICENSE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; The language of Windows, or English.
ShowLanguageDialog=no
CloseApplications=force
RestartApplications=no
VersionInfoVersion={#AppVersion}
VersionInfoCompany=M. Husnan
VersionInfoDescription=Husnexa Send Setup

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ar"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "ko"; MessagesFile: "compiler:Languages\Korean.isl"
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"

[InstallDelete]
; Nothing of an older version may stay behind.
Type: filesandordirs; Name: "{app}\data"
Type: files; Name: "{app}\*.dll"

[Files]
Source: "..\husnexa\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
Source: "{#VcRuntime}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#VcRuntime}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#VcRuntime}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Husnexa Send"; Filename: "{app}\HusnexaSend.exe"
Name: "{autodesktop}\Husnexa Send"; Filename: "{app}\HusnexaSend.exe"; Tasks: desktopicon
; Right click on a file > Send to > Husnexa Send
Name: "{usersendto}\Husnexa Send"; Filename: "{app}\HusnexaSend.exe"

[Registry]
; The app sets this one itself; the uninstaller takes it away.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "Husnexa Send"; ValueType: none; Flags: uninsdeletevalue dontcreatekey

[Run]
; The app updates itself with a silent setup and wants to be opened again.
Filename: "{app}\HusnexaSend.exe"; Flags: nowait; Check: OpenApp
Filename: "{app}\HusnexaSend.exe"; Description: "{cm:LaunchProgram,Husnexa Send}"; Flags: nowait postinstall skipifsilent

[Code]
function OpenApp: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:OPENAPP|0}') = '1');
end;
