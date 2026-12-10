# Box deploy

How each merge into this fork's `main` reaches the Sure on sure-app
(50.116.46.9), at <https://sure.50-116-46-9.sslip.io>, once its full suite
passes on sure-dev. Behavior and acceptance:
[box deploy spec](../specs/box-deploy.spec.html). It extends the
[Docker self-hosting path](docker.md): `compose.box.yml` is layered over
`compose.example.yml`, and each image is built on sure-dev from the
repository's own `Dockerfile` and copied to sure-app, which builds nothing. No GitHub Actions takes part. The
[box statement check](box-statements.md) and [box task relay](box-tasks.md)
run beside it, from the same tooling clone.

## Where to look

On sure-dev:

| What | Where |
| --- | --- |
| Commit serving, and the log's tail | `bin/box-deploy status` |
| Deploy log | `~/.local/share/sure-deploy/deploy.log`: per commit tried, `suite passed`, or `SUITE FAILED` then `<commit> not deployed: its suite failed`, or `suite already passed on its files ... as <commit>` naming the commit whose run passed, then `built on sure-dev in <n>s` and `copied to sure-app in <n>s`, then `DEPLOYED` or `FAILED` (or `NOT DEPLOYED YET` while sure-app is unreachable), a failed boot's last log lines below it |
| A commit's suite output | `~/.local/share/sure-deploy/suite-<commit>.log` |
| A commit's image build output | `~/.local/share/sure-deploy/build-<commit>.log` |
| Suite passes, per tree | `~/.local/share/sure-deploy/pass-<tree>`: the commit whose run passed on that tree |
| Watcher runs | `journalctl -u sure-box-deploy` |

On sure-app, `~/sure/build.log` holds image load and Compose output.

## How a deploy runs

`sure-box-deploy.timer` on sure-dev starts `sure-box-deploy.service` a minute
after each run ends. It runs `bin/box-deploy watch` from the tooling clone
`~/.local/share/sure-deploy/repo`: it fetches `origin/main` and releases its
newest commit alone, by that commit's outcome in
`~/.local/share/sure-deploy/outcome-<commit>`. The suite runs at most once per
commit, and not at all for a commit whose tree, its files as committed, already
holds a recorded pass. `SUITE FAILED`, `DEPLOYED` and `FAILED` are final: a commit that ends
in one is never tried again. Only a deploy whose SSH to sure-app fails (exit
255, before or during the deploy) is tried again, deploy alone, on each run,
logged once as `NOT DEPLOYED YET`. A local failure on sure-dev, such as
packing the tooling or building the image, is `FAILED`. A merge that lands meanwhile is taken up by
the next run. The tooling clone follows `main`
once `main` carries `compose.box.yml`; once a run checks the clone out at the
commit, the rest of that run, units and release, runs the checked-out
`bin/box-deploy`, so one run never mixes two tooling versions.

A release:

