; سكربت Inno Setup لبناء مثبّت ويندوز لتطبيق النجم للعقار
[Setup]
AppId={{876C2300-0084-4BE0-B623-9B0CC04CA361}
AppName=النجم للعقار
AppVersion=1.0.0
AppPublisher=النجم للعقار
DefaultDirName={autopf}\Alnajem
DefaultGroupName=النجم للعقار
DisableProgramGroupPage=yes
OutputDir=installer_out
OutputBaseFilename=Alnajem-Setup
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\real_estate_map.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"; Flags: checkedonce

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\النجم للعقار"; Filename: "{app}\real_estate_map.exe"
Name: "{autodesktop}\النجم للعقار"; Filename: "{app}\real_estate_map.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\real_estate_map.exe"; Description: "تشغيل النجم للعقار"; Flags: nowait postinstall skipifsilent
