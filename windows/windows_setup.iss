#define SourcePath ".."

#ifndef JMS_BUNDLE
  #define JMS_BUNDLE "..\build\windows\x64\runner\Release"
#endif

#ifndef JMS_VERSION
  #define JMS_VERSION "latest"
#endif

#define BundleVersion GetVersionNumbersString(AddBackslash(JMS_BUNDLE) + "jms.exe")
#ifdef JMS_VERSION_CODE
  #define InstallerVersion Copy(BundleVersion, 1, RPos(".", BundleVersion)) + Str(JMS_VERSION_CODE)
#else
  #define InstallerVersion BundleVersion
#endif

[Setup]
AppId={{F5D9A17D-C069-4C53-A7AB-BD37E15BE558}
AppName="JMS"
AppVersion={#JMS_VERSION}
VersionInfoVersion={#InstallerVersion}
VersionInfoProductTextVersion={#JMS_VERSION}
VersionInfoProductName=JMS
AppPublisher="Jim608"
DefaultDirName={localappdata}\Programs\JMS
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputBaseFilename=jms_setup
Compression=lzma
SolidCompression=yes
WizardStyle=modern

SetupLogging=yes
UninstallLogging=yes
UninstallDisplayName="JMS"
UninstallDisplayIcon={app}\jms.exe
SetupIconFile="{#SourcePath}\icons\jms\icon.ico"
LicenseFile="{#SourcePath}\LICENSE"
WizardImageFile={#SourcePath}\assets\windows-installer\jms-installer-100.bmp,{#SourcePath}\assets\windows-installer\jms-installer-125.bmp,{#SourcePath}\assets\windows-installer\jms-installer-150.bmp

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#JMS_BUNDLE}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\JMS"; Filename: "{app}\jms.exe"
Name: "{autodesktop}\JMS"; Filename: "{app}\jms.exe"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Classes\jms"; ValueType: string; ValueName: ""; ValueData: "URL:JMS"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\jms"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\jms\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\jms.exe"",0"
Root: HKA; Subkey: "Software\Classes\jms\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\jms.exe"" ""%1"""

[Run]
Filename: "{app}\jms.exe"; Description: "{cm:LaunchProgram,JMS}"; Flags: nowait postinstall skipifsilent

[Code]
// Older builds leave their window open after launching Setup. Ask before
// sending a normal close request, before Restart Manager scans locked files.
function FindWindowEx(Parent, After: HWND; ClassName: String; Title: LongWord): HWND;
  external 'FindWindowExW@user32.dll stdcall setuponly';
function GetWindowThreadProcessId(Wnd: HWND; var ProcessId: LongWord): LongWord;
  external 'GetWindowThreadProcessId@user32.dll stdcall setuponly';
function GetProp(Wnd: HWND; Name: String): THandle;
  external 'GetPropW@user32.dll stdcall setuponly';
function OpenProcess(Access: LongWord; Inherit: Integer; ProcessId: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall setuponly';
function QueryFullProcessImageName(Process: THandle; Flags: LongWord;
  Buffer: String; var Size: LongWord): Integer;
  external 'QueryFullProcessImageNameW@kernel32.dll stdcall setuponly';
function WaitForSingleObject(Handle: THandle; Timeout: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall setuponly';
function CloseHandle(Handle: THandle): Integer;
  external 'CloseHandle@kernel32.dll stdcall setuponly';

function FindInstalledJms(var Target: HWND; var TargetPid: LongWord): Boolean;
var
  Wnd: HWND;
  Pid, Size: LongWord;
  Process: THandle;
  Image, Expected: String;
begin
  Result := False;
  Target := 0;
  TargetPid := 0;
  Wnd := 0;
  Expected := ExpandConstant('{app}\jms.exe');
  repeat
    Wnd := FindWindowEx(0, Wnd, 'FLUTTER_RUNNER_WIN32_WINDOW', 0);
    if Wnd = 0 then Break;
    if GetWindowThreadProcessId(Wnd, Pid) = 0 then Continue;
    Process := OpenProcess($1000, 0, Pid); // PROCESS_QUERY_LIMITED_INFORMATION
    if Process = 0 then Continue;
    try
      Size := 32768;
      SetLength(Image, Size);
      if QueryFullProcessImageName(Process, 0, Image, Size) = 0 then Continue;
      if not PathSame(Copy(Image, 1, Size), Expected) then Continue;
      // Match the marker set by runner/main.cpp. Leave multiple windows and
      // isolated test profiles for the user to manage.
      if (Target <> 0) or (GetProp(Wnd, 'JMSMainProfileWindow') <> 1) then Exit;
      Target := Wnd;
      TargetPid := Pid;
    finally
      CloseHandle(Process);
    end;
  until False;
  Result := True;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Wnd, Current: HWND;
  Pid, CurrentPid: LongWord;
  Process: THandle;
begin
  Result := True;
  if CurPageID <> wpReady then Exit;
  if not FileExists(ExpandConstant('{app}\jms.exe')) then Exit;
  Result := False;
  if not FindInstalledJms(Wnd, Pid) then begin
    if not WizardSilent then
      MsgBox('Please close all windows of this JMS installation and try again.',
        mbInformation, MB_OK);
    Exit;
  end;
  if Wnd = 0 then begin
    Result := True;
    Exit;
  end;
  if WizardSilent then Exit;
  if MsgBox('JMS is still running. Finish playback and save any changes before continuing.'#13#10#13#10 +
      'Close the installed JMS window now and continue?',
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2) <> IDYES then Exit;

  Process := OpenProcess($100000, 0, Pid); // SYNCHRONIZE
  if Process <> 0 then begin
    try
      if FindInstalledJms(Current, CurrentPid) and (Current = Wnd) and
         (CurrentPid = Pid) then begin
        if PostMessage(Wnd, $0010, 0, 0) then begin // WM_CLOSE
          if WaitForSingleObject(Process, 3000) <> 0 then begin
            MsgBox('JMS has not exited yet. Wait for it to close and try again.',
              mbInformation, MB_OK);
            Exit;
          end;
        end;
      end;
    finally
      CloseHandle(Process);
    end;
  end;
  Result := FindInstalledJms(Current, CurrentPid) and (Current = 0);
  if not Result then
    MsgBox('JMS is still running. Close it manually and try again.', mbInformation, MB_OK);
end;
