import QtQuick

// Safe Text wrapper that always renders as PlainText so external league/player strings
// can never be interpreted as Qt rich text or HTML markup.
Text {
  textFormat: Text.PlainText
}
