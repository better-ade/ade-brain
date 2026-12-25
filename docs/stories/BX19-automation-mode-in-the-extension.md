# BX19: automation mode in the extension

Status: **Approved** (owner, 2026-12-24, "yes please": stories and a local build; no push, PR or store upload).
Risk: **high** (an agent acts in the person's signed-in browser with no prompt per act).
Verification: `tests/run.sh` in better-ade/ade-browser-extension.
After: BX17.
Replaces: BX13 and BX14 (draft PR ade-brain#185). There the person shares each tab and the agent is asked about each
act; here, in a folder the person switched on, the agent opens and switches its own tabs. Outside the mode a folder
keeps one shared tab. Closing #185 is the owner's call.

## The change
One switch per folder in the popup, "Automation mode", off by default. BX20 is the hub's side.

## What the person gives up while it is on
No prompt per act, on any site, with their sign-ins. A page's text can try to steer the agent, and nothing asks before a
click that sends, buys or deletes. Stop is the control.

## Acceptance criteria (`extension/test/automation.test.mjs`)
1. **automation_off_by_default**: no folder has it on until switched on; with it off, every `auto_` command is refused.
2. **automation_only_from_popup**: only the extension's own popup switches it on or off; a host message, a page or another
   extension can't.
3. **automation_per_folder**: on for one folder of one hub, off for every other.
4. **automation_any_site**: while on, any http or https site is allowed and the gate adds no rule; other schemes are not.
5. **automation_no_idle_stop**: idle and a locked screen don't end the share; without the switch they still do.
6. **automation_tabs**: the agent lists, opens, switches to and closes its own tabs (the shared one and those it opened),
   never another tab of the person's, and not the last one.
7. **automation_stop**: the person's Stop, the debugging bar's Cancel, or switching it off ends the share at once, pending
   commands are answered, and the switch is off; the agent's session ending keeps the switch.
8. **automation_no_passwords**: no password or secret field is typed into, by text or by single keys.
9. **automation_popup**: the popup shows the switch and, while on, says plainly what the agent can do.
10. **connects_at_browser_start** (for BX18): a `chrome.runtime.onStartup` listener is registered.

## Not in this story
- A share with no click (BX16, Draft): after a browser restart or a new session the person still presses Share once.
- Tabs a page opens itself (a new-tab link) are still closed; the agent opens the address itself.

## Verification record
None yet.
