# ScrambledMesh
made for Aleksa (We will not be controlled)

A Windows batch script that temporarily randomizes your Wi-Fi adapter's
MAC address, gets a fresh DHCP-assigned IP under that new MAC, then
cleanly reverts everything back to your original configuration when
you're done.

## What it does

1. Auto-detects your currently connected Wi-Fi adapter.
2. Snapshots your original MAC override (if any), IP, subnet mask,
   gateway, DHCP status, and DNS servers — so it can restore them exactly.
3. Generates a random, valid, locally-administered MAC address.
4. Applies the new MAC, restarts the adapter, and requests a fresh DHCP
   lease so the router hands back a real, working address for it.
5. Applies your DNS servers, then shows you the new "active" configuration.
6. Waits for a keypress.
7. On keypress, reverts the MAC, IP, DNS, and DHCP settings back to
   exactly what they were before, restarts the adapter again, and exits.

## Requirements

- Windows with a Wi-Fi adapter, currently connected to a network.
- Windows 8 / Server 2012 or later (needs PowerShell's NetAdapter/NetTCPIP
  modules — see v12 fix below). The script checks for this itself and
  fails with a clear message if it's missing.
- Administrator privileges. **You must launch this script by right-clicking
  it and choosing "Run as administrator" — see Usage below.**


## Usage

**Right-click `ScrambledMesh.bat` in File Explorer and choose "Run as
administrator"** from the context menu, then accept the UAC prompt when
Windows shows it.

```
ScrambledMesh.bat [DNS1] [DNS2]
```
Defaults to `8.8.8.8` and `1.1.1.1` if not specified. (Custom DNS args
only work if you pass them when invoking from an already-elevated
command line — see the note below.)

### Do

- **Do** right-click the file and select "Run as administrator" every
  time you run it.
- **Do** accept the UAC prompt that appears — the script cannot proceed
  without it and will tell you so if you decline or dismiss it.
- **Do** wait for the "[SUCCESS] Random network identity is now ACTIVE"
  message before assuming the new MAC/IP are live.

### Do NOT

- **Do NOT** just double-click the file expecting it to elevate itself.
  It won't — it checks for admin rights and immediately fails with a
  `[FAILED] This script must be run as Administrator` message if you
  launch it without elevation.
- **Do NOT** close the console window with the X button or press Ctrl+C
  to stop it. Neither reliably triggers the revert step (see Known
  Limitation below), which can leave your MAC/IP in the randomized
  state until you rerun the script or reboot.
- **Do NOT** move or rename the script while it's mid-run — its log
  file and self-references are tied to its current path.

> **Note on passing DNS arguments via right-click:** Windows' right-click
> "Run as administrator" doesn't give you a way to pass command-line
> arguments through the context menu. If you want custom DNS servers
> instead of the 8.8.8.8 / 1.1.1.1 defaults, open an already-elevated
> `cmd.exe` (Start menu → search `cmd` → right-click → Run as
> administrator) and run `ScrambledMesh.bat 1.2.3.4 5.6.7.8` from there
> instead.

## Ending a session

Press any key at the "Press any key to REVERT" prompt to restore your
original configuration and exit.

**Known limitation:** batch scripts can't reliably detect the console
window being closed via the X button, and can't reliably catch Ctrl+C
either (cmd.exe intercepts it with its own "Terminate batch job (Y/N)?"
prompt — answering Y kills the process before revert code runs). Revert
only fires reliably on a normal keypress at the prompt above.

## If the script dies and Wi-Fi won't turn back on

The script briefly disables and re-enables your Wi-Fi adapter twice
(once to apply the new MAC, once to revert it). If it's killed in that
narrow window — window closed, Ctrl+C, power loss — the adapter can be
left switched off at the OS level, which looks like "my Wi-Fi
disappeared."

Two things guard against this:

