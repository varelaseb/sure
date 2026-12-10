# Box statement check

The box's daily statement check on sure-dev: it reads production Sure's
statements to upload and messages the fleet operator of each. Behavior and
acceptance: [monthly statements spec](../specs/monthly-statements.spec.html#routine).
It runs as the [deploy watcher](box-deploy.md) does, from the same tooling
clone and state folder.

## How it runs

`sure-box-statements.timer` starts `sure-box-statements.service` daily at
14:00 UTC (a missed run starts at boot). It runs `bin/box-statements check`
from `~/.local/share/sure-deploy/repo`, which:

1. Reads `GET /api/v1/account_statements/to_upload` at
   `SURE_STATEMENTS_URL` (default <https://sure.50-116-46-9.sslip.io>) with
   the API key in `~/.local/share/sure-deploy/statements-api-key`. A failed
   read is logged and sends nothing; the next day reads again.
2. For each statement listed, sends the operator one message naming the
   account and month as ready to upload, by `herdr-say` to the `pane` in
   `"$(octo-lite-state)/operator.toml"`, read each run: on the day it first
   shows, then every 7 days while it stays. Exit 69 from `herdr-say` counts as
   sent; another failure is sent again, 3 sends in all, then tried again the
   next day.

## Where to look

| What | Where |
| --- | --- |
| Reminders sent and failed reads | `~/.local/share/sure-deploy/statements.log` |
| Day each listed statement was last reminded | `~/.local/share/sure-deploy/statements-reminded`: `<account id> <month> <day>`; a statement gone from the list drops out |
| Check runs | `journalctl -u sure-box-statements` |

## Installing

Needs the [deploy watcher](box-deploy.md#installing) installed, for its
tooling clone, and `jq`.

1. The API key, made on production only on the owner's go: signed in to Sure
   as the owner, Settings, API keys, create a key with read access. Copy it
   once shown.
2. On sure-dev, keep it outside the repository, readable only by `admin`:

   ```sh
   install -m 600 /dev/null ~/.local/share/sure-deploy/statements-api-key
   ${EDITOR:-vi} ~/.local/share/sure-deploy/statements-api-key   # paste the key alone
   ```

3. Start the timer:

   ```sh
   sudo cp config/box-deploy/sure-box-statements.{service,timer} /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now sure-box-statements.timer
   ```

Check it once at any time with `sudo systemctl start sure-box-statements`.

## Uninstalling

```sh
sudo systemctl disable --now sure-box-statements.timer
sudo rm /etc/systemd/system/sure-box-statements.{service,timer}
sudo systemctl daemon-reload
rm ~/.local/share/sure-deploy/statements-{api-key,reminded} ~/.local/share/sure-deploy/statements.log
```

Then revoke the key in Sure's Settings, API keys.
