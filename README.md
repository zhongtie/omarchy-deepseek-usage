# DeepSeek usage

Last 7 days of DeepSeek platform spend in the Omarchy bar. Left click opens a
card with the 7 and 30 day totals, request and token counts, the account
balance, and a day-by-day breakdown for the past week.

![DeepSeek usage bar widget and card](preview.png)

## Requirements

- Omarchy with `omarchy-shell` (the bar is a Quickshell plugin host)
- `bash`, `curl`, and `jq` — present on a stock Omarchy install
- A DeepSeek platform account; no API key is needed

## Install

```bash
omarchy plugin add https://github.com/<你的用户名>/omarchy-deepseek-usage.git --enable
```

The `--enable` flag asks where to put the widget on the bar; right is the
default. Without it, enable it later with `omarchy plugin enable
zjm.deepseek-usage` and `omarchy bar put zjm.deepseek-usage --section right`.

### Set up the token

DeepSeek publishes a balance endpoint but no usage history, so the spend
numbers come from the same private endpoints the platform's own usage page
calls (`platform.deepseek.com/api/v0/usage/...`). They need the session token
the page keeps in `localStorage`, not an API key.

1. Sign in at <https://platform.deepseek.com>.
2. In the browser console run `JSON.parse(localStorage.userToken).value`.
3. Save the result, and nothing else, to `~/.config/omarchy/deepseek/token`:

   ```bash
   install -d -m 700 ~/.config/omarchy/deepseek
   printf '%s' '<token>' > ~/.config/omarchy/deepseek/token
   chmod 600 ~/.config/omarchy/deepseek/token
   ```

4. Right click the widget on the bar to fetch immediately.

The token is per machine and per account: repeat this step on every computer.
It is invalidated by signing out, changing the password, or server-side
rotation. When that happens the widget turns urgent and the card says to copy
a fresh one.

## Use

- Bar label: spend for the last 7 days. A dim coin means no token yet or no
  reading yet.
- Left click: open the card. Right click: refresh now.
- The card shows the platform's own figures for the 7 and 30 day windows,
  the wallet balance, and the last seven days day by day.
- The widget fetches at most every 10 minutes, and when the card opens if the
  last reading is older than a minute.

## Update

```bash
omarchy plugin update zjm.deepseek-usage
```

## Remove

```bash
omarchy plugin remove zjm.deepseek-usage
```

The token file is outside the plugin directory and is left in place; remove it
with `rm -rf ~/.config/omarchy/deepseek` if you want it gone.

## How it works

- `BarWidget.qml` draws the bar label and the card's frame; `UsageCard.qml` is
  the card content.
- `fetch.sh` reads the token, computes the local 7 and 30 day windows, and asks
  the platform for the 30 day range. If the range endpoints refuse the account
  it falls back to the older month/year endpoints and sums the same window.
  `curl` runs with fixed HTTPS hosts, a 15 s timeout, and a response size cap,
  and reads the token header from stdin so it never shows in the process list.
- `aggregate.jq` reduces the payloads to one small object: totals, balance, and
  a per-day map limited to the 30 day window.
- Responses are treated as untrusted: numbers are bounded in the script and in
  QML, date keys are validated, and all displayed text uses `Text.PlainText`.

There is no telemetry and no other network access. Failures keep the last good
reading on screen and say why in the card. The endpoints are undocumented and
can change without notice; the card says so at the bottom.

## Development

```bash
bash tests/aggregate-test.sh        # aggregation over both platform shapes
omarchy plugin validate .
omarchy agent look plugin .         # render the bar widget offscreen
```

## License

MIT — see [LICENSE](LICENSE).
