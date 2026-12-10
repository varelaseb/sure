# Development and verification

## Environment and commands

Use the Ruby version in [`.ruby-version`](../../.ruby-version) and dependencies in
[`Gemfile`](../../Gemfile) / [`package.json`](../../package.json).
[CONTRIBUTING.md](../../CONTRIBUTING.md) describes local and devcontainer setup.
Start environment configuration from [`.env.local.example`](../../.env.local.example);
never commit secrets or local credentials.

These are command references, not permission to start servers, restart the app,
edit credentials or automatically migrate a database. Run setup/database operations
only when that environment work has been explicitly requested. In particular,
`bin/setup` prepares the database and restarts the app; it is not a read-only check.

| Task | Command |
| --- | --- |
| Initial setup | `cp .env.local.example .env.local` (only if the file does not exist), then `bin/setup` |
| Development processes | `bin/dev` (Rails, Sidekiq, Tailwind watcher) |
| Rails console | `bin/rails console` |
| Database preparation / migration | `bin/rails db:prepare` / `bin/rails db:migrate` |
| Database rollback / seed | `bin/rails db:rollback` / `bin/rails db:seed` |
| Full behavioral suite | `bin/rails test` |
| One file / test at a line | `bin/rails test test/models/account_test.rb` / `bin/rails test test/models/account_test.rb:42` |
| Reset test database and test | `bin/rails test:db` (database-changing task) |
| System tests | `DISABLE_PARALLELIZATION=true bin/rails test:system` |
| Ruby lint | `bin/rubocop` |
| Safe Ruby autocorrection | `bin/rubocop -a` (`-A` also enables unsafe corrections) |
| JavaScript/TypeScript lint / fix | `npm run lint` / `npm run lint:fix` |
| Biome formatting check / fix | `npm run format:check` / `npm run format` |
| Security analysis | `bin/brakeman --no-pager` |
| Ruby dependency audit | `bundle exec bundler-audit check --update` |

## Setting up a Linux box

These steps take a fresh clone on Ubuntu 24.04 (or another Debian-family box with
systemd) to Ruby, Node, PostgreSQL, Redis, and up-to-date development and test
databases. No step starts an app server. Run them in order from the clone's root.

1. System packages: Ruby's build dependencies, PostgreSQL and Redis (both start as
   services), libpq and libvips.

   ```sh
   sudo apt-get update
   sudo apt-get install -y build-essential git curl ca-certificates libssl-dev \
     libyaml-dev libreadline-dev zlib1g-dev libffi-dev libpq-dev libvips \
     postgresql redis-server
   ```

2. Node.js 24. Skip this when `node -v` already prints one.

   ```sh
   curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
   sudo apt-get install -y nodejs
   ```

3. Ruby at the version in [`.ruby-version`](../../.ruby-version), through rbenv.
   With rbenv already installed, run `git -C ~/.rbenv/plugins/ruby-build pull`
   and only the last command.

   ```sh
   git clone https://github.com/rbenv/rbenv.git ~/.rbenv
   git clone https://github.com/rbenv/ruby-build.git ~/.rbenv/plugins/ruby-build
   echo 'eval "$(~/.rbenv/bin/rbenv init - bash)"' >> ~/.bashrc
   eval "$(~/.rbenv/bin/rbenv init - bash)"
   rbenv install --skip-existing
   ```

4. A PostgreSQL superuser named after you, reached over the local socket with no
   password.

   ```sh
   sudo -u postgres createuser --superuser "$USER"
   ```

5. Room in PostgreSQL for the full suite, which runs one worker per CPU: each
   worker opens its own connections and holds many locks at once, so a many-CPU
   box exhausts the defaults' lock table and connections.

   ```sh
   sudo -u postgres psql -c 'ALTER SYSTEM SET max_locks_per_transaction = 256' \
     -c 'ALTER SYSTEM SET max_connections = 300'
   sudo systemctl restart postgresql
   ```

