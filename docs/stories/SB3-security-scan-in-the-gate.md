# SB3: a security scan in the verification command

Status: **Draft (2026-11-29)**, for the owner's approval. Owner asked for it: "yes please" (the three security stories).
Risk: **medium** (it adds a check; it changes no access). Verification command: `bash tests/run.sh`.

## The problem
A security flaw in agent-written code is caught only if a reviewer notices it. Agents do not flag their own flaws.

## Goal
The hub's own gate, and each project `bin/new` brings in, runs a static scan as part of its verification command. A
finding fails the gate like a failing test.

## Design
- The hub: `tests/run.sh` runs shellcheck on `bin/` (errors only at first) and gitleaks on the working tree.
- Projects: `bin/new` and `bin/adopt` suggest a scan line for the project's language (shellcheck, semgrep's
  default rules) in its verification command, for the owner to accept; they never change a project's verification
  command without the owner's yes (the rules: changing it needs the owner's approval).
- A known false positive is waived in the repo, with the reason, never by turning the scan off.
- `bin/doctor` names a missing scanner.

## Acceptance criteria (tests/test_scan.sh)
1. `scan_in_hub_gate`: `tests/run.sh` runs the scan; a planted flaw in a fixture fails it.
2. `scan_waiver_needs_reason`: a waiver without a reason fails.
3. `scan_suggested_not_forced`: `bin/new` suggests the scan line and leaves the verification command unchanged
   without the owner's yes.
4. `scan_doctor_names_missing`: a missing scanner is one doctor line.

## Out of scope
Dynamic testing; dependency audits (a later story); changing any existing project's verification command.
