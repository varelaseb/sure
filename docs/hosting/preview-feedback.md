# Preview surveys and event capture

Preview features let users try changes before general release. Surveys collect
what worked and what needs improvement; usage events show whether users saw or
interacted with the feature. Enable previews in Settings → Preferences → Preview
features. Each feature owns its access checks, feedback UI, questions, and events.

No preview offers a survey or captures preview events now. The shared routing
and per-feature survey registry below are kept for the next one, which brings
its own browser client and event allowlist.

## Deployment and survey routing

| Deployment | Feedback destination | Configuration |
| --- | --- | --- |
| Sure app | Its existing `[app] sure-app` PostHog project | Existing `POSTHOG_KEY` / `POSTHOG_HOST`, plus the feature's survey ID |
| Demo | Its existing `[app] sure-demo` PostHog project | Existing `POSTHOG_KEY` / `POSTHOG_HOST`, plus the feature's survey ID |
| Production self-hosted | Shared `[app] self-hosted` project | Bundled public project token and feature survey ID; no operator setup |

Managed deployments must use a survey belonging to their own project, named by
the feature's own survey variable. Self-hosted feedback stays separate
from any analytics project configured by the operator. Operators can disable the
shared connection with `POSTHOG_FEEDBACK_ENABLED=false`; this does not reroute
feedback to another project. Shared collection is disabled outside production by default.

### Local testing

To test without changing Rails to production mode, temporarily set
`POSTHOG_DEVELOPMENT_ENABLED=true` in `.env.local` and restart your development
process. Remove the override and restart when finished. This opt-in only applies
to development; automated test environments remain disabled.

With `SELF_HOSTED=true`, enable Preview features and use a preview's feedback
control to test the bundled API survey. `POSTHOG_FEEDBACK_ENABLED=false` still
opts out. Standard pop-up surveys require `POSTHOG_KEY` / `POSTHOG_HOST` for their
project; managed feedback also requires the feature's survey ID.
The override uses the configured live projects, so submitted responses are real.

The public project token routes requests to PostHog; it is not a private API key
and grants no access to collected data or administration. Never distribute a
personal or project-secret API key. Rotating bundled configuration requires a
release and installation upgrades; older versions retain the old token. See the
[development guide](../llm-guides/feedback-surveys.md) for configuration and rotation.

## Survey behavior

Use a PostHog **API survey** with Sure's own accessible dialog. The application
controls when the survey is offered and validates the configured survey and its
question IDs. Answers use question UUIDs rather than positional indexes. Changing
question types or accepted choices requires a corresponding client update.

Each feature defines its own question contract. Users can submit feedback more
than once.

PostHog's [custom survey integration](https://posthog.com/docs/surveys/implementing-custom-surveys)
uses `survey shown`, `survey sent`, and `survey dismissed`, with `$survey_id` and
`$survey_response_<question UUID>` properties. Written feedback is sent only on
explicit submission. Missing configuration, unavailable surveys, blocked SDKs,
and capture opt-outs must leave the feature usable without claiming a successful
submission. SDK acceptance is not confirmation of eventual server ingestion.

## Event capture

For each preview, document the event names, allowed properties, exact trigger,
and repeat-counting rules. Keep exposure separate from feedback and interaction.
Give each implementation a version so results from changed behavior can be
compared. Add events only with their capture code, allowlist, and offline tests;
registering a survey does not automatically instrument the feature.

## Daily web preview adoption

`web_ui_served_daily` records whether Rails served an authenticated user a
successful full HTML UI response with `preview_features_enabled` true or false. It
does not claim that the browser displayed the response or that someone was
actively using it. Normal web visits and installed PWAs use the same UI route;
API/JSON requests, AJAX/Turbo-frame requests, non-GET requests, redirects/errors,
and prefetch/prerender requests are excluded. No browser script, storage marker, mobile API, or
background-job hook is added.

The server event uses the bundled shared feedback project, the same destination
as self-hosted preview feedback, in both managed and self-hosted deployments.
It does not require `POSTHOG_KEY` / `POSTHOG_HOST` or duplicate the event to an
installation's normal analytics project. `POSTHOG_FEEDBACK_ENABLED=false`
disables it. Collection requires production or the existing explicit development
opt-in (`POSTHOG_DEVELOPMENT_ENABLED=true`); automated tests remain disabled.
Browser SDK opt-outs stored in localStorage and ad blockers cannot suppress this
server-side event; Rails cannot read that browser-only state.

