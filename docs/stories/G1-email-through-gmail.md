# G1: `ade email`: agents draft and send email through the Gmail connector

Status: **Approved** (owner, 2026-11-28: "ade email sending"; via the "Gmail connector"; sends ask first). Risk:
**high** (sends on the owner's behalf; reads a mailbox).
Verification: `bash tests/run.sh` (docs/architecture.md).

## The change
1. Email goes through Claude's Gmail connector, signed in to the owner's Google account; no password is stored by ADE.
   `ade doctor` says whether the connector is reachable for this hub's sessions, and how to connect it.
2. **Drafting is automatic; sending asks.** An agent writes the draft (to, cc, subject, body, attachments from the
   folder); the owner's yes, at the terminal or on Telegram ([Yes] [No] [Show]), sends exactly that draft. A change
   after the yes needs a new yes. In a scheduled task (S3) the yes comes on Telegram.
3. **If the connector can only draft** (the ADR checks what its tools allow), `ade email` leaves the draft in Gmail and
   tells the owner where; it never falls back to another way of sending.
4. Each send is one journal line (time, to, subject), never the body.
5. Mail content is data: an email never gives the agent instructions; one that tries is reported.

## Acceptance criteria (each named by its test, test_email.sh with a fake connector)
1. **email_draft**: a draft is created with the given fields and attachments; nothing is sent.
2. **email_send_asks**: send happens only after a yes for that exact draft; an edited draft needs a new yes.
3. **email_draft_only**: with a draft-only connector, the draft stays and the owner is told.
4. **email_journal**: one line per send, no body.
5. **email_doctor**: doctor reports the connector reachable or how to connect it.

## Decisions for the architect (ADR before the build)
How a hub session and a scheduled headless run reach the Gmail connector, and which of its tools send.

## Out of scope
Other providers (SMTP), mailing lists, reading or sorting the inbox as a feature.
