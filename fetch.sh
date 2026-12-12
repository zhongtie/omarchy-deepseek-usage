#!/usr/bin/env bash
# DeepSeek usage collector for the Omarchy shell plugin.
#
# Reads a platform session token from $XDG_CONFIG_HOME/omarchy/deepseek/token,
# asks platform.deepseek.com for the last 30 days of spend and tokens, and
# prints one small JSON object on stdout. It never prints the token.
#
# The platform endpoints are the ones its own usage page calls; they are not a
# documented API and can change without notice. When the range endpoints
# refuse the account (biz_code != 0), the older month/year endpoints are used
# instead. Both paths are reduced to the same payload by aggregate.jq.
#
# Exit status is 0 even for failures: the widget reads {"ok":false,...}.

set -u
set -o pipefail
export LC_ALL=C

PLUGIN_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM="https://platform.deepseek.com"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
TOKEN_FILE="$CONFIG_HOME/omarchy/deepseek/token"
MAX_BODY=4000000

fail() {
  printf '{"ok":false,"error":"%s"}\n' "$1"
  exit 0
}

# ---- Credential ----------------------------------------------------------
token=""
if [ -r "$TOKEN_FILE" ]; then
  token=$(head -c 4096 -- "$TOKEN_FILE" | tr -d '\r\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
fi
[ -n "$token" ] || fail no-token
[ ${#token} -ge 8 ] || fail bad-token
case "$token" in
  *[!A-Za-z0-9._~+/=-]*) fail bad-token ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/omarchy-ds-usage.XXXXXX") || fail failed
trap 'rm -rf -- "$tmp"' EXIT

BODY=""
STATUS="000"

# Header comes in on stdin, so the token never appears in the process list.
request() {
  local url="$PLATFORM$1" out
  out=$(printf 'header = "Authorization: Bearer %s"\n' "$token" | curl --config - \
    --silent --show-error --max-time 15 --max-filesize "$MAX_BODY" \
    --header 'Accept: application/json' \
    --header 'x-client-platform: web' \
    --header 'Origin: https://platform.deepseek.com' \
    --header 'Referer: https://platform.deepseek.com/usage' \
    --header 'Accept-Language: zh-CN,zh;q=0.9,en;q=0.8' \
    --header 'User-Agent: Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36' \
    --write-out '\n__DS_STATUS__%{http_code}' "$url" 2>/dev/null)
  local rc=$?
  STATUS="${out##*__DS_STATUS__}"
  BODY="${out%$'\n__DS_STATUS__'*}"
  [ $rc -eq 0 ] && case "$STATUS" in 2??) return 0 ;; esac
  return 1
}

# The console answers HTTP 200 even for a dead token, so the body decides.
# Prints an error code, or nothing when the envelope is usable.
envelope_error() {
  jq -r 'if type != "object" then "shape" else
           (if (((.code // 0) | tonumber? // 0) != 0) then
              (if ((.code | tostring) == "40002" or (.code | tostring) == "40003") then "expired" else "failed" end)
            elif (((.data.biz_code // 0) | tonumber? // 0) != 0) then "failed"
            else "" end) end' <<<"$BODY" 2>/dev/null || printf 'shape'
}

http_error() {
  case "$STATUS" in
    401) fail expired ;;
    403) fail blocked ;;
    429) fail rate-limited ;;
    000) fail network ;;
    *) fail failed ;;
  esac
}

# ---- Window boundaries ---------------------------------------------------
today=$(date +%F) || fail failed
tomorrow=$(date -d 'tomorrow' +%F) || fail failed
day7=$(date -d '6 days ago' +%F) || fail failed
day30=$(date -d '29 days ago' +%F) || fail failed
end=$(date -d "$tomorrow" +%s) || fail failed
start7=$(date -d "$day7" +%s) || fail failed
start30=$(date -d "$day30" +%s) || fail failed

zone=$(date +%z)
sign=1
case "$zone" in -*) sign=-1 ;; esac
hh=${zone:1:2}
mm=${zone:3:2}
tz_offset=$(( sign * (10#$hh * 3600 + 10#$mm * 60) ))

# ---- Balance -------------------------------------------------------------
summary_file=""
if request "/api/v0/users/get_user_summary"; then
  if [ -z "$(envelope_error)" ]; then
    summary_file="$tmp/summary.json"
    printf '%s' "$BODY" >"$summary_file"
  fi
fi

# ---- Usage: range endpoints, then month fallback -------------------------
mode=""

fetch_range() {
  local kind="$1"
  request "/api/v0/usage/by_api_key/$kind?start=$start30&end=$end&tz=$tz_offset" || { http_error; return 1; }
  local err
  err=$(envelope_error)
  case "$err" in
    "") printf '%s' "$BODY" >"$tmp/$kind.raw.json"; return 0 ;;
    expired) fail expired ;;
    *) return 1 ;;
  esac
}

fetch_month() {
  local kind="$1" month="$2" year="$3"
  local dest="$tmp/${kind}m-$year-$month.raw.json"
  request "/api/v0/usage/$kind?month=$month&year=$year" || { http_error; return 1; }
  local err
  err=$(envelope_error)
  case "$err" in
    "") printf '%s' "$BODY" >"$dest"; return 0 ;;
    expired) fail expired ;;
    *) return 1 ;;
  esac
}

if fetch_range cost && fetch_range amount; then
  mode=range
  jq -s '.' "$tmp/cost.raw.json" >"$tmp/cost.json"
  jq -s '.' "$tmp/amount.raw.json" >"$tmp/amount.json"
else
  mode=month
  cost_files=()
  amount_files=()
  for i in 0 1 2; do
    month=$(( 10#$(date +%m) - i ))
    year=$(( 10#$(date +%Y) ))
    while [ "$month" -le 0 ]; do
      month=$(( month + 12 ))
      year=$(( year - 1 ))
    done
    if fetch_month amount "$month" "$year"; then
      amount_files+=("$tmp/amountm-$year-$month.raw.json")
    fi
    if fetch_month cost "$month" "$year"; then
      cost_files+=("$tmp/costm-$year-$month.raw.json")
    fi
  done
  [ ${#amount_files[@]} -gt 0 ] || fail failed
  jq -s '.' "${amount_files[@]}" >"$tmp/amount.json" 2>/dev/null || fail failed
  if [ ${#cost_files[@]} -gt 0 ]; then
    jq -s '.' "${cost_files[@]}" >"$tmp/cost.json" 2>/dev/null || printf '[]' >"$tmp/cost.json"
  else
    printf '[]' >"$tmp/cost.json"
  fi
fi

# ---- Reduce --------------------------------------------------------------
result=$(jq -n \
  --arg mode "$mode" \
  --arg tz "$tz_offset" \
  --arg from7 "$day7" \
  --arg from30 "$day30" \
  --slurpfile cost "$tmp/cost.json" \
  --slurpfile amount "$tmp/amount.json" \
  --slurpfile summary "${summary_file:-/dev/null}" \
  -f "$PLUGIN_DIR/aggregate.jq" 2>/dev/null) || fail failed

[ -n "$result" ] || fail failed
printf '%s\n' "$result"
