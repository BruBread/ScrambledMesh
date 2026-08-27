# ScrambledMesh

A Windows batch script that temporarily randomizes your Wi-Fi adapter's
MAC address and IP address, then cleanly reverts everything back to
your original configuration when you're done.

## What it does

1. Auto-detects your currently connected Wi-Fi adapter.
2. Snapshots your original MAC override (if any), IP, subnet mask,
   gateway, DHCP status, and DNS servers — so it can restore them exactly.
3. Generates a random, valid, locally-administered MAC address.
4. Generates a random IP address on your current subnet, checking it's
   not already in use before assigning it.
5. Applies both, restarts the adapter, and shows you the new "active"
   configuration.
6. Waits for a keypress.
7. On keypress, reverts the MAC, IP, DNS, and DHCP settings back to
   exactly what they were before, restarts the adapter again, and exits.

## Requirements

- Windows with a Wi-Fi adapter, currently connected to a network.
- Administrator privileges (the script elevates itself via UAC — you
  don't need to right-click it).
- `wmic` available (removed by default on some newer Windows 11 builds,
  23H2+). If missing, adapter-GUID lookup will fail with a clear error.

## Usage

Just double-click `ScrambledMesh.bat`. It elevates itself and prompts
for UAC confirmation automatically.

**Do not** right-click → "Run as Administrator" manually — that bypasses
the script's own working-directory fix and can cause its log file to be
written to `C:\Windows\System32` instead of next to the script.

Optional arguments for custom DNS servers:
```
ScrambledMesh.bat [DNS1] [DNS2]
```
Defaults to `8.8.8.8` and `1.1.1.1` if not specified.

## Ending a session

Press any key at the "Press any key to REVERT" prompt to restore your
original configuration and exit.

**Known limitation:** batch scripts can't reliably detect the console
window being closed via the X button, and can't reliably catch Ctrl+C
either (cmd.exe intercepts it with its own "Terminate batch job (Y/N)?"
prompt — answering Y kills the process before revert code runs). Revert
only fires reliably on a normal keypress at the prompt above.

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
  explicit working directory — fixes the debug log silently landing in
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

## Disclaimer

This script makes low-level changes to your network adapter
configuration (MAC address override, static IP, DNS). It's intended for
personal use on hardware you own/control. Always confirm the revert
step completes successfully before assuming your original settings are
back in place — check the "RESTORED CONFIGURATION" summary printed at
the end of a run, or the debug log, if in doubt.
