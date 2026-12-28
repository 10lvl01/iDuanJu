; Inno Setup script for iDuanJu Windows ARM64 installer.
; Fork-local companion to upstream installer.iss. Separate AppId and install
; directory keep the ARM64 build side-by-side with an upstream x64 install.
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\arm64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist-arm64"
#endif
#ifndef OutputBaseName
  #define OutputBaseName "iDuanJu-windows-arm64-setup"
#endif

[Setup]
AppId={{A7F3C2E1-5B64-4D8A-9C10-2E6F8B1D3A42}
AppName=i短剧 ARM64
AppVersion={#AppVersion}
AppVerName=i短剧 ARM64 {#AppVersion}
AppPublisher=iDuanJu Windows ARM64 fork
DefaultDirName={localappdata}\iDuanJu-ARM64
DefaultGroupName=i短剧 ARM64
AllowNoIcons=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
DisableProgramGroupPage=yes
UsePreviousAppDir=yes
CloseApplications=force
CloseApplicationsFilter=iduanju_desktop.exe
RestartApplications=yes
UninstallDisplayIcon={app}\iduanju_desktop.exe
VersionInfoVersion=1.0.0.0
DisableWelcomePage=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式 (Create a desktop shortcut)"; GroupDescription: "附加任务:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\i短剧 ARM64"; Filename: "{app}\iduanju_desktop.exe"
Name: "{autodesktop}\i短剧 ARM64"; Filename: "{app}\iduanju_desktop.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\iduanju_desktop.exe"; Description: "立即启动 i短剧"; Flags: nowait postinstall skipifsilent
Filename: "{app}\iduanju_desktop.exe"; Flags: nowait skipifnotsilent

[UninstallDelete]
Type: files; Name: "{app}\.iduanju-installed"
