@echo off
:: ===========================================================================
:: DEBUG WRAPPER - keeps the window open no matter what happens, and writes
:: a full transcript log next to this script so you can see exactly where
:: it dies even if the window still closes for some other reason.
:: ===========================================================================
if /i "%~1"=="__RELAUNCHED__" goto :afterrelaunch
cmd /k ""%~f0" __RELAUNCHED__ %*"
exit /b
:afterrelaunch
shift

setlocal EnableDelayedExpansion
title ScrambledMesh
color 0A

set "LOGFILE=%~dp0ScrambledMesh-debug-log.txt"
echo ===== Run started %date% %time% ===== > "%LOGFILE%"
call :log "Script relaunched inside persistent cmd /k shell."
call :log "Command line args: %*"
call :log "CHECKPOINT A - about to enter Require-admin block"

:: ===========================================================================
:: Set-NetworkIdentity-WiFi.bat
:: Auto-detects the connected Wi-Fi adapter, generates a random MAC, lets
:: DHCP hand back a real IP lease, applies both, then reverts to ORIGINAL
:: values on keypress / Ctrl+C.
:: Created by FD
::
:: Usage:
::   Right-click Set-NetworkIdentity-WiFi.bat and choose "Run as
::   administrator" from the menu. Windows will show a UAC confirmation
::   prompt - accept it. Do NOT just double-click the file; it will not
::   elevate itself, and it will refuse to continue without admin rights.
::   Set-NetworkIdentity-WiFi.bat [DNS1] [DNS2]
::
:: IMPORTANT LIMITATION:
::   Batch scripts cannot detect the console window being closed with the X
::   button, and cannot reliably catch Ctrl+C either - cmd.exe intercepts it
::   with its own "Terminate batch job (Y/N)?" prompt. If you see that
::   prompt, answer "N" (not Y) - that lets this script keep running from
::   where it left off, including any pending adapter re-enable/revert
::   step. Answering "Y" kills the process immediately and, if that
::   happens between disabling and re-enabling the adapter, can leave
::   Wi-Fi switched off until the safety net below catches it on your next
::   run (or you re-enable it manually - see README). Revert only fires
::   reliably on a normal keypress at the "press any key to REVERT" prompt.
:: ===========================================================================

set "SCRIPT_OK=1"

:: --- Require admin (must be launched via right-click > Run as Administrator) ---
call :log "CHECKPOINT B - inside Require-admin block, before net session"
net session >nul 2>&1
call :log "Admin check errorlevel: %errorlevel%"
if %errorlevel% neq 0 (
    echo.
    echo [FAILED] This script must be run as Administrator.
    echo.
    echo          Close this window, then right-click ScrambledMesh.bat in
    echo          File Explorer and choose "Run as administrator" from the
    echo          menu. Accept the UAC prompt when Windows shows it.
    echo.
    echo          Just double-clicking the file will NOT work - this script
    echo          does not elevate itself, by design.
    echo.
    call :log "FAILED: not running as admin."
    pause
    exit /b 1
)

set "DNS1=%~1"
set "DNS2=%~2"
if "%DNS1%"=="" set "DNS1=8.8.8.8"
if "%DNS2%"=="" set "DNS2=1.1.1.1"

call :banner

echo Loading...
echo.

:: ---------------------------------------------------------------------
:: Step -2: Preflight - confirm this machine actually has what the
:: script depends on, before touching any network settings. This script
:: relies on PowerShell's NetAdapter/NetTCPIP modules (not just netsh),
:: which are standard on Windows 8/Server 2012 and later but can be
:: missing on Windows 7, locked down by group policy, or absent if
:: PowerShell itself was removed/blocked.
:: ---------------------------------------------------------------------
call :log "CHECKPOINT PREFLIGHT - checking PowerShell + Get-NetAdapter + WlanSvc"
where powershell >nul 2>&1
if %errorlevel% neq 0 (
    echo [FAILED] PowerShell was not found on this machine.
    echo          This script requires PowerShell for adapter detection and
    echo          configuration ^(it's standard on all supported Windows
    echo          versions - if it's missing here, it may be blocked by
    echo          policy on this device^).
    call :log "FAILED: powershell.exe not found."
    set "SCRIPT_OK=0"
    goto :end_fail
)

