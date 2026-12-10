# Box statement check

The box's daily check on sure-dev: it reads production Sure's statements to
upload and bills coming due, and messages the fleet operator of each statement
and of each bill to pay by hand that no task run was started for. Behavior and
acceptance: [monthly statements spec](../specs/monthly-statements.spec.html#routine)
and [financial tasks spec](../specs/financial-tasks.spec.html#boundary-remind).
It runs as the [deploy watcher](box-deploy.md) does, from the same tooling
clone and state folder.

## How it runs

`sure-box-statements.timer` starts `sure-box-statements.service` daily at
14:00 UTC (a missed run starts at boot). It runs `bin/box-statements check`
from `~/.local/share/sure-deploy/repo`, which:

1. Reads `GET /api/v1/account_statements/to_upload` at
   `SURE_STATEMENTS_URL` (default <https://sure.50-116-46-9.sslip.io>) with
   the API key in `~/.local/share/sure-deploy/statements-api-key`, passed to
   `curl` in a header file only `admin` reads, never in its arguments. With no
   readable key, or a key Sure refuses (HTTP 401 or 403), it messages the
   operator once a day that the check has no working API key and what to do,
   naming this page. Another failed read is logged and sends nothing; the
   next day reads again.
2. For each statement listed, sends the operator one message naming the
   account and month as ready to upload, by `herdr-say` to the `pane` in
   `"$(octo-lite-state)/operator.toml"`, read each run (a missing file is
   logged and the reminder is tried again the next day): on the day it first
   shows, then every 7 days while it stays. Exit 69 from `herdr-say` counts as
   sent; another failure is sent again, 3 sends in all, then tried again the
   next day.
3. Reads `GET /api/v1/financial_tasks/coming_due` with the same key, and for
   each bill listed with no run started whose due date is at most 3 days
   away, or past, sends the operator one message naming the bill, its amount,
   and its due date, once per bill occurrence, sent as in step 2. A failed read
   of either list leaves the other's reminders to go.

## Where to look

| What | Where |
| --- | --- |
| Reminders sent and failed reads | `~/.local/share/sure-deploy/statements.log` |
| Day each listed statement was last reminded | `~/.local/share/sure-deploy/statements-reminded`: `<account id> <month> <day>`; a statement gone from the list drops out |
| Bills reminded | `~/.local/share/sure-deploy/bills-reminded`: `<occurrence id> <due date>`; a bill gone from the list, paid, drops out |
| Check runs | `journalctl -u sure-box-statements` |

## Installing

Needs the [deploy watcher](box-deploy.md#installing) installed, for its
tooling clone, and `jq`. The watcher installs the timer itself: each run
copies `config/box-deploy/sure-box-statements.{service,timer}` from its
clone to `/etc/systemd/system` by `sudo -n` when they differ from what is
there or the timer is not enabled, then enables the timer, logging
`statement check units installed` in the deploy log; a merge that changes
them is installed the same way. If `sudo -n` fails, the deploy log says
`STATEMENT CHECK NOT INSTALLED` once per tooling commit; then install them
by hand as [the watcher](box-deploy.md#installing) is.

The one step by hand is the API key. Until it is in place, the check
messages the operator once a day that it has none.

1. The key, made on production only on the owner's go: signed in to Sure
   as the owner, Settings, API keys, create a key with read access. Bills
   coming due are read only with a family admin's key, as the owner's is. Copy it
   once shown.
2. On sure-dev, keep it outside the repository, readable only by `admin`:

   ```sh
   install -m 600 /dev/null ~/.local/share/sure-deploy/statements-api-key
   ${EDITOR:-vi} ~/.local/share/sure-deploy/statements-api-key   # paste the key alone
   ```

Check it once at any time with `sudo systemctl start sure-box-statements`.

## Uninstalling

First take the units out of `config/box-deploy` on `main`, else the next
watcher run installs them again. Then on sure-dev:

```sh
sudo systemctl disable --now sure-box-statements.timer
sudo rm /etc/systemd/system/sure-box-statements.{service,timer}
sudo systemctl daemon-reload
rm ~/.local/share/sure-deploy/statements-{api-key,reminded,key-alerted} ~/.local/share/sure-deploy/{bills-reminded,statements.log}
```

Then revoke the key in Sure's Settings, API keys.
