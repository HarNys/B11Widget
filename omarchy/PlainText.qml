import QtQuick
import qs.Commons
import qs.Commons as Commons

// Entur's texts must never be read as markup.
Text {
  textFormat: Text.PlainText
  color: Commons.Color.popups.text
  font.family: Style.font.family
  font.pixelSize: Style.font.body
}
