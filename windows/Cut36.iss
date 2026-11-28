[Setup]
AppId={{740B3F61-283B-4434-90EA-BD9473F34594}
AppName=Cut36
AppVersion=0.3.0
AppPublisher=Cut36
DefaultDirName={localappdata}\Programs\Cut36
DefaultGroupName=Cut36
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
OutputDir=dist
OutputBaseFilename=Cut36-Windows-x64
Compression=lzma2/fast
SolidCompression=no
UninstallDisplayIcon={app}\Cut36.exe
[Files]
Source: "stage\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
[Icons]
Name: "{group}\Cut36"; Filename: "{app}\Cut36.exe"
[Run]
Filename: "{app}\Cut36.exe"; Description: "Open Cut36"; Flags: nowait postinstall skipifsilent
