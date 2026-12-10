# Sourced by the box's checks on sure-dev (bin/box-statements, bin/box-tasks): their log, Sure's API
# read with a key file, and messages to the fleet operator. The caller sets LOG, KEY_FILE, BASE_URL,
# TODAY and TMP, a folder of its own for this run.

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG"; }

days_between() { echo $((($(date -ud "$2" +%s) - $(date -ud "$1" +%s)) / 86400)); }

operator_file() {
  local dir
  dir=$(octo-lite-state 2>/dev/null) || return 0
  echo "$dir/operator.toml"
}

# The operator's pane, or nothing when its file is missing or names none.
operator_pane() {
  [ -r "$1" ] || return 0
  sed -n 's/^pane *= *"\(.*\)" *$/\1/p' "$1" | head -n 1
}

# Exit 0 is delivered; 69 means herdr-say keeps resending on its own, so this run sends no more.
say() {
  local pane=$1 message=$2 tries ok
  for tries in 1 2 3; do
    ok=0
    herdr-say "$pane" "$message" || ok=$?
    case $ok in 0 | 69) return 0 ;; esac
    log "herdr-say to $pane exited $ok (send $tries of 3)"
  done
  return 1
}

# Without a working key nothing is read, so the operator hears of it once a day:
# no_key <what> <pane> <who, such as "Sure statement check"> <day-alerted file> <doc>.
no_key() {
  local what=$1 pane=$2 who=$3 alerted=$4 doc=$5
  log "$what; nothing read"
  [ "$(cat "$alerted" 2>/dev/null)" != "$TODAY" ] || return 1
  if [ -n "$pane" ] && say "$pane" "$who has no working API key: $what, see $doc"; then
    echo "$TODAY" > "$alerted"
    log "told $pane the $who has no working API key"
  else
    log "could not tell the operator the $who has no working API key${pane:+ at $pane}; the next run tries again"
  fi
  return 1
}

# Whether KEY_FILE holds a key; it then goes to curl in a header file only this user reads, never in
# its arguments.
key_ready() {
  [ -r "$KEY_FILE" ] && [ -s "$KEY_FILE" ] || return 1
  (umask 077 && printf 'X-Api-Key: %s\n' "$(<"$KEY_FILE")" > "$TMP/headers")
}

# api <method> <path> <answer file> [<JSON body file>]: prints the HTTP status; fails with curl's exit.
api() {
  local method=$1 path=$2 out=$3 send=()
  [ -z "${4:-}" ] || send=(-H 'Content-Type: application/json' --data-binary @"$4")
  curl -sS --max-time 60 -X "$method" -H @"$TMP/headers" -H 'Accept: application/json' "${send[@]}" \
    -o "$out" -w '%{http_code}' "$BASE_URL/api/v1/$path"
}
