# Box deploy

How each merge into this fork's `main` reaches the Sure on sure-app
(50.116.46.9), at <https://sure.50-116-46-9.sslip.io>, once its full suite
passes on sure-dev. Behavior and acceptance:
[box deploy spec](../specs/box-deploy.spec.html). It extends the
[Docker self-hosting path](docker.md): `compose.box.yml` is layered over
`compose.example.yml`, and each image is built on sure-app from the
repository's own `Dockerfile`. No GitHub Actions takes part.

## Where to look

On sure-dev:

| What | Where |
| --- | --- |
| Commit serving, and the log's tail | `bin/box-deploy status` |
| Deploy log | `~/.local/share/sure-deploy/deploy.log`: per commit tried, `suite passed` or `SUITE FAILED`, then `DEPLOYED` or `FAILED` (or `NOT DEPLOYED YET` while sure-app is unreachable), a failed boot's last log lines below it |
| A commit's suite output | `~/.local/share/sure-deploy/suite-<commit>.log` |
| Watcher runs | `journalctl -u sure-box-deploy` |

On sure-app, `~/sure/build.log` holds image build and Compose output.

## How a deploy runs

`sure-box-deploy.timer` on sure-dev starts `sure-box-deploy.service` a minute
after each run ends. It runs `bin/box-deploy watch` from the tooling clone
`~/.local/share/sure-deploy/repo`: it fetches `origin/main` and releases its
newest commit alone, by that commit's outcome in
`~/.local/share/sure-deploy/outcome-<commit>`. The suite runs at most once per
commit. `SUITE FAILED`, `DEPLOYED` and `FAILED` are final: a commit that ends
in one is never tried again. Only a deploy whose SSH to sure-app fails (exit
255, before or during the deploy) is tried again, deploy alone, on each run,
logged once as `NOT DEPLOYED YET`. A local failure on sure-dev, such as
packing the tooling, is `FAILED`. A merge that lands meanwhile is taken up by
the next run. The tooling clone follows `main`
once `main` carries `compose.box.yml`.

A release:

1. Suite, on sure-dev: a clean checkout of the commit runs `bin/rails test`
   under the box lock, as the [development guide](../llm-guides/development.md)
   says, on its own test database `sure_deploy_test` (parallel workers add
   `_0`, `_1`, ...), so a developer's `bin/rails test` on `sure_test` can run
   meanwhile. A failure is logged as `SUITE FAILED` and nothing deploys.
2. Ship: the deploy tooling is copied to sure-app (`~/sure/tooling`) over SSH
   as `deploy`, with the key `~/.ssh/sure-app-deploy`.
3. Build, on sure-app: `sure-box:<commit>` from the commit's tree, sent as the
   build context, so sure-app keeps its own image cache.
4. Start the idle web slot, `web-a` on `127.0.0.1:3301` or `web-b` on
   `127.0.0.1:3302`; its entrypoint migrates the database. Wait up to 300 s for
   `/up`. On failure the slot goes, the commit is logged as `FAILED`, and the
   other slot keeps serving.
5. Switch: Caddy's upstream (`~/sure/caddy/upstream.caddy`) names the new slot
   and Caddy reloads, with no downtime; the switch counts once
   `https://<address>/up` answers through Caddy, else Caddy goes back. Then the
   worker moves to the new image and the old slot goes. The serving image and
   the one before it are kept.

`bin/box-deploy watch <ref> <repo>` releases a commit fetched from a local
clone through the same steps; `bin/box-deploy deploy <commit> [<repo>]` skips
the suite.

## State outside the repository

sure-app, under `~deploy/sure` (mode 0700), and nowhere else: `.env` (0600)
holds `SECRET_KEY_BASE`, the database password and the Active Record
encryption keys, made once on first deploy and kept so sessions and encrypted
data survive, and Sure's push keys (`WEB_PUSH_VAPID_PUBLIC_KEY`,
`WEB_PUSH_VAPID_PRIVATE_KEY`, see [push notifications](push-notifications.md)),
added by `app-init` on the first deploy that lacks them and kept so browsers'
push subscriptions keep working (`compose.box.yml` passes them to the web
slots and the worker, with `WEB_PUSH_VAPID_SUBJECT` set to
`https://<address>`); `owner-password` (0600) holds the owner's email and generated
password; `slots.env` records each slot's commit and the live slot. Data lives
in the Compose project `sure`'s volumes (`sure_postgres-data`,
`sure_app-storage`, `sure_redis-data`), certificates in `sure_caddy-data`.
Only Caddy publishes ports, 80 and 443.

sure-dev holds the deploy key and `~/.local/share/sure-deploy` (tooling clone,
log, suite output) and the suite's `sure_deploy_test` databases, no secret of
the app.

## Access

Sure on sure-app holds its owner's one account. `ONBOARDING_STATE=closed` in
`compose.box.yml` closes sign-up from first boot, invites included. The owner
was created with `bin/box-deploy owner <email>`, which refuses once any account
exists.

## Installing

sure-app needs Docker with Compose, a `deploy` user in group `docker` that
sure-dev's key reaches, and ports 80 and 443 open. sure-dev needs the
[development box](../llm-guides/development.md) setup, for the suite. On
sure-dev:

```sh
sudo cp config/box-deploy/sure-box-deploy.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now sure-box-deploy.timer
```

The first run clones the tooling; before `main` carries `compose.box.yml`,
check that clone out at a commit that does.