A preview's browser capture routes as its feedback does: managed events use the
configured normal analytics project, while self-hosted events use the shared
feedback project. Browser and server events have different identities
and opt-out behavior. The shared destination and GeoIP support aggregate location
cohorts, not matching people or sessions between the two event streams.

An atomic cache claim limits capture to one attempt per authenticated user per
calendar day in the family's configured timezone (or the app timezone when
unset/invalid), across browsers and sign-ins. The
first claimed response supplies that day's preview state and IP; later preference
or network changes do not add another event that day. A shared Redis cache provides this
deduplication across web workers; other cache stores can race or limit counting
only within one process. Null-cache configurations skip capture; cache
clearing/eviction can permit repeats, and cache/SDK failures can omit a day.
SDK queue acceptance does not guarantee delivery. A qualifying full UI response
can still be requested by a background tab or automation; browser-cached opens
that never reach Rails cannot count.

The event includes the Boolean preview state, `sure_version`, and the visitor IP
that Rails resolves through `request.remote_ip`, sent as `$ip`. GeoIP enrichment
is explicitly allowed with `$geoip_disable: false`, subject to the destination
project's settings. Correct visitor geography depends on the deployment's proxy
headers and Rails trusted-proxy configuration; a proxy, VPN, or shared network
can affect the result. The event uses Rails' resolved address, not an unparsed
forwarding header. This change does not modify proxy trust settings.

The required distinct identifier is an application-keyed digest of the user and
date: it is stable only for that user/day and contains no raw user ID. Person
profiles remain disabled. However, an IP address can identify or correlate people,
so the event is not anonymous. No names, emails, financial values, or URLs are
added. Tests use synthetic addresses and an offline client and never submit live
events.

## Privacy and extending the implementation

Usage properties must exclude amounts, account/category names or IDs, date
ranges, server URLs, and graph payloads. Ask users to omit private financial
details from voluntary text. The feature and feedback form are excluded from
autocapture and session recording.

Managed preview events keep the existing SDK metadata. A self-hosted browser
client disables automatic tracking, pageviews, session recording, and person
profiles; it strips incidental URL, referrer, and device metadata. Opting out of
either browser client suppresses preview capture. GeoIP enrichment is enabled using the browser
connection's IP address, allowing PostHog to add approximate location properties
to these events without creating person profiles. The destination project must also allow GeoIP enrichment.

Use `feedback_config(:feature_name)` and the per-feature survey registry for the
next preview. Follow [Adding feature feedback surveys](../llm-guides/feedback-surveys.md)
for implementation and tests. Reuse project routing, while giving the new feature
its own questions and explicit event contract. Its browser client must keep the
routing, privacy, and opt-out behavior above.

## Daily installation activity

`Usage` captures all daily events through the same shared feedback
client, environment/opt-out gates, pseudonym generation and error handling. The
web controller concern only selects qualifying responses and supplies user,
family-local date and resolved IP; assistant/MCP hooks and Sidekiq middleware supply
their event names. User-scoped web claims remain in Rails cache; installation
claims use Sidekiq Redis.

`ai_assistant_served_daily` records an attempted LLM chat request through the
built-in assistant or the external assistant client. Web and mobile/API chat
entry points share these paths. Viewing a chat page, enqueueing a response, and
non-chat AI features do not trigger it. Tool-call rounds and provider retries
share the same daily claim. A failed LLM request still counts as an attempt.
Externally initiated MCP clients that do not call Sure's chat backend are not
observable through this event.

`job_served_daily` records entry into Sidekiq server job execution, including
Active Job wrappers, scheduled jobs and retries. It does not count enqueueing or
web requests; failing jobs still count. Capture uses the feedback SDK directly,
not another Sidekiq job, so it cannot create a telemetry-job loop.

`mcp_call_served_daily` records an authenticated `tools/call` execution attempt
through Sure's MCP endpoint, using either OAuth or the environment token. The
tool must exist and be available to the authenticated user; a tool failure still
counts. Initialization, tool listing, notifications, malformed JSON/JSON-RPC,
rejected authentication, invalid sessions/protocol versions and unknown or unavailable
tools do not count. Tool names, arguments and results are not sent. The built-in
assistant's internal tool calls do not trigger this event.

