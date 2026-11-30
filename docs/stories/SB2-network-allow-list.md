# SB2: agents reach only the hosts they need

Status: **Draft (2026-11-29)**, for the owner's approval. Owner asked for it: "yes please" (the three security stories).
Risk: **high** (access, and where the owner's code can be sent).
Verification command: `bash tests/run.sh`. Builds after SB1 (it uses the same sandbox).

## The problem
An agent can reach any host. A prompt injection can send the hub's code or a file to a host of its choosing, with
`curl`, a package script or a web fetch.

## Goal
A sandboxed focus agent reaches only an allow-list: the model provider, GitHub, the package registries the project
uses, and the hosts of the connectors the owner signed in to. Anything else is refused, and the agent says which host.

## Design (the architect confirms the mechanism live before the build)
- The allow-list is built by `bin/work` from: the provider row (its endpoint), the project's package managers
  (npm, PyPI, RubyGems, crates, Go proxy, as detected), GitHub, and the connector recipes' `hosts`.
- The owner adds hosts with `HUB_NET_ALLOW` in the committed hub.conf (policy key). `HUB_NET_ALLOW=*` turns the limit
  off; `bin/doctor` says when it is off.
- A refused host is one line in the session, naming the host and the hub.conf key that allows it.

## Acceptance criteria (tests/test_net_allow.sh)
1. `net_list_built`: the allow-list holds the provider endpoint, GitHub and the detected registries, and nothing else.
2. `net_connector_hosts`: a signed-in connector's recipe hosts are added; an unsigned one's are not.
3. `net_owner_adds`: `HUB_NET_ALLOW` from the committed hub.conf adds hosts; from the environment it is ignored.
4. `net_off_named`: `HUB_NET_ALLOW=*` turns it off and `bin/doctor` says so.
5. `net_refused_line`: a refused host gives one line naming the host and the key.

## Out of scope
The main session; the ADE Computer's own firewall; DNS-level blocking.
