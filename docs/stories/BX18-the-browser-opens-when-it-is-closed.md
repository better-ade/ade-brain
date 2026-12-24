# BX18: the browser opens when it is closed

Status: **Built, not Done** (owner, 2026-12-24: "if the browser is not open, let's make sure we can open it"). Waiting on
the reviewer gate.
Risk: **high** (the hub starts the person's signed-in browser).
Verification: `bash tests/run.sh`.
After: BX7.

## Today
In a folder on the person's own browser (BX7), a closed Chrome or Brave has no host, so every tool answers the share
line and the person has to open the browser by hand.

## The change (`bin/browser_mcp.py`)
When a call needs the host and the socket does not answer:
1. If the chosen browser is not running (no live `SingletonLock` in its default profile), start it:
   - macOS: `/usr/bin/open -a "Google Chrome"` or `-a "Brave Browser"`.
   - Linux: the first of `google-chrome`, `google-chrome-stable` (Chrome) or `brave-browser`, `brave-browser-stable`,
     `brave` (Brave) found on PATH at an absolute path.
2. Wait at most 10 seconds for the host's socket, then carry on as before (register, send, the usual answer: with
   nothing shared yet, the share line).

Never: an argument of any kind (no debugging flag, profile or switch); a launch on Linux with no `DISPLAY` or
`WAYLAND_DISPLAY`; a launch of a browser that is already running. The browser is started with the desktop's variables
only, not the agent session's (no keys, no `CHROME_*` that could pick another profile).

## Acceptance criteria (`tests/test_browser_mcp.sh`)
1. Closed browser: it is started once, with no arguments of ours, and the call goes on to the host's answer
   (`browser_opened_when_closed`).
2. No host within the wait: the share line, as before (`browser_opened_when_closed`).
3. Running browser with no host: nothing is started (`running_browser_not_reopened`).
4. A live host: nothing is started (`running_browser_not_reopened`).
5. The command per platform and browser; none on Linux with no screen, or with no browser on PATH; the environment
   passed on holds no key and no `CHROME_*` (`launch_commands`).
6. The server's tests never start a real browser: with `AGENT_PLATFORM_TEST=1` only `--test-launch <program>` is
   started (`launch_commands`).

## Limits
- The extension must connect when the browser starts. Its code (ade-browser-extension `b7af55f`,
  `extension/background.js`) calls `connectNative` when the service worker starts but has no
  `chrome.runtime.onStartup` listener, so Chrome is not told to start the worker at launch. It needs one (extension
  repo, not this story). Until checked live, a first call may answer the share line; opening the extension's button
  connects it.
- A browser that shows its profile picker loads no extension until a profile is picked.
- Flatpak and Snap browsers are not served (BX4).