- **On every startup**, the script scans for any Wi-Fi adapter that's
  currently disabled and automatically re-enables it before doing
  anything else, on the assumption it's leftover from an interrupted
  run. You'll see a `[!] Found a disabled Wi-Fi adapter... re-enabling
  it` message if this fires.
- **On any failure**, the script forces the adapter back on before it
  prints the failure message and exits.

If you ever hit the **"Terminate batch job (Y/N)?"** prompt (from
pressing Ctrl+C), answer **N**, not Y — that lets the script keep
running and reach its own cleanup/re-enable code. Answering Y kills it
instantly, which is the one scenario neither safeguard above can catch
mid-command.

**Manual emergency fix**, if you ever end up with no Wi-Fi and don't
want to wait for the script's self-heal: open an elevated Command
Prompt (Start → search `cmd` → right-click → Run as administrator) and
run:
```
netsh interface set interface "Wi-Fi" admin=enable
```
Replace `"Wi-Fi"` with your adapter's actual name if it's different —
check via `netsh interface show interface`. You can also just re-enable
it from Settings → Network & Internet, or Device Manager.

## Debug log

Each run writes `ScrambledMesh-debug-log.txt` next to the script,
overwritten fresh on every run. If something fails, this log — not just
what scrolled by on screen — is the most useful thing to share when
troubleshooting, since it captures internal state (detected adapter,
captured original config, registry keys, errorlevels) that isn't all
shown in the console.

## Version history / notable fixes

- **v4 (self-elevate):** Switched from relying on Explorer's right-click
  "Run as Administrator" to self-elevating via PowerShell with an
  explicit working directory — fixed the debug log silently landing in
  `C:\Windows\System32` instead of next to the script.
- **v5 (flush input):** Added an explicit console input-buffer flush
  right before the "press any key to REVERT" prompt. Without it, a
  stray buffered keystroke (most likely the Enter/click used to accept
  the UAC prompt) could leak into the new console and cause an instant,
  unintended revert with no visible keypress.
- **v6 (no stray parens):** Removed a literal `(` character that had
  ended up inside a quoted `delims=` list, nested inside parenthesized
  `if`/`for` blocks. cmd.exe counts parentheses to find block
  boundaries, and that stray character (even quoted) was enough to
  desync the count and throw `"( was unexpected at this time."`.
- **v7 (CRLF line endings):** The script had been round-tripping through
  an editing environment that saved it with Unix-style LF-only line
  endings. cmd.exe's parser — particularly its block-scanning for
  multi-line `if (...)` / `for (...) do (...)` constructs — has
  long-documented flaky behavior on non-CRLF batch files. Converting
  the file to proper CRLF line endings was likely the real fix behind
  several of the intermittent, hard-to-reproduce parsing failures seen
  in earlier builds.
- **v8 (DHCP instead of a guessed static IP):** The script used to
  generate a random IP inside the current `/24` and force-assign it as
  a static address after the MAC change. That guessed IP could collide
  with an address DHCP had already leased to someone else, fall outside
  the router's actual DHCP pool, or simply get ignored by routers that
  only talk to clients they've handed a lease to — producing the
  classic "connected, no internet" state. Fixed by dropping the guessed
  static IP entirely: after the MAC change, the script now requests a
  normal DHCP lease (`ipconfig /release` + `/renew`), the same way
  Windows' own per-network MAC randomization feature does it.
- **v9 (manual elevation):** Reverted the v4 self-elevation approach.
  The script no longer relaunches itself via PowerShell — you must
  start it yourself via right-click → "Run as administrator." If it
  isn't elevated, it fails immediately with an explicit on-screen
  instruction instead of trying (and possibly failing silently) to
  elevate itself.
- **v10 (drop wmic):** Adapter GUID lookup previously shelled out to
  `wmic nic where ... get GUID`. `wmic` is deprecated and removed by
  default starting with Windows 11 23H2+, so on those builds this step
  failed outright with `'wmic' is not recognized...`. Replaced it with
  PowerShell's `Get-NetAdapter -Name '<adapter>' | .InterfaceGuid`,
  which returns the same GUID format and is present on every currently
  supported Windows version.
- **v11 (adapter safety net):** The script disables and re-enables the
  Wi-Fi adapter twice (apply + revert). If killed in that window, the
  adapter could be left disabled indefinitely. Added: (1) a startup
  scan that finds and auto-re-enables any disabled Wi-Fi adapter before
  doing anything else, assuming it's leftover from a prior interrupted
  run, and (2) an unconditional "force admin=enable" in the failure
  path, so any in-script failure re-enables the adapter before exiting.
  Also documented that answering "N" (not "Y") to cmd.exe's own
  "Terminate batch job?" Ctrl+C prompt lets the script reach its
  cleanup code instead of dying instantly.
- **v12 (cross-device portability):** Fixed the underlying reason a
  second machine failed differently than the first. Two changes:
  - **Preflight check.** The script now verifies PowerShell exists, the
    `Get-NetAdapter` cmdlet is available (needs Windows 8/Server 2012+),
    and the Wireless AutoConfig service (`WlanSvc`) is installed and
    running — *before* touching any network settings. Each failure mode
    gets a specific, actionable message instead of a confusing crash
    three steps later.
  - **Removed locale-dependent text parsing.** Adapter detection and
    the original-config snapshot used to scrape English-only labels out
    of `netsh wlan show interfaces` and `netsh interface ip show
    config` — things like "Name", "State", "connected", "IP Address",
    "Default Gateway", "DHCP enabled". Those labels (and values like
    "connected") are **localized** on non-English Windows installs, so
    the exact same script silently found nothing on a machine set to,
    say, French or Spanish display language — no error, just empty
    variables and a downstream failure that looked unrelated. Replaced
    all of it with PowerShell's `Get-NetAdapter` / `Get-NetIPConfiguration`
    / `Get-NetIPInterface` / `Get-DnsClientServerAddress`, whose property
    names and enum values (`Up`, `Enabled`, `Disabled`) are the same
    regardless of display language.

## Known remaining limitations across devices

The v12 fixes cover the most likely cause of "works on my machine, not
on this other one" — locale/language differences and missing
PowerShell modules. A few things aren't (and can't easily be) covered:

- **Windows 7 or Server 2008 R2 and older** aren't supported — they
  predate the PowerShell NetAdapter module this script now relies on.
  The preflight check will tell you clearly if this is the case.
- **Multiple Wi-Fi adapters.** If a machine has more than one physical
  Wi-Fi adapter, the script picks whichever one is `Up` (connected)
  first; if none are connected, it picks the first one found. It
  doesn't let you choose between several disconnected adapters.
- **Locked-down PowerShell execution policy or antivirus/EDR software**
  that blocks `powershell -Command` entirely (rare, but seen in some
  managed corporate environments) will still fail — the preflight
  check will surface this as "PowerShell was not found" or a cmdlet
  check failure rather than working around it.
- **Driver-level MAC override support.** Some Wi-Fi chipsets/drivers
  ignore the `NetworkAddress` registry override entirely. The script
  writes it and restarts the adapter either way; it doesn't verify the
  driver actually honored the new MAC.

## Disclaimer

This script makes low-level changes to your network adapter
configuration (MAC address override, IP/DHCP, DNS). It's intended for
personal use on hardware you own/control. Always confirm the revert
step completes successfully before assuming your original settings are
back in place — check the "RESTORED CONFIGURATION" summary printed at
the end of a run, or the debug log, if in doubt.
