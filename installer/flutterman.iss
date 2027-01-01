; Installer Windows. Bangun lewat tool/package_windows.ps1, atau langsung:
;   ISCC.exe /DAppVersion=1.2.0 installer\flutterman.iss
#ifndef AppVersion
  #error AppVersion belum diisi
#endif
#define Release "..\build\windows\x64\runner\Release"

[Setup]
; Jangan diubah: dipakai untuk mengenali pemasangan lama dan oleh auto-update
; (lib/platform/update_launcher.dart).
AppId={{6E0B6B3E-5C0B-4C53-9A35-0B7C6C2B7F11}
AppName=Flutterman
AppVersion={#AppVersion}
AppPublisher=Flutterman
AppPublisherURL=https://github.com/hrydi/flutterman
VersionInfoVersion={#AppVersion}
; Per pengguna, tanpa admin: auto-update harus bisa menulis ke folder ini.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\Flutterman
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\flutterman.exe
UninstallDisplayName=Flutterman
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
; Cadangan bila versi lama tidak mengenal --quit.
CloseApplications=force
RestartApplications=no
OutputDir=..\dist
OutputBaseFilename=flutterman-setup

[Messages]
SetupWindowTitle=Pasang %1
UninstallAppFullTitle=Hapus %1
ButtonBack=< &Kembali
ButtonNext=&Lanjut >
ButtonInstall=&Pasang
ButtonCancel=Batal
ButtonYes=&Ya
ButtonNo=&Tidak
ButtonFinish=&Selesai
ExitSetupTitle=Keluar dari pemasangan
ExitSetupMessage=Pemasangan belum selesai. Kalau keluar sekarang, program tidak akan terpasang.%n%nKeluar?
WizardSelectTasks=Pilihan tambahan
SelectTasksDesc=Apa lagi yang perlu dilakukan?
SelectTasksLabel2=Pilih tugas tambahan saat memasang [name], lalu klik Lanjut.
WizardPreparing=Menyiapkan pemasangan
PreparingDesc=Menyiapkan pemasangan [name] di komputer Anda.
WizardInstalling=Memasang
InstallingLabel=Tunggu sebentar, [name] sedang dipasang.
FinishedHeadingLabel=[name] sudah terpasang
FinishedLabel=Aplikasi bisa dibuka dari menu Start. Ikonnya ada di system tray.
FinishedLabelNoIcons=Aplikasi sudah terpasang.
ClickFinish=Klik Selesai untuk menutup.
StatusClosingApplications=Menutup Flutterman...
StatusExtractFiles=Menyalin berkas...
StatusCreateIcons=Membuat pintasan...
StatusRunProgram=Menyelesaikan pemasangan...
ConfirmUninstall=Hapus %1 dari komputer ini?
UninstallStatusLabel=Tunggu sebentar, %1 sedang dihapus.
UninstalledAll=%1 sudah dihapus.
UninstalledMost=%1 sudah dihapus.%n%nBeberapa berkas tidak bisa dihapus dan boleh dihapus manual.

[Tasks]
Name: desktopicon; Description: "Buat pintasan di desktop"; Flags: unchecked

[InstallDelete]
; Aset versi lama yang sudah tidak dipakai.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "{#Release}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Flutterman"; Filename: "{app}\flutterman.exe"
Name: "{autodesktop}\Flutterman"; Filename: "{app}\flutterman.exe"; Tasks: desktopicon

[Registry]
; Dibuat oleh aplikasi ("Jalankan saat login"); di sini hanya dibersihkan.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Flutterman"; Flags: dontcreatekey uninsdeletevalue

[Run]
Filename: "{app}\flutterman.exe"; Description: "Buka Flutterman sekarang"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{app}\flutterman.exe"; Parameters: "--quit"; RunOnceId: "Quit"

[UninstallDelete]
; Berkas yang ditambahkan auto-update tidak tercatat oleh installer. Izin dan
; sertifikat di %APPDATA%\id.flutterman sengaja dibiarkan.
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\.update-backup"
Type: files; Name: "{app}\*.dll"
Type: dirifempty; Name: "{app}"

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Result := '';
  if FileExists(ExpandConstant('{app}\flutterman.exe')) then
    Exec(ExpandConstant('{app}\flutterman.exe'), '--quit', '', SW_HIDE,
      ewWaitUntilTerminated, Code);
end;