6. `DB_HOST`, pointing Rails at the local socket, in the box's environment, never
   an env file, so every worktree and shell gets it: the systemd user manager's
   environment, for services it starts (its `environment.d` file read at the
   manager's start, so also set in the running manager), and the top of `~/.bashrc`, above its
   interactive guard, for every shell (`~/.profile` sources `~/.bashrc`). dotenv
   never overrides a variable already set. Write no `.env.test`: the provider
   settings `.env.test.example` lists, even blank, change what the tests read.
   Open a new shell after.

   ```sh
   mkdir -p ~/.config/environment.d
   echo 'DB_HOST=/var/run/postgresql' > ~/.config/environment.d/50-sure-db-host.conf
   systemctl --user set-environment DB_HOST=/var/run/postgresql
   grep -q 'DB_HOST=' ~/.bashrc || sed -i '1i export DB_HOST=/var/run/postgresql' ~/.bashrc
   ```

7. `bin/setup`: gems, npm packages, design tokens, and the development and test
   databases.

Then run the full suite, `bin/rails test`, in a shell that sets no provider
setting Sure reads, such as `ANTHROPIC_BASE_URL`, which a coding agent's shell may
carry: `env -u ANTHROPIC_BASE_URL bin/rails test`.

### A fresh worktree on a set-up box

A new worktree of a box set up as above lacks the gitignored built stylesheet,
which controller tests render. From its root, with no `bin/setup`, which
restarts the app:

1. `bundle install`.
2. `bin/rails tailwindcss:build`. The design tokens it reads are committed, so
   it needs no npm packages; `npm install` only for Biome (pre-PR step 5).
3. A test database of its own when another worktree's suite may run meanwhile,
   any name such as `sure_<branch>_test`, then pass the same `POSTGRES_DB` to
   `bin/rails test`:

   ```sh
   POSTGRES_DB=sure_<branch>_test RAILS_ENV=test bin/rails db:test:prepare
   ```

Lookbook is mounted at `/design-system` outside production; see
[`config/routes.rb`](../../config/routes.rb). Letter Opener supports development
email previews. Use Docker/devcontainers where useful for consistent environments.

## Before opening a pull request

Run these checks locally before **every** PR. All required checks must pass before
PR creation; the full suite is also required to be green before pushing.

1. `bin/rails test` — the full Minitest suite is always required. On sure-dev, run
   it on the final candidate as `bin/box-deploy suite` from its worktree, so its
   merge deploys with no second run; see
   [box deploy](../hosting/box-deploy.md#a-lanes-final-candidate).
2. `DISABLE_PARALLELIZATION=true bin/rails test:system` — required when system tests
   are applicable to the change; keep system-test additions focused on critical flows.
3. `bin/rubocop -f github -a` — Ruby lint with safe autocorrection.
4. `bundle exec erb_lint ./app/**/*.erb -a` — ERB lint with autocorrection.
5. `npm run lint` — keep Biome clean. Use `npm run format:check` for formatting
   changes and `npm run format` when corrections are needed.
6. `bin/brakeman --no-pager` — security analysis for every PR.

Inspect autocorrections before committing; keep the diff focused. Record checks
and any failures accurately. Focused tests help during development but do not
replace the required full pre-PR suite.

The Ruby CI security job also runs `bundle exec bundler-audit check --update`.
Unlike Brakeman (application-code analysis), this checks locked gem versions
against ruby-advisory-db, refreshing the database on each run. Advisory matches
and database-update failures fail the job. Fix affected dependencies rather than
adding blanket ignores; a version match still needs application-specific triage.

CI has its own executable definition in [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)
and callers. Its unit and system jobs are separate; CI runs system tests even though
the local checklist makes them conditional on applicability. Local ERB lint is an
existing additional requirement. Passing local checks does not replace the
[contributor requirement](../../CONTRIBUTING.md#making-a-pull-request) for green
GitHub checks and an up-to-date branch before requesting review.

## System tests in a devcontainer

The [devcontainer configuration](../../.devcontainer/docker-compose.yml) includes
Selenium Chromium and sets `SELENIUM_REMOTE_URL`; no local Chrome is needed there.
Run `DISABLE_PARALLELIZATION=true bin/rails test:system`. The browser runs
headless, as in CI. To watch it, add `E2E_BROWSER=chrome` and open
`http://localhost:7900` or `http://localhost:4444` (development password: `secret`).
Keep such a run serial: headed sessions share the node's display, and one session's
window interrupts hovers in another.
