import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// DeepSeek platform spend in the bar: the last 7 days as a number, and a card
// with 7 and 30 day totals, balance, and the last seven days day by day.
//
// The platform has no usage API; fetch.sh asks the same private endpoints the
// platform's own usage page calls, with a session token the user saves to
// ~/.config/omarchy/deepseek/token. Nothing here talks to the network itself.
BarWidget {
  id: root
  moduleName: "zjm.deepseek-usage"

  property bool popupOpen: false
  property bool loading: false
  property bool configured: true
  property bool hasData: false
  property string errorCode: ""
  property string currency: "CNY"
  property real cost7: 0
  property real cost30: 0
  property real tokens7: 0
  property real tokens30: 0
  property real requests7: 0
  property real requests30: 0
  property bool balanceKnown: false
  property real balance: 0
  property var daily: ({})
  property double fetchedAt: 0
  // Bumped when the calendar day changes, so the card's 7-day list rolls
  // over at midnight without waiting for the next fetch.
  property int dayTick: 0
  property string dayKey: ""

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")
  readonly property string tokenPath: configHome + "/omarchy/deepseek/token"
  readonly property string scriptPath: configHome + "/omarchy/plugins/" + moduleName + "/fetch.sh"

  readonly property string symbol: currency === "USD" ? "$" : currency === "CNY" ? "¥" : (currency !== "" ? currency + " " : "")
  readonly property bool warning: errorCode === "expired" || errorCode === "blocked"
    || errorCode === "bad-token" || errorCode === "rate-limited"
  readonly property bool unconfigured: !configured || errorCode === "no-token"

  readonly property string barText: {
    if (root.unconfigured) return "\u{F07BA}"
    if (!root.hasData) return root.loading ? "\u{2026}" : "\u{F07BA}"
    return root.symbol + Commons.I18n.formatNumber(root.cost7, 2)
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function open() {
    root.popupOpen = true
    root.refresh(false)
  }

  function close() {
    root.popupOpen = false
  }

  readonly property bool opened: popupOpen

  function refresh(force) {
    if (proc.running) return
    if (!force && root.fetchedAt > 0 && (Date.now() - root.fetchedAt) < 60000) return
    root.loading = true
    proc.running = true
  }

  function isoDate(date) {
    var month = String(date.getMonth() + 1)
    var day = String(date.getDate())
    if (month.length < 2) month = "0" + month
    if (day.length < 2) day = "0" + day
    return date.getFullYear() + "-" + month + "-" + day
  }

  function number(value) {
    var parsed = Number(value)
    if (!isFinite(parsed) || parsed < 0 || parsed > 1e15) return 0
    return parsed
  }

  function money(value) {
    return root.symbol + Commons.I18n.formatNumber(value, 2)
  }

  function tooltip() {
    if (root.unconfigured) return strings.t("tooltip.setup")
    if (root.warning) return strings.t("tooltip.problem").arg(root.errorCode)
    if (!root.hasData) return strings.t("title")
    return strings.t("tooltip").arg(root.money(root.cost7))
  }

  function applyPayload(raw) {
    var body = String(raw || "").trim()
    if (body === "") { root.errorCode = "failed"; return }

    var data
    try { data = JSON.parse(body) } catch (error) { root.errorCode = "failed"; return }
    if (!data || typeof data !== "object") { root.errorCode = "failed"; return }

    if (data.ok !== true) {
      var code = (typeof data.error === "string" && /^[a-z-]{1,24}$/.test(data.error)) ? data.error : "failed"
      root.errorCode = code
      if (code === "no-token") root.configured = false
      return
    }

    root.configured = true
    root.errorCode = ""
    root.currency = (typeof data.currency === "string" && /^[A-Z]{2,4}$/.test(data.currency)) ? data.currency : "CNY"
    root.cost7 = root.number(data.cost7)
    root.cost30 = root.number(data.cost30)
    root.tokens7 = root.number(data.tokens7)
    root.tokens30 = root.number(data.tokens30)
    root.requests7 = root.number(data.requests7)
    root.requests30 = root.number(data.requests30)
    root.balance = root.number(data.balance)
    root.balanceKnown = data.balanceKnown === true

    var rows = ({})
    var incoming = data.daily
    if (incoming && typeof incoming === "object") {
      for (var key in incoming) {
        if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) continue
        var row = incoming[key]
        if (!row || typeof row !== "object") continue
        rows[key] = {
          cost: root.number(row.cost),
          tokens: root.number(row.tokens),
          requests: root.number(row.requests)
        }
      }
    }
    root.daily = rows
    root.hasData = true
    root.fetchedAt = Date.now()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barText
    tooltipText: root.tooltip()
    active: root.warning
    dimmed: root.unconfigured || !root.hasData
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.refresh(true)
      } else if (mouseButton === Qt.LeftButton) {
        if (root.popupOpen) root.close()
        else root.open()
      }
    }
  }

  Process {
    id: proc
    command: ["bash", root.scriptPath]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyPayload(text)
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var message = String(text || "").trim()
        if (message !== "") console.warn("deepseek-usage:", message)
      }
    }
    onExited: function(exitCode) {
      root.loading = false
      if (exitCode !== 0) root.errorCode = "failed"
    }
  }

  // Ten minutes between background refreshes is gentle on the platform and
  // keeps a stale card from surviving a whole session.
  Timer {
    interval: 600000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh(false)
  }

  Timer {
    interval: 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      var key = root.isoDate(new Date())
      if (key === root.dayKey) return
      root.dayKey = key
      root.dayTick++
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(cardView.implicitHeight, Style.space(560))

    UsageCard {
      id: cardView
      width: parent.width
      currency: root.currency
      cost7: root.cost7
      cost30: root.cost30
      tokens7: root.tokens7
      tokens30: root.tokens30
      requests7: root.requests7
      requests30: root.requests30
      balance: root.balance
      balanceKnown: root.balanceKnown
      loading: root.loading
      fetchedAt: root.fetchedAt
      daily: root.daily
      errorCode: root.unconfigured ? "no-token" : root.errorCode
      tokenPath: root.tokenPath
      dayTick: root.dayTick
    }
  }
}
