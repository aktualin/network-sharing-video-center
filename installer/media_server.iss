; Inno Setup 6 script for NSVC Server (media_server, Windows x64).
;
; Build from the repo root, after `flutter build windows --release`:
;   ISCC.exe /DAppVersion=1.2.3 installer\media_server.iss
; Output: installer\Output\NSVC-Server-Setup-<AppVersion>.exe
;
; All relative paths below are relative to this script's folder (installer\).

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

#define AppName       "NSVC Server"
#define AppPublisher  "Network Sharing Video Center"
; BINARY_NAME in media_server\windows\CMakeLists.txt
#define AppExeName    "media_server.exe"
#define BuildDir      "..\media_server\build\windows\x64\runner\Release"

; Firewall rule names (must match between [Run] and [UninstallRun]).
#define FwHttp   "NSVC Server HTTP/WebSocket"
#define FwMdns   "NSVC Server mDNS"
#define FwWebRtc "NSVC Server WebRTC"

#if !FileExists(SourcePath + BuildDir + "\" + AppExeName)
  #error media_server.exe not found. Run flutter build windows --release in media_server first.
#endif

; VC++ runtime: place vc_redist.x64.exe in installer\redist\ to bundle it.
; CI (build.yml) downloads it automatically before ISCC runs, so released
; installers always carry it; the guard below only affects manual builds.
#if FileExists(SourcePath + "redist\vc_redist.x64.exe")
  #define BundleVCRedist
#endif

[Setup]
AppId={{8F1CA5A1-ECFE-4592-93C6-1E5BF108605C}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=Output
OutputBaseFilename=NSVC-Server-Setup-{#AppVersion}
SetupIconFile=..\media_server\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
#if FileExists(CompilerPath + "Languages\Indonesian.isl")
Name: "indonesian"; MessagesFile: "compiler:Languages\Indonesian.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Whole Flutter release bundle: exe, flutter_windows.dll, plugin DLLs
; (media_kit/libmpv, flutter_webrtc, webview_windows, ...) and data\.
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#ifdef BundleVCRedist
Source: "redist\vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall
#endif

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
#ifdef BundleVCRedist
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Installing Microsoft Visual C++ Runtime..."; Check: VCRedistNeeded; Flags: waituntilterminated
#endif
; Remove old rules with the same names first so reinstall/upgrade is idempotent.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FwHttp}"""; Flags: runhidden waituntilterminated
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FwMdns}"""; Flags: runhidden waituntilterminated
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FwWebRtc}"""; Flags: runhidden waituntilterminated
; 1. HTTP + WebSocket signaling (/ws). Default port is 45678; the server falls
;    back to the next free port (up to 45697) when one is busy, so open the range.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#FwHttp}"" dir=in action=allow protocol=TCP localport=45678-45697 profile=private,domain"; StatusMsg: "Configuring Windows Firewall..."; Flags: runhidden waituntilterminated
; 2. mDNS (_mediaserver._tcp) on UDP 5353.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#FwMdns}"" dir=in action=allow protocol=UDP localport=5353 profile=private,domain"; Flags: runhidden waituntilterminated
; 3. WebRTC media uses ephemeral ports, so allow the program itself (UDP and TCP).
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#FwWebRtc}"" dir=in action=allow program=""{app}\{#AppExeName}"" protocol=UDP profile=private,domain"; Flags: runhidden waituntilterminated
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#FwWebRtc}"" dir=in action=allow program=""{app}\{#AppExeName}"" protocol=TCP profile=private,domain"; Flags: runhidden waituntilterminated
; Launch as the original (non-elevated) user so %APPDATA% data lands in the right profile.
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FwHttp}"""; Flags: runhidden waituntilterminated; RunOnceId: "DelFwHttp"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FwMdns}"""; Flags: runhidden waituntilterminated; RunOnceId: "DelFwMdns"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FwWebRtc}"""; Flags: runhidden waituntilterminated; RunOnceId: "DelFwWebRtc"

; User data (config, uploads, logs, scenes) lives in %APPDATA% via path_provider
; and is intentionally NOT deleted on uninstall. No [UninstallDelete] for it.

#ifdef BundleVCRedist
[Code]
// True when the VC++ 2015-2022 x64 runtime is not installed yet.
function VCRedistNeeded: Boolean;
var
  Installed: Cardinal;
begin
  Result := not (RegQueryDWordValue(HKLM64,
    'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64',
    'Installed', Installed) and (Installed = 1));
end;
#endif
