# Box deploy

How each merge into this fork's `main` reaches the Sure running on its box, at
<https://sure.170-187-144-179.sslip.io>. Behavior and acceptance:
[box deploy spec](../specs/box-deploy.spec.html). It extends the
[Docker self-hosting path](docker.md): `compose.box.yml` is layered over
`compose.example.yml`, and each image is built from the repository's own
`Dockerfile`. No GitHub Actions takes part.

## Where to look

| What | Where |
| --- | --- |
| Commit serving, and the log's tail | `bin/box-deploy status` on the box |
| Deploy log | `~/.local/share/sure-box/deploy.log`; one `DEPLOYED` or `FAILED` line per commit tried, a failed boot's last log lines below it |
| Build and compose output | `~/.local/share/sure-box/build.log` |
| Watcher runs | `journalctl -u sure-box-deploy` |

## How a deploy runs

`sure-box-deploy.timer` starts `sure-box-deploy.service` a minute after each
run ends. The service runs `bin/box-deploy watch` from the tooling clone
`~/.local/share/sure-box/repo`: it fetches `origin/main` and, when its newest
commit has not been tried, deploys that commit alone. A merge that lands while
a deploy runs is picked up by the next run. The tooling clone follows `main`
once `main` carries `bin/box-deploy`.

`bin/box-deploy deploy <commit>`:

1. Builds `sure-box:<commit>` from that commit's tree (`git archive`).
2. Starts it in the idle web slot, `web-a` on `127.0.0.1:3301` or `web-b` on
   `127.0.0.1:3302`; its entrypoint migrates the database.
3. Waits up to 300 s for `/up`. On failure it removes that slot and logs the
   commit as `FAILED`; the other slot keeps serving.
4. On success it points the HTTPS front at the new slot
   (`proof-site sure=` then `proof-site sure=127.0.0.1:<port>`, since the front
   never repoints a held name: one front reload of downtime), moves the worker to the new image and
   removes the old slot. The serving image and the one before it are kept.

`bin/box-deploy deploy <commit> <repo-path>` deploys a commit fetched from a
local clone, through the same steps.

## State outside the repository

All under `~/.local/share/sure-box` (mode 0700): `.env` holds
`SECRET_KEY_BASE`, the database password and the Active Record encryption
keys, generated once by `bin/box-deploy init` (mode 0600) and kept across
deploys so sessions and encrypted data survive; `slots.env` records each slot's
commit and the live slot; `owner-password` (0600) holds the owner account's
email and generated password. Data lives in the Compose project `sure`'s
volumes (`sure_postgres-data`, `sure_app-storage`, `sure_redis-data`).

## Access

The box's Sure holds its owner's one account. `ONBOARDING_STATE=closed` in
`compose.box.yml` closes sign-up, invites included; the owner was created with
`bin/box-deploy owner <email>`, which refuses once any account exists.

## Installing on a box

Needs Docker with Compose and Buildx, and the box's HTTPS front
(`proof-site`).

```sh
bin/box-deploy init
sudo cp config/box-deploy/sure-box-deploy.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now sure-box-deploy.timer
```

Before `main` carries `bin/box-deploy`, check the tooling clone out at a commit
that does.