1. Suite, on sure-dev: a clean checkout of the commit, set up as a
   [fresh worktree](../llm-guides/development.md#a-fresh-worktree-on-a-set-up-box)
   (its stylesheet built), runs `bin/rails test` under the box lock, on a
   test database of its own, `sure_deploy_test_p<pid>` after the run's
   process (parallel workers add `_0`, `_1`, ...), so other suite runs and a
   developer's `bin/rails test` on `sure_test` can run meanwhile. The run
   drops its databases when it ends, a failed or interrupted one's included,
   and those of any run that ended without dropping its own. A failure, or a
   run whose log has no Minitest summary or `0 runs`, is logged as
   `SUITE FAILED` (`zero tests ran` for the latter) and nothing deploys. A
   pass is recorded for the commit's tree (`git rev-parse <commit>^{tree}`)
   in `pass-<tree>`. A commit whose tree already holds a pass skips this
   step, logged as `suite already passed on its files`, naming the commit
   whose run passed; any other tree runs the suite.
2. Build, on sure-dev: `sure-box:<commit>` from the commit's tree
   (`git archive`) as the build context, under the box lock, so sure-dev keeps
   the build cache. Output goes to `build-<commit>.log`. A failure is `FAILED`
   and sure-app is not touched. After each build the cache is capped at 8 GB
   (`docker builder prune --max-used-space`), which keeps the warm gem and
   asset layers (about 3.5 GB after two builds) with room for a Gemfile change,
   and drops older ones before they fill the disk.
3. Copy: the deploy tooling goes to sure-app (`~/sure/tooling`) over SSH as
   `deploy`, with the key `~/.ssh/sure-app-deploy`; then `docker save` of the
   image streams over the same SSH into `docker load` there (`app-load`). No
   registry and no other credential take part. An SSH drop during the copy is
   `NOT DEPLOYED YET`; a failed load is `FAILED`, logged as sure-app's
   `app-load` failure even when it ended `docker save` early, and sure-dev
   drops that image. `app-init` drops any build cache on sure-app, which builds
   nothing.
4. Start the idle web slot, `web-a` on `127.0.0.1:3301` or `web-b` on
   `127.0.0.1:3302`; its entrypoint migrates the database. Wait up to 300 s for
   `/up`. On failure the slot goes, the commit is logged as `FAILED`, and the
   other slot keeps serving.
5. Switch: Caddy's upstream (`~/sure/caddy/upstream.caddy`) names the new slot
   and Caddy reloads, with no downtime; the switch counts once
   `https://<address>/up` answers through Caddy, else Caddy goes back. Then the
   worker moves to the new image and the old slot goes. The serving image and
   the one before it are kept, on sure-app and on sure-dev alike.

`bin/box-deploy watch <ref> <repo>` releases a commit fetched from a local
clone through the same steps; `bin/box-deploy deploy <commit> [<repo>]` skips
the suite.

## A lane's final candidate

`bin/box-deploy suite` is the one way the full suite runs on sure-dev for a
commit. Run from a lane's worktree with no arguments, it fetches that
checkout's `HEAD` into the tooling clone and runs step 1 on it; uncommitted
changes are not part of it. `bin/box-deploy suite <commit> [<repo>]` names
the commit, and the clone to fetch it from. Its pass is recorded for the
candidate's tree, and nothing else: it sets no commit's outcome, so a main
commit already deployed or failed stays so. So when the merge into `main`
holds the same files, as a merge of a branch already up to date with `main`
does, the merged commit deploys with no second run. If `main` moved on first,
the merged tree differs and its suite runs before the deploy.

A lane's run does not wait on a release: `deploy.lock` is held only by the
watcher's runs and `bin/box-deploy deploy`, a release's own suite included.
Every run takes `clone.lock` only around its git steps that write the tooling
clone (clone, fetch, checkout, worktree add and remove), so a merged commit's
suite, build, copy and switch go on beside lane runs, which hold it for
seconds. The box lock alone shares the CPUs between them. A suite's checkout,
`suite.<pid>` after the run's process, goes when the run ends; one a killed
run left goes at the next suite run's start.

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
log, suite and build output, per-commit outcomes, per-tree passes, `deploy.lock`
and `clone.lock`), each running suite's `sure_deploy_test_p<pid>` databases,
and in Docker the build cache and the serving and previous `sure-box` images, no secret of
the app.

## Access

Sure on sure-app holds its owner's one account. `ONBOARDING_STATE=closed` in
`compose.box.yml` closes sign-up from first boot, invites included. The owner
was created with `bin/box-deploy owner <email>`, which refuses once any account
exists.

## Installing

sure-app needs Docker with Compose, a `deploy` user in group `docker` that
sure-dev's key reaches, and ports 80 and 443 open. sure-dev needs the
[development box](../llm-guides/development.md) setup, for the suite, and
Docker with BuildKit, its `admin` user in group `docker`, for the image. On
sure-dev:

```sh
sudo cp config/box-deploy/sure-box-deploy.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now sure-box-deploy.timer
```

The first run clones the tooling; before `main` carries `compose.box.yml`,
check that clone out at a commit that does. Each run then keeps the box's
units current from that clone: when `sure-box-deploy.{service,timer}`, the
[box statement check](box-statements.md#installing)'s or the
[box task relay](box-tasks.md#installing)'s units differ from what is in
`/etc/systemd/system`, or the statement or task timer is not enabled, it copies
them there by `sudo -n` (the watcher runs as `admin`), reloads systemd and
enables those timers, logging `box units installed`. A change to the watcher's
own timer reschedules it, and one to its service applies from its next run;
the running one is not restarted. If `sudo -n` fails, the deploy log says
`BOX UNITS NOT INSTALLED` once per tooling commit; then install them by hand:

```sh
sudo cp config/box-deploy/sure-box-*.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now sure-box-deploy.timer sure-box-statements.timer sure-box-tasks.timer
```

A merge that changes a unit needs no step by hand.
