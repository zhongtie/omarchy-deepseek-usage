# Turns the platform usage envelopes into the small payload the bar widget
# reads. Called by fetch.sh with -n and --slurpfile, so:
#   $cost[0]     array of /usage/.../cost envelopes (range mode: one)
#   $amount[0]   array of /usage/.../amount envelopes (range mode: one)
#   $summary[0]  /users/get_user_summary envelope, or null
#   $mode        "range" (by_api_key, bucket times) or "month" (month/year)
#   $from7       first local date of the 7-day window, YYYY-MM-DD
#   $from30      first local date of the 30-day window, YYYY-MM-DD
#   $tz          local UTC offset in seconds, for bucket -> local date
#
# Every number the platform sends may be a JSON number or a decimal string;
# anything else reads as 0. Missing data is 0 here, never a crash.

def num: if type == "number" then . elif type == "string" then (tonumber? // 0) else 0 end;

def bz: (.data.biz_data? // null);

# Bucket times are epoch seconds at a local midnight; shifting by the offset
# and formatting as UTC yields the local calendar date.
def localdate($tz): ((. + $tz) | floor | strftime("%Y-%m-%d"));

def series_list($body):
  ($body | bz) as $b
  | if ($b | type) == "object" then
      (if ($b.data | type) == "array" and ($b.data | length) > 0 then
         (($b.data[0].series // [])[])
       elif ($b.series | type) == "array" then
         (($b.series // [])[])
       else empty end)
    elif ($b | type) == "array" and ($b | length) > 0 then
      (($b[0].series // [])[])
    else empty end;

# New-style daily buckets: cost is `cost` per bucket, tokens live under
# `usage` keyed by token kind, with REQUEST as the call count.
def range_rows($costs; $amounts; $tz):
  (reduce ($costs[] | series_list(.) | .buckets[]? | {d: ((.time | num) | localdate($tz)), c: (.cost | num)}) as $x
     ({}; .[$x.d] = ((.[$x.d] // 0) + $x.c))) as $costByDate
  | (reduce ($amounts[] | series_list(.) | .buckets[]? | {d: ((.time | num) | localdate($tz)), u: (.usage // {})}) as $x
     ({}; ($x.d) as $d
        | .[$d] = {
            tokens: ((.[$d].tokens // 0)
              + ($x.u.PROMPT_CACHE_HIT_TOKEN | num)
              + ($x.u.PROMPT_CACHE_MISS_TOKEN | num)
              + ($x.u.RESPONSE_TOKEN | num)),
            requests: ((.[$d].requests // 0) + ($x.u.REQUEST | num)) })) as $tokenByDate
  | (($costByDate | keys) + ($tokenByDate | keys) | unique) as $dates
  | [ $dates[] | . as $d
      | { date: $d,
          cost: ($costByDate[$d] // 0),
          tokens: ($tokenByDate[$d].tokens // 0),
          requests: ($tokenByDate[$d].requests // 0) } ];

# Old-style monthly payloads: days[].data[] (or .models[]) of model blocks,
# each with usage[] entries of {type|category, amount|cost}. Kept as the
# fallback for accounts where the range endpoints answer INVALID_PARAM.
def day_blocks($day): ($day.data // $day.models // [])[];
def block_entries($block):
  if ($block.usage | type) == "array" then $block.usage[]
  else ($block | select(has("type") or has("category")))
  end;
def entry_kind($e): ($e.type // $e.category // "");
def entry_value($e): (($e.cost // $e.amount // 0) | num);

def month_rows($costs; $amounts):
  ([ $amounts[] | bz as $b | ($b.days // [])[]
     | .date as $d
     | { date: $d,
         tokens: ([ day_blocks(.) | block_entries(.) | select(entry_kind(.) != "REQUEST") | (.amount | num) ] | add // 0),
         requests: ([ day_blocks(.) | block_entries(.) | select(entry_kind(.) == "REQUEST") | (.amount | num) ] | add // 0) } ]) as $amountRows
  | ([ $costs[] | bz as $b
       | (if ($b | type) == "array" then (($b[0].days // [])[]) else (($b.days // [])[]) end)
       | .date as $d
       | { date: $d,
           cost: ([ day_blocks(.) | block_entries(.) | select(entry_kind(.) != "REQUEST") | entry_value(.) ] | add // 0) } ]) as $costRows
  | (($amountRows + $costRows)
     | group_by(.date)
     | map({ date: .[0].date,
             cost: ([.[].cost // 0] | add // 0),
             tokens: ([.[].tokens // 0] | add // 0),
             requests: ([.[].requests // 0] | add // 0) }));

def money($v): (($v | num) * 10000 | round) / 10000;

($summary[0] // {}) as $sum
| ($sum | bz) as $sb
| ([ ($sb.normal_wallets // [])[] | { c: (.currency // ""), b: (.balance | num) } ]) as $normal
| ([ ($sb.bonus_wallets // [])[] | { c: (.currency // ""), b: (.balance | num) } ]) as $bonus
| ([ $normal[], $bonus[] | .c | select(. != "") ] | unique) as $walletCurrencies
| ($walletCurrencies | map(select(. == "CNY")) | .[0]) as $preferred
| ($preferred // $walletCurrencies[0] // "") as $walletCurrency
| ([ $cost[0][]? | bz as $b
     | (if ($b | type) == "object" then (($b.data[0] // {}).currency // "")
        elif ($b | type) == "array" then (($b[0] // {}).currency // "")
        else "" end) ] | map(select(. != "")) | .[0]) as $costCurrency
| (if $walletCurrency != "" then $walletCurrency
   elif $costCurrency != "" then $costCurrency
   else "CNY" end) as $currency
| (([ $normal[] | select(.c == $currency) | .b ] | add // 0)
   + ([ $bonus[] | select(.c == $currency) | .b ] | add // 0)) as $balance
| (if $mode == "month" then month_rows($cost[0]; $amount[0])
   else range_rows($cost[0]; $amount[0]; ($tz | tonumber))
   end) as $rows
| ([ $rows[] | select(.date >= $from7) ]) as $week
| ([ $rows[] | select(.date >= $from30) ]) as $month
| {
    ok: true,
    source: $mode,
    currency: $currency,
    balanceKnown: ($walletCurrencies | length) > 0,
    balance: money($balance),
    cost7: money($week | map(.cost) | add // 0),
    tokens7: (($week | map(.tokens) | add // 0) | round),
    requests7: (($week | map(.requests) | add // 0) | round),
    cost30: money($month | map(.cost) | add // 0),
    tokens30: (($month | map(.tokens) | add // 0) | round),
    requests30: (($month | map(.requests) | add // 0) | round),
    daily: (reduce ($rows[] | select(.date >= $from30)) as $r
      ({}; .[$r.date] = { cost: money($r.cost), tokens: $r.tokens, requests: $r.requests })),
    fetchedAt: (now | floor)
  }
