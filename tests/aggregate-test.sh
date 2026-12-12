#!/usr/bin/env bash
# Checks aggregate.jq against both platform payload shapes. Run from anywhere:
#   tests/aggregate-test.sh
set -euo pipefail

dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

day=$(date -d '2 days ago' +%F)
ts=$(date -d "$day" +%s)
tz=$(( (10#$(date +%z | cut -c2-3) * 3600) + (10#$(date +%z | cut -c4-5) * 60) ))
case $(date +%z) in -*) tz=$(( -tz )) ;; esac
from7=$(date -d '6 days ago' +%F)
from30=$(date -d '29 days ago' +%F)
now=$(date +%s)

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

# ---- New range payloads --------------------------------------------------
jq -n --argjson ts "$ts" '[{"code":0,"data":{"biz_code":0,"biz_data":{
  "series":[{"api_key":{"name":"k"},"model":"deepseek-v4-flash","buckets":[
    {"time":$ts,"usage":{"PROMPT_CACHE_HIT_TOKEN":"1000","PROMPT_CACHE_MISS_TOKEN":"500","RESPONSE_TOKEN":"250","REQUEST":"3"}}]}]}}}]' >"$tmp/amount.json"

jq -n --argjson ts "$ts" '[{"code":0,"data":{"biz_code":0,"biz_data":{
  "data":[{"currency":"CNY","series":[{"api_key":{"name":"k"},"model":"deepseek-v4-flash","buckets":[
    {"time":$ts,"cost":"0.25"}]}]}]}}}]' >"$tmp/cost.json"

jq -n '{"code":0,"data":{"biz_code":0,"biz_data":{
  "normal_wallets":[{"currency":"CNY","balance":"12.5000000"}],
  "bonus_wallets":[{"currency":"CNY","balance":"1.5"}]}}}' >"$tmp/summary.json"

out=$(jq -n --arg mode range --arg tz "$tz" --arg from7 "$from7" --arg from30 "$from30" \
  --slurpfile cost "$tmp/cost.json" --slurpfile amount "$tmp/amount.json" \
  --slurpfile summary "$tmp/summary.json" -f "$dir/aggregate.jq")

jq -e '.ok == true and .source == "range" and .currency == "CNY"' <<<"$out" >/dev/null || fail "range envelope"
jq -e '.cost7 == 0.25 and .cost30 == 0.25' <<<"$out" >/dev/null || fail "range cost"
jq -e '.tokens7 == 1750 and .requests7 == 3' <<<"$out" >/dev/null || fail "range tokens"
jq -e '.balance == 14 and .balanceKnown == true' <<<"$out" >/dev/null || fail "range balance"
jq -e --arg d "$day" '.daily[$d].cost == 0.25 and .daily[$d].tokens == 1750' <<<"$out" >/dev/null || fail "range daily"

# ---- Old month payloads, including an out-of-window day ----------------
old=$(date -d '45 days ago' +%F)
jq -n --arg d "$day" --arg old "$old" '[{"code":0,"data":{"biz_code":0,"biz_data":{
  "days":[
    {"date":$d,"data":[{"model":"deepseek-v4-flash","usage":[
      {"type":"PROMPT_CACHE_HIT_TOKEN","amount":"1000"},
      {"type":"RESPONSE_TOKEN","amount":"250"},
      {"type":"REQUEST","amount":"3"}]}]},
    {"date":$old,"data":[{"model":"deepseek-chat","usage":[
      {"type":"RESPONSE_TOKEN","amount":"999"},{"type":"REQUEST","amount":"9"}]}]}]}}}]' >"$tmp/amountm.json"

jq -n --arg d "$day" --arg old "$old" '[{"code":0,"data":{"biz_code":0,"biz_data":[
  {"currency":"CNY","days":[
    {"date":$d,"data":[{"model":"deepseek-v4-flash","usage":[{"type":"RESPONSE_TOKEN","amount":"0.20"}]}]},
    {"date":$old,"data":[{"model":"deepseek-chat","usage":[{"type":"RESPONSE_TOKEN","amount":"9.99"}]}]}]}]}}]' >"$tmp/costm.json"

out=$(jq -n --arg mode month --arg tz "$tz" --arg from7 "$from7" --arg from30 "$from30" \
  --slurpfile cost "$tmp/costm.json" --slurpfile amount "$tmp/amountm.json" \
  --slurpfile summary "$tmp/summary.json" -f "$dir/aggregate.jq")

jq -e '.source == "month" and .cost7 == 0.2 and .cost30 == 0.2' <<<"$out" >/dev/null || fail "month window"
jq -e '.tokens7 == 1250 and .requests7 == 3' <<<"$out" >/dev/null || fail "month tokens"
jq -e --arg d "$old" '.daily[$d] == null' <<<"$out" >/dev/null || fail "month drops out-of-window day"

# ---- Missing summary, no usage -----------------------------------------
: >"$tmp/empty-summary.json"
out=$(jq -n --arg mode range --arg tz "$tz" --arg from7 "$from7" --arg from30 "$from30" \
  --slurpfile cost "$tmp/cost.json" --slurpfile amount "$tmp/amount.json" \
  --slurpfile summary "$tmp/empty-summary.json" -f "$dir/aggregate.jq")

jq -e '.ok == true and .balanceKnown == false and .currency == "CNY"' <<<"$out" >/dev/null || fail "empty summary"

printf 'ok: aggregate.jq handles range, month, and empty payloads\n'