for /f "usebackq delims=" %%V in (`powershell -NoProfile -Command "if (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) { 'OK' } else { 'MISSING' }"`) do set "PFCHECK1=%%V"
call :log "Get-NetAdapter cmdlet check: [%PFCHECK1%]"
if not "%PFCHECK1%"=="OK" (
    echo [FAILED] The Get-NetAdapter PowerShell cmdlet is not available.
    echo          This usually means an older Windows version ^(the NetAdapter
    echo          module shipped starting with Windows 8 / Server 2012^). This
    echo          script isn't compatible with older Windows on this point.
    call :log "FAILED: Get-NetAdapter cmdlet missing - likely Windows 7 or older, or module disabled."
    set "SCRIPT_OK=0"
    goto :end_fail
)

for /f "usebackq delims=" %%V in (`powershell -NoProfile -Command "try { (Get-Service -Name WlanSvc -ErrorAction Stop).Status } catch { 'MISSING' }"`) do set "PFCHECK2=%%V"
call :log "WlanSvc service check: [%PFCHECK2%]"
if "%PFCHECK2%"=="MISSING" (
    echo [FAILED] The Wireless AutoConfig service ^(WlanSvc^) was not found.
    echo          This usually means this machine has no Wi-Fi hardware/driver
    echo          recognized by Windows.
    call :log "FAILED: WlanSvc service does not exist on this machine."
    set "SCRIPT_OK=0"
    goto :end_fail
)
if not "%PFCHECK2%"=="Running" (
    echo [FAILED] The Wireless AutoConfig service ^(WlanSvc^) is not running.
    echo          Current status: %PFCHECK2%
    echo          Enable it via services.msc ^(Wireless AutoConfig^) and retry.
    call :log "FAILED: WlanSvc service status was [%PFCHECK2%], not Running."
    set "SCRIPT_OK=0"
    goto :end_fail
)
call :log "Preflight checks passed."