`api_served_daily` records a successful (HTTP 2xx) authenticated REST API v1
response, with one independent daily claim per installation and client category.
Both OAuth and API-key authentication qualify. Public login/version responses,
rejected authentication, rate limits, other non-2xx responses, and MCP traffic do
not count. The optional `X-Sure-Client` header selects one of these fixed values:

- `sure_cli`
- `flutter_android`
- `flutter_ios`
- `swift_mobile`
- `other`
- `unknown`

Values are trimmed and case-normalized. Missing/blank headers become `unknown`;
unrecognized values become `other`. Only the normalized category is sent as the
`client` property or included in Redis keys, never the raw header. Identification
is self-reported and is not an authentication or authorization mechanism.
Flutter supplies its platform category through its shared header builders;
CLI/Swift and third-party clients must send their corresponding header. Older
clients without it remain `unknown`. Updating the server alone cannot identify
those older clients. Flutter web/desktop use `other`.

Every category shares the same persistent installation pseudonym. Deduplicate
across categories when counting total active API installations. These events
measure daily client adoption, not request volume, users or devices. No additional
scheduled aggregation or heartbeat is introduced. API events include no IP,
user/account ID, API key, endpoint, payload, user agent or client version.

Each event has an independent atomic Redis claim per installation per UTC
calendar day. Unlike the existing per-user, family-local web event, these events
have no user or family context. The installation pseudonym now persists across days and upgrades. On first
qualifying capture, Sure atomically inserts a random UUID under
`sure_installation_id` in PostgreSQL's `ar_internal_metadata`; the event uses a
domain-separated SHA-256 digest of that UUID. Rails' `environment` and
`schema_sha1` entries are untouched. No migration or extra table is required.
The identity does not depend on the Rails deployment secret or Redis. Processes
sharing the database share the identity; they must also share Sidekiq Redis
(including Sentinel) for daily deduplication. Redis claims include the event,
stable pseudonym and UTC date and expire after two days. Redis loss can permit
another capture that day but does not change the installation identity.

This enables cross-day installation retention analysis, not identification of
people. Existing rotating identities cannot be linked to the new identity.
Absence of events does not prove abandonment: an installation may be offline,
opted out or experiencing telemetry failures. This change adds no heartbeat or
request counters and leaves the per-user web event's rotating identity unchanged.

Full database backups/restores retain the identity. A new database or a
schema-only rebuild creates a new identity; metadata rows are database data, not
part of the Rails schema dump. When cloning into a separately operated install,
stop its web/workers and regenerate only this entry on the clone:

```sh
bin/rails runner 'ActiveRecord::Base.connection_pool.internal_metadata["sure_installation_id"] = SecureRandom.uuid'
```

Do not regenerate it for ordinary upgrades or disaster recovery. Opting out
retains the local identity but prevents capture; opting back in resumes it.
If internal metadata is disabled/unavailable or PostgreSQL is read-only on first
use, capture is skipped rather than falling back to a transient identity.

These events reuse the bundled feedback destination, production/development
opt-in rules and `POSTHOG_FEEDBACK_ENABLED` opt-out above. Tests are disabled
unless a test explicitly replaces the collector and environment gates. Browser
opt-outs cannot control server capture. Event properties are Sure's
version, disabled person-profile processing and disabled GeoIP (plus the bounded
`client` category for API events): no prompt,
response, user/account ID, IP, tool name, tool arguments/results, job class, queue
or job arguments are sent.

The guarantee is best-effort at-most-one capture attempt while a Redis claim is
retained, not distributed exactly-once delivery. A Redis failure skips capture
without blocking chat/job execution; a collector failure or process exit after
claiming can omit the day's event. Claims are not released or retried on delivery
failure. SDK acceptance and retries do not guarantee collector delivery or
collector-side deduplication. A quiet installation without qualifying activity
emits nothing.

Run the shared-store concurrency regression against disposable Redis with
`DAILY_USAGE_REDIS_TESTS=1 REDIS_URL=redis://localhost:6379/15 bin/rails test test/integration/usage_redis_test.rb`.
It forks eight workers and replaces the collector with a Redis-backed fake;
it sends no live telemetry and deletes only its own randomly scoped keys.
