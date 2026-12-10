# Box task relay

The box's task relay on sure-dev: it takes each financial task run the owner
starts with Do it in production Sure, sends Aside, on the owner's Mac, the
run's job through the box's browser-job route, and writes Aside's report back
to the run. Behavior and acceptance:
[financial tasks spec](../specs/financial-tasks.spec.html#boundary-relay).
It runs as the [box statement check](box-statements.md) does, from the deploy
watcher's tooling clone and state folder.

## How it runs

`sure-box-tasks.timer` starts `sure-box-tasks.service` 30 seconds after each
pass ends, so a run is taken within a minute of Do it. Each pass runs
`bin/box-tasks relay` from `~/.local/share/sure-deploy/repo`, which:

1. Writes back each report in from an earlier pass (below), and reports
   stopped any taken run whose job's process is gone with no end recorded,
   such as across a reboot, so its Do it comes back.
2. Reads `GET /api/v1/financial_tasks/runs/to_relay` at `SURE_TASKS_URL`
   (default <https://sure.50-116-46-9.sslip.io>) with the API key in
   `~/.local/share/sure-deploy/tasks-api-key`, passed to `curl` in a header
   file only `admin` reads. With no readable key, or a key Sure refuses (HTTP
   401 or 403), it messages the fleet operator once a day, as the statement
   check does.
3. Takes each run (`POST .../runs/<id>/take`), so Aside gets one job for it,
   writes its job (what every job asks: the
   [job table](../specs/financial-tasks.spec.html#job-table)), and starts
   `bin/box-tasks send <id>` in a process of its own, waiting on none. The
   service's `KillMode=process` keeps each one running after the pass ends.
   A take with no answer, which may have landed, keeps its folder and the
   next pass takes it again: on a conflict the earlier take landed with no
   job sent, so the run is written back stopped and its Do it comes back.
4. `send` pipes the job to
   `"${XDG_STATE_HOME:-$HOME/.local/state}/octo-lite/browser-job"`, which
   waits for the Mac up to its bound, 12 hours, then writes the run back
   (`POST .../runs/<id>/report`): done on the route's exit 0, stopped on
   exit 1, with the `sure-report` JSON block the job asks Aside to end with,
   or for a stopped run naming no need, Aside's `Not done:` line; unreachable
   on exit 75, the route's bound passed. A write Sure does not take is tried
   again each pass.

The relay is no agent: the job tells Aside to ask the owner on the Mac every
question, never its sender. A task that still ends on a `Question:` line is
written back stopped with that question as its need. Answering Aside's
question from the box is an open gap upstream,
[varelaseb/octo-lite#441](https://github.com/varelaseb/octo-lite/issues/441).

## Where to look

| What | Where |
| --- | --- |
| Runs taken, jobs sent, routes' exits, reports written back | `~/.local/share/sure-deploy/tasks.log` |
| Runs being taken, or taken and not yet written back | `~/.local/share/sure-deploy/task-runs/<run id>/`: `taken` once Sure answered the take (a folder without it is a take with no answer, taken again next pass), `run.json`, `job`, `pid`, and once Aside ended, `answer`, `route.err` and `exit` |
| Passes | `journalctl -u sure-box-tasks` |

## Installing

Needs the [deploy watcher](box-deploy.md#installing) installed, for its
tooling clone, `jq`, and the box's browser-job route set up for Aside
(octo-lite's `install-octo-lite --onboard`). The watcher installs
`config/box-deploy/sure-box-tasks.{service,timer}` and enables the timer
itself, as [it keeps the box's units current](box-deploy.md#installing).

The one step by hand is the API key, which needs write access, as it takes
runs and writes their reports:

1. The key, made on production only on the owner's go: signed in to Sure as
   the owner, Settings, API keys, create a key with read and write access.
   Copy it once shown.
2. On sure-dev, keep it outside the repository, readable only by `admin`:

   ```sh
   install -m 600 /dev/null ~/.local/share/sure-deploy/tasks-api-key
   ${EDITOR:-vi} ~/.local/share/sure-deploy/tasks-api-key   # paste the key alone
   ```

Run a pass at any time with `sudo systemctl start sure-box-tasks`.

## Uninstalling

First take the units out of `config/box-deploy` on `main`, else the next
watcher run installs them again. Then on sure-dev:

```sh
sudo systemctl disable --now sure-box-tasks.timer
sudo rm /etc/systemd/system/sure-box-tasks.{service,timer}
sudo systemctl daemon-reload
rm ~/.local/share/sure-deploy/tasks-{api-key,key-alerted} ~/.local/share/sure-deploy/tasks.{log,lock}
rm -r ~/.local/share/sure-deploy/task-runs
```

A run still in `task-runs` stays with Aside in Sure until written back, so
first let each job end and a pass write it back, or know which runs you leave.
Then revoke the key in Sure's Settings, API keys.
