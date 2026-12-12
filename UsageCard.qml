import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The DeepSeek usage card: 7 and 30 day totals, balance, and the last seven
// days day by day. PopupCard provides the frame; this is only the content, so
// it can be looked at on its own.
Item {
  id: card

  property string currency: "CNY"
  property real cost7: 0
  property real cost30: 0
  property real tokens7: 0
  property real tokens30: 0
  property real requests7: 0
  property real requests30: 0
  property real balance: 0
  property bool balanceKnown: false
  property bool loading: false
  property double fetchedAt: 0
  property var daily: ({})
  property string errorCode: ""
  property string tokenPath: ""
  property int dayTick: 0

  readonly property var dayLocale: Qt.locale(Commons.I18n.formatLocale)
  // The popup palette is absent when the card is rendered outside the shell
  // (a preview harness), so fall back to the theme's plain foreground.
  readonly property color textColor: Commons.Color.popups ? Commons.Color.popups.text : Commons.Color.foreground
  readonly property color borderColor: Commons.Color.popups ? Commons.Color.popups.border : Commons.Color.foreground
  readonly property color dimColor: Qt.darker(textColor, 1.4)
  readonly property string symbol: currency === "USD" ? "$" : currency === "CNY" ? "¥" : (currency !== "" ? currency + " " : "")
  readonly property bool warning: errorCode === "expired" || errorCode === "blocked"
    || errorCode === "bad-token" || errorCode === "rate-limited"
  readonly property bool unconfigured: errorCode === "no-token"

  implicitHeight: column.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function number(value) {
    var parsed = Number(value)
    if (!isFinite(parsed) || parsed < 0 || parsed > 1e15) return 0
    return parsed
  }

  function money(value) {
    return card.symbol + Commons.I18n.formatNumber(value, 2)
  }

  function compact(value) {
    var count = card.number(value)
    if (count >= 1e9) return Commons.I18n.formatNumber(count / 1e9, 1) + "G"
    if (count >= 1e6) return Commons.I18n.formatNumber(count / 1e6, 1) + "M"
    if (count >= 1e3) return Commons.I18n.formatNumber(count / 1e3, 1) + "k"
    return Commons.I18n.formatNumber(count, 0)
  }

  function rowFor(dateKey) {
    var row = card.daily ? card.daily[dateKey] : null
    return row && typeof row === "object" ? row : ({ cost: 0, tokens: 0, requests: 0 })
  }

  function dayLabel(dateKey) {
    return card.dayLocale.toString(new Date(dateKey + "T12:00:00"), "ddd d")
  }

  function timeLabel(milliseconds) {
    if (!milliseconds) return strings.t("never")
    return strings.t("updated").arg(card.dayLocale.toString(new Date(milliseconds), "HH:mm"))
  }

  function problem() {
    if (card.unconfigured) return strings.t("hint").arg(card.tokenPath)
    if (card.errorCode === "") return strings.t("note")
    return strings.t("error." + card.errorCode, strings.t("error.failed")).arg(card.tokenPath)
  }

  Column {
    id: column
    width: card.width
    spacing: Style.space(10)

    Row {
      width: parent.width
      spacing: Style.space(8)

      Text {
        id: titleText
        textFormat: Text.PlainText
        text: strings.t("title")
        color: card.textColor
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Item {
        width: Math.max(0, parent.width - titleText.implicitWidth - statusText.implicitWidth - parent.spacing * 2)
        height: 1
      }

      Text {
        id: statusText
        textFormat: Text.PlainText
        text: card.loading ? strings.t("refreshing") : card.timeLabel(card.fetchedAt)
        color: card.dimColor
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    Row {
      width: parent.width
      spacing: Style.space(8)

      Text {
        id: label7
        textFormat: Text.PlainText
        text: strings.t("period7")
        color: card.dimColor
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Item {
        width: Math.max(0, parent.width - label7.implicitWidth - value7.implicitWidth - parent.spacing * 2)
        height: 1
      }

      Text {
        id: value7
        textFormat: Text.PlainText
        text: card.money(card.cost7)
        color: card.textColor
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: strings.t("summary")
        .arg(Commons.I18n.formatNumber(card.requests7, 0))
        .arg(card.compact(card.tokens7))
      color: card.dimColor
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }

    Row {
      width: parent.width
      spacing: Style.space(8)

      Text {
        id: label30
        textFormat: Text.PlainText
        text: strings.t("period30")
        color: card.dimColor
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Item {
        width: Math.max(0, parent.width - label30.implicitWidth - value30.implicitWidth - parent.spacing * 2)
        height: 1
      }

      Text {
        id: value30
        textFormat: Text.PlainText
        text: card.money(card.cost30)
        color: card.textColor
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: strings.t("summary")
        .arg(Commons.I18n.formatNumber(card.requests30, 0))
        .arg(card.compact(card.tokens30))
      color: card.dimColor
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }

    Rectangle {
      width: parent.width
      height: 1
      color: card.borderColor
      opacity: 0.35
      visible: card.balanceKnown
    }

    Row {
      width: parent.width
      visible: card.balanceKnown
      spacing: Style.space(8)

      Text {
        id: balanceLabel
        textFormat: Text.PlainText
        text: strings.t("balance")
        color: card.dimColor
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Item {
        width: Math.max(0, parent.width - balanceLabel.implicitWidth - balanceValue.implicitWidth - parent.spacing * 2)
        height: 1
      }

      Text {
        id: balanceValue
        textFormat: Text.PlainText
        text: card.money(card.balance)
        color: card.textColor
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: strings.t("daily")
      color: card.dimColor
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      topPadding: Style.space(2)
    }

    Repeater {
      model: card.weekDays

      Row {
        required property string modelData
        width: column.width
        spacing: Style.space(8)

        Text {
          id: dayLabelText
          textFormat: Text.PlainText
          text: card.dayLabel(parent.modelData)
          color: card.dimColor
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Item {
          width: Math.max(0, parent.width - dayLabelText.implicitWidth - dayCostText.implicitWidth
            - dayTokensText.implicitWidth - parent.spacing * 3)
          height: 1
        }

        Text {
          id: dayTokensText
          textFormat: Text.PlainText
          text: card.compact(card.rowFor(parent.modelData).tokens)
          color: card.dimColor
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }

        Text {
          id: dayCostText
          textFormat: Text.PlainText
          text: card.money(card.rowFor(parent.modelData).cost)
          color: card.rowFor(parent.modelData).cost > 0
            ? card.textColor
            : card.dimColor
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      text: card.problem()
      color: card.warning ? Commons.Color.urgent : card.dimColor
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      topPadding: Style.space(2)
      visible: card.problem() !== ""
    }
  }

  // The seven ISO dates the card lists, newest first. fetchedAt keeps the
  // binding live across refreshes and midnight.
  readonly property var weekDays: {
    var stamp = card.fetchedAt + card.dayTick
    var out = []
    var now = new Date()
    for (var i = 0; i < 7; i++) {
      var day = new Date(now.getFullYear(), now.getMonth(), now.getDate() - i)
      out.push(card.isoDate(day))
    }
    return out
  }

  function isoDate(date) {
    var month = String(date.getMonth() + 1)
    var day = String(date.getDate())
    if (month.length < 2) month = "0" + month
    if (day.length < 2) day = "0" + day
    return date.getFullYear() + "-" + month + "-" + day
  }
}