:: ---------------------------------------------------------------------
:: Step -1: Safety net - re-enable any Wi-Fi adapter left DISABLED by a
:: previous run of this script that got killed mid-way (window closed,
:: Ctrl+C, power loss, etc. between an admin=disable and admin=enable
:: call). Without this, a crashed run can leave your Wi-Fi permanently
:: off until someone manually re-enables it in Settings/Device Manager.
:: ---------------------------------------------------------------------
call :log "CHECKPOINT SAFETY - scanning for disabled Wi-Fi adapters"
for /f "usebackq delims=" %%N in (`powershell -NoProfile -Command "Get-NetAdapter -Physical | Where-Object {($_.MediaType -match '802.11') -or ($_.PhysicalMediaType -match '802.11')} | Where-Object {$_.Status -eq 'Disabled'} | ForEach-Object {$_.Name}"`) do (
    if not "%%N"=="" (
        echo [!] Found a disabled Wi-Fi adapter: "%%N" - re-enabling it
        echo     ^(this is almost always leftover from a previous run that
        echo     didn't finish cleanly^)...
        call :log "Safety net: re-enabling previously-disabled adapter [%%N]"
        netsh interface set interface "%%N" admin=enable >nul 2>&1
        call :log "Safety net admin=enable errorlevel: !errorlevel!"
        call :sleep 2
    )
)

:: ---------------------------------------------------------------------
:: Step 0: Auto-detect the connected Wi-Fi adapter
:: NOTE: this used to parse the "Name"/"State" labels out of
:: `netsh wlan show interfaces` text output. Those labels (and the
:: "connected" value) are LOCALIZED - on a non-English Windows install
:: they render as different text (e.g. French "Nom"/"Etat"), silently
:: breaking detection with no Wi-Fi adapter ever found. Get-NetAdapter's
:: property names and enum values (Name, Status="Up") are not localized,
:: so this works the same on every language/region.
:: ---------------------------------------------------------------------
echo ------------------------------------------------------------------
call :typing "[*] Detecting connected Wi-Fi adapter..."
echo ------------------------------------------------------------------

set "ADAPTER="
set "WLANSTATE="

for /f "usebackq tokens=1,2 delims=|" %%A in (`powershell -NoProfile -Command "$a = Get-NetAdapter -Physical | Where-Object {$_.InterfaceType -eq 71} | Sort-Object {$_.Status -ne 'Up'} | Select-Object -First 1; if ($a) { $a.Name + '|' + $a.Status }"`) do (
    set "ADAPTER=%%A"
    set "WLANSTATE=%%B"
)

call :log "Detected ADAPTER=[%ADAPTER%] WLANSTATE=[%WLANSTATE%]"

if not defined ADAPTER (
    echo [FAILED] No Wi-Fi adapter found on this system.
    echo          Make sure a wireless adapter is installed and enabled.
    call :log "FAILED: no physical 802.11 adapter detected via Get-NetAdapter."
    set "SCRIPT_OK=0"
    goto :end_fail
)

if /i not "%WLANSTATE%"=="Up" (
    echo [FAILED] Wi-Fi adapter "%ADAPTER%" was found but is not connected.
    echo          Current state: %WLANSTATE%
    echo          Connect to a Wi-Fi network first, then rerun this script.
    call :log "FAILED: adapter found but state was [%WLANSTATE%], not connected."
    set "SCRIPT_OK=0"
    goto :end_fail
)

echo [SUCCESS] Wi-Fi adapter detected: "%ADAPTER%" ^(state: %WLANSTATE%^)
call :sleep 1

:: ---------------------------------------------------------------------
:: Step 1: Snapshot ORIGINAL config so we can restore it later
:: NOTE: this used to parse English-only labels ("IP Address", "Default
:: Gateway", "DHCP enabled", "Subnet Prefix", "Statically Configured
:: DNS") out of `netsh interface ip show config` text. Those labels are
:: LOCALIZED on non-English Windows installs, which silently produced
:: garbage/empty values on another machine. Get-NetIPConfiguration /
:: Get-NetIPInterface / Get-DnsClientServerAddress return the same
:: property names and enum values on every language/region, so this one
:: PowerShell call replaces all of that text-scraping.
:: ---------------------------------------------------------------------
echo.
call :typing "[*] Saving original configuration for later restore..."

set "ORIGIP="
set "ORIGGW="
set "ORIGMASK="
set "ORIGDHCP="
set "ORIGDNS="

for /f "usebackq tokens=1-5 delims=|" %%A in (`powershell -NoProfile -Command "$ErrorActionPreference='SilentlyContinue'; $ifc = Get-NetIPInterface -InterfaceAlias '%ADAPTER%' -AddressFamily IPv4; $cfg = Get-NetIPConfiguration -InterfaceAlias '%ADAPTER%'; $ipObj = $cfg.IPv4Address | Select-Object -First 1; $ip = $ipObj.IPAddress; $prefix = $ipObj.PrefixLength; $gw = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop; if ($ifc.Dhcp -eq 'Enabled') { $dhcp = 'Yes' } else { $dhcp = 'No' }; $dns = (Get-DnsClientServerAddress -InterfaceAlias '%ADAPTER%' -AddressFamily IPv4).ServerAddresses -join ','; function CidrMask([int]$p) { if ($p -le 0) { return '0.0.0.0' }; $bits = ('1'*$p).PadRight(32,'0'); $o = 0..3 | ForEach-Object { [Convert]::ToByte($bits.Substring($_*8,8),2) }; return ($o -join '.') }; $mask = CidrMask $prefix; Write-Output ($ip+'|'+$mask+'|'+$gw+'|'+$dhcp+'|'+$dns)"`) do (
    set "ORIGIP=%%A"
    set "ORIGMASK=%%B"
    set "ORIGGW=%%C"
    set "ORIGDHCP=%%D"
    set "ORIGDNS=%%E"
)

call :log "ORIGIP=[%ORIGIP%] ORIGGW=[%ORIGGW%] ORIGMASK=[%ORIGMASK%] ORIGDHCP=[%ORIGDHCP%] ORIGDNS=[%ORIGDNS%]"

if not defined ORIGIP (
    echo [FAILED] Could not read current IP config for "%ADAPTER%".
    call :log "FAILED: ORIGIP not captured - Get-NetIPConfiguration query failed."
    set "SCRIPT_OK=0"
    goto :end_fail
)

echo [SUCCESS] Original config captured:
echo           IP:      %ORIGIP%
echo           Mask:    %ORIGMASK%
if defined ORIGGW echo           Gateway: %ORIGGW%
echo           DHCP:    %ORIGDHCP%
if defined ORIGDNS echo           DNS:     %ORIGDNS%

:: Snapshot original MAC override (if one already exists in the registry)
set "REGBASE=HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}"
set "FOUNDKEY="

for /f "usebackq delims=" %%G in (`powershell -NoProfile -Command "(Get-NetAdapter -Name '%ADAPTER%').InterfaceGuid"`) do set "ADAPTERGUID=%%G"

call :log "ADAPTERGUID=[%ADAPTERGUID%]"

if not defined ADAPTERGUID (
    echo [FAILED] Could not resolve adapter GUID for "%ADAPTER%".
    echo          This uses PowerShell's Get-NetAdapter cmdlet. If that
    echo          also failed, PowerShell may be missing/blocked, or the
    echo          adapter name may not match exactly - check the log.
    call :log "FAILED: Get-NetAdapter did not return a GUID."
    powershell -NoProfile -Command "Get-NetAdapter -Name '%ADAPTER%'" >> "%LOGFILE%" 2>&1
    set "SCRIPT_OK=0"
    goto :end_fail
)

for /f "delims=" %%K in ('reg query "%REGBASE%" 2^>nul ^| findstr /r "^HKEY.*[0-9][0-9][0-9][0-9]$"') do (
    for /f "tokens=3" %%V in ('reg query "%%K" /v NetCfgInstanceId 2^>nul ^| findstr NetCfgInstanceId') do (
        if /i "%%V"=="%ADAPTERGUID%" set "FOUNDKEY=%%K"
    )
)

call :log "FOUNDKEY=[%FOUNDKEY%]"

if not defined FOUNDKEY (
    echo [FAILED] Could not locate registry key for this adapter.
    echo          This NIC/driver may not support a NetworkAddress override.
    call :log "FAILED: could not match ADAPTERGUID to a registry subkey under %REGBASE%."
    set "SCRIPT_OK=0"
    goto :end_fail
)

set "ORIGMAC_EXISTED=0"
for /f "tokens=2,*" %%A in ('reg query "%FOUNDKEY%" /v NetworkAddress 2^>nul ^| findstr /i "NetworkAddress"') do (
    set "ORIGMAC=%%B"
    set "ORIGMAC_EXISTED=1"
)

if "%ORIGMAC_EXISTED%"=="1" (
    echo [SUCCESS] Original MAC override on record: %ORIGMAC%
) else (
    echo [SUCCESS] No existing override - adapter is on its hardware MAC.
)
call :sleep 1

:: ---------------------------------------------------------------------
:: Step 2: (removed) - We used to hand-pick a random static IP inside
:: the current /24 here. That's what was breaking Wi-Fi connectivity:
:: a guessed IP can collide with a DHCP-leased address, land outside
:: the router's actual DHCP scope, miss VLAN/subnet quirks, or simply
:: get blocked by routers that only answer clients they've handed out
:: a lease to. The real MAC-randomization approach is: change the MAC,
:: then let the router's own DHCP server hand back a normal, working
:: lease - exactly like Windows' own per-network MAC randomization
:: feature does. So we just need the gateway for later revert-to-static
:: bookkeeping; no candidate IP is generated anymore.
:: ---------------------------------------------------------------------
if defined ORIGGW (
    set "GATEWAY=%ORIGGW%"
) else (
    for /f "tokens=1,2,3 delims=." %%a in ("%ORIGIP%") do set "GATEWAY=%%a.%%b.%%c.1"
)

:: ---------------------------------------------------------------------
:: Step 3: Generate a random, valid, locally-administered unicast MAC
:: ---------------------------------------------------------------------
echo.
call :typing "[*] Generating random MAC address..."

set "HEXCHARS=0123456789ABCDEF"
set "SECONDDIGITS=26AE"

set /a "IDX=%RANDOM% %% 4"
set /a "R1=%RANDOM% %% 16"
call set "D1=%%HEXCHARS:~%R1%,1%%"
call set "D2=%%SECONDDIGITS:~%IDX%,1%%"

set "NEWMAC=%D1%%D2%"
for /l %%n in (1,1,5) do (
    set /a "RA=%RANDOM% %% 16"
    set /a "RB=%RANDOM% %% 16"
    call set "DA=%%HEXCHARS:~!RA!,1%%"
    call set "DB=%%HEXCHARS:~!RB!,1%%"
    set "NEWMAC=!NEWMAC!!DA!!DB!"
)

echo [SUCCESS] Random MAC selected: %NEWMAC%
call :sleep 1

:: ---------------------------------------------------------------------
:: Step 4: Apply random MAC
:: ---------------------------------------------------------------------
echo.
call :typing "[*] Applying new MAC address: %NEWMAC%"
reg add "%FOUNDKEY%" /v NetworkAddress /t REG_SZ /d %NEWMAC% /f >nul
if %errorlevel% neq 0 (
    echo [FAILED] Could not write MAC address to registry.
    set "SCRIPT_OK=0"
    goto :end_fail
) else (
    echo [SUCCESS] Registry updated.
)

echo.
call :typing "[*] Restarting adapter to apply MAC change..."
netsh interface set interface "%ADAPTER%" admin=disable >nul
call :log "Adapter disable (apply) errorlevel: %errorlevel%"
call :spinner 2
netsh interface set interface "%ADAPTER%" admin=enable >nul
call :log "Adapter enable (apply) errorlevel: %errorlevel%"
call :spinner 3
echo [SUCCESS] Adapter restarted.

:: ---------------------------------------------------------------------
:: Step 5: Get a fresh DHCP lease for the new MAC + apply DNS
:: ---------------------------------------------------------------------
echo.
call :typing "[*] Requesting a fresh DHCP lease for the new MAC..."
netsh interface ip set address name="%ADAPTER%" source=dhcp >nul 2>&1
call :log "set address source=dhcp errorlevel: %errorlevel%"
ipconfig /release "%ADAPTER%" >nul 2>&1
call :log "ipconfig /release errorlevel: %errorlevel%"
ipconfig /renew "%ADAPTER%" >nul 2>&1
set "RENEWRC=%errorlevel%"
call :log "ipconfig /renew errorlevel: %RENEWRC%"
if %RENEWRC% neq 0 (
    echo [FAILED] Could not obtain a DHCP lease on "%ADAPTER%".
    echo          The router may not have handed out an address yet -
    echo          check the debug log and your Wi-Fi connection.
    set "SCRIPT_OK=0"
    goto :end_fail
) else (
    echo [SUCCESS] DHCP lease acquired for the new MAC.
)

echo.
call :typing "[*] Setting DNS servers: %DNS1%, %DNS2%"
netsh interface ip set dns name="%ADAPTER%" static %DNS1% primary >nul
if %errorlevel% neq 0 (
    echo [FAILED] Could not set primary DNS.
) else (
    netsh interface ip add dns name="%ADAPTER%" %DNS2% index=2 >nul
    echo [SUCCESS] DNS configured.
)

:: ---------------------------------------------------------------------
:: Summary + hold until revert
:: ---------------------------------------------------------------------
echo.
echo ===================== ACTIVE (RANDOMIZED) CONFIG =====================
call :log "Pre-display (ACTIVE) ADAPTER=[%ADAPTER%]"
if defined ADAPTER (
    ipconfig | findstr /i /c:"!ADAPTER!" /c:"IPv4" /c:"Subnet" /c:"Default Gateway" 2>>"%LOGFILE%"
) else (
    call :log "WARNING: ADAPTER was undefined at ACTIVE display step - showing unfiltered ipconfig."
    ipconfig | findstr /i /c:"IPv4" /c:"Subnet" /c:"Default Gateway"
)
echo.
if defined ADAPTER (
    getmac /v /fo table | findstr /i "!ADAPTER!" 2>>"%LOGFILE%"
) else (
    getmac /v /fo table
)
echo ========================================================================
echo.
echo [SUCCESS] Random network identity is now ACTIVE on "%ADAPTER%".
echo.
echo Press any key at any time to REVERT to the original MAC/IP and exit.
echo (Ctrl+C does NOT reliably revert - it may kill the script instead.
echo  Closing the window with X does NOT revert either. Press a key to be safe.)
echo.
:: FIX: a stray keystroke can end up sitting in the console's input buffer
:: at this point - most commonly the Enter/click used to accept the UAC
:: elevation prompt a moment ago, which can leak into the new console's
:: stdin. If we don't clear that out, the very next "pause" instantly
:: consumes it and reverts immediately without you ever touching a key.
:: Flushing the input buffer here guarantees "pause" waits for a REAL,
:: fresh keypress.
powershell -NoProfile -Command "$Host.UI.RawUI.FlushInputBuffer()" >nul 2>&1
call :log "Input buffer flushed before critical pause."
pause >nul

:: ---------------------------------------------------------------------
:: Revert
:: ---------------------------------------------------------------------
:revert
call :log "Revert triggered."
echo.
echo ------------------------------------------------------------------
call :typing "[*] Reverting to original configuration..."
echo ------------------------------------------------------------------

if "%ORIGMAC_EXISTED%"=="1" (
    call :typing "[*] Restoring original MAC override: %ORIGMAC%"
    reg add "%FOUNDKEY%" /v NetworkAddress /t REG_SZ /d %ORIGMAC% /f >nul
    if !errorlevel! equ 0 (echo [SUCCESS] MAC override restored.) else (echo [FAILED] Could not restore MAC override.)
) else (
    call :typing "[*] Removing MAC override (restoring hardware MAC)..."
    reg delete "%FOUNDKEY%" /v NetworkAddress /f >nul 2>&1
    echo [SUCCESS] MAC override removed.
)

call :typing "[*] Restarting adapter to apply MAC restore..."
netsh interface set interface "%ADAPTER%" admin=disable >nul
call :spinner 2
netsh interface set interface "%ADAPTER%" admin=enable >nul
call :spinner 3
echo [SUCCESS] Adapter restarted.

echo.
if /i "%ORIGDHCP%"=="Yes" (
    call :typing "[*] Restoring DHCP (IP + DNS)..."
    netsh interface ip set address name="%ADAPTER%" source=dhcp >nul 2>&1
    netsh interface ip set dns name="%ADAPTER%" source=dhcp >nul 2>&1
    echo [SUCCESS] DHCP restored.
) else (
    call :typing "[*] Restoring original static IP: %ORIGIP% / %ORIGMASK% via %GATEWAY%"
    netsh interface ip set address name="%ADAPTER%" static %ORIGIP% %ORIGMASK% %GATEWAY% 1 >nul 2>&1
    if !errorlevel! equ 0 (echo [SUCCESS] Static IP restored.) else (echo [FAILED] Could not restore static IP.)
    if defined ORIGDNS (
        call :typing "[*] Restoring original DNS: %ORIGDNS%"
        netsh interface ip set dns name="%ADAPTER%" static %ORIGDNS% primary >nul 2>&1
        echo [SUCCESS] DNS restored.
    ) else (
        netsh interface ip set dns name="%ADAPTER%" source=dhcp >nul 2>&1
        echo [SUCCESS] DNS reset to DHCP.
    )
)

echo.
echo ===================== RESTORED CONFIGURATION =====================
call :log "Pre-display (RESTORED) ADAPTER=[%ADAPTER%]"
if defined ADAPTER (
    ipconfig | findstr /i /c:"!ADAPTER!" /c:"IPv4" /c:"Subnet" /c:"Default Gateway" 2>>"%LOGFILE%"
) else (
    call :log "WARNING: ADAPTER was undefined at RESTORED display step - showing unfiltered ipconfig."
    ipconfig | findstr /i /c:"IPv4" /c:"Subnet" /c:"Default Gateway"
)
echo.
if defined ADAPTER (
    getmac /v /fo table | findstr /i "!ADAPTER!" 2>>"%LOGFILE%"
) else (
    getmac /v /fo table
)
echo ====================================================================
echo.
echo [SUCCESS] Revert complete. Original identity restored.
call :typing "Script by FD - thanks for using it."
echo.
call :log "Revert complete - closing window."
echo Closing...
call :sleep 1
:: Belt-and-suspenders: "exit" alone terminates this cmd.exe (and its
:: window) since the whole script runs inside the persistent cmd /k
:: shell from the top of the file. Just in case something is holding
:: that shell open, also force-kill this console's own process by PID.
for /f "tokens=2 delims=," %%P in ('tasklist /v /fo csv /nh ^| findstr /i /c:"ScrambledMesh"') do (
    taskkill /f /pid %%~P >nul 2>&1
)
exit

:end_fail
call :log "SCRIPT FAILED - see messages above/in this log for the cause."
if defined ADAPTER (
    call :log "Failsafe: forcing admin=enable on [%ADAPTER%] before exiting on failure."
    netsh interface set interface "%ADAPTER%" admin=enable >nul 2>&1
    call :log "Failsafe admin=enable errorlevel: !errorlevel!"
)
echo.
echo ========================================================================
echo   RESULT: SCRIPT FAILED - see [FAILED] messages above for the cause.
echo   A full debug log was written to:
echo   %LOGFILE%
echo ========================================================================
echo.
pause
exit /b 1

:: ===========================================================================
:: Helper subroutines
:: ===========================================================================

:banner
cls
echo ------------------------------------------------------------------
echo   ScrambledMesh - Wi-Fi Identity Randomizer  [build: v13-loading]
echo ------------------------------------------------------------------
echo   NOTE: this briefly disables/re-enables your Wi-Fi adapter twice.
echo   A short pause with dots is normal - please let it finish. If
echo   Windows ever shows "Terminate batch job (Y/N)?", answer N, not Y,
echo   so the script can finish safely instead of leaving Wi-Fi off.
echo ------------------------------------------------------------------
echo.
goto :eof

:typing
:: Just print the line with a plain echo. The old version tried to fake a
:: character-by-character "typing" animation with `set /p`, but `set /p`
:: silently trims trailing whitespace and doesn't reliably preserve output
:: order across separate calls - that's what was eating spaces and later
:: scrambling letters. `echo` prints the whole line atomically and
:: correctly, every time.
echo %~1
goto :eof

:spinner
setlocal
set /a "secs=%~1"
for /l %%s in (1,1,%secs%) do (
    for /l %%c in (1,1,4) do (
        <nul set /p "=."
        ping -n 1 -w 250 127.0.0.1 >nul
    )
)
echo.
endlocal
goto :eof

:sleep
setlocal
set /a "s=%~1"
ping -n %s% 127.0.0.1 >nul
endlocal
goto :eof

:log
echo [%date% %time%] %~1 >> "%LOGFILE%"
goto :eof
