import QtQuick

// Procedural vector Yahoo Fantasy Basketball crest: clean trophy cup with subtle basketball seams.
Canvas {
  id: root
  property color iconColor: "#e8edf6"

  onIconColorChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    var w = width
    var h = height
    if (w <= 0 || h <= 0) return

    var s = Math.min(w, h)
    var ox = (w - s) * 0.5
    var oy = (h - s) * 0.5

    ctx.strokeStyle = iconColor
    ctx.fillStyle = iconColor
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    ctx.lineWidth = Math.max(1.3, s * 0.095)

    // Trophy cup bowl
    ctx.beginPath()
    ctx.moveTo(ox + s * 0.25, oy + s * 0.16)
    ctx.lineTo(ox + s * 0.75, oy + s * 0.16)
    ctx.lineTo(ox + s * 0.70, oy + s * 0.48)
    ctx.quadraticCurveTo(ox + s * 0.66, oy + s * 0.66, ox + s * 0.50, oy + s * 0.68)
    ctx.quadraticCurveTo(ox + s * 0.34, oy + s * 0.66, ox + s * 0.30, oy + s * 0.48)
    ctx.closePath()
    ctx.stroke()

    // Left & right handles
    ctx.beginPath()
    ctx.moveTo(ox + s * 0.25, oy + s * 0.24)
    ctx.quadraticCurveTo(ox + s * 0.10, oy + s * 0.26, ox + s * 0.13, oy + s * 0.42)
    ctx.quadraticCurveTo(ox + s * 0.16, oy + s * 0.51, ox + s * 0.30, oy + s * 0.48)
    ctx.stroke()

    ctx.beginPath()
    ctx.moveTo(ox + s * 0.75, oy + s * 0.24)
    ctx.quadraticCurveTo(ox + s * 0.90, oy + s * 0.26, ox + s * 0.87, oy + s * 0.42)
    ctx.quadraticCurveTo(ox + s * 0.84, oy + s * 0.51, ox + s * 0.70, oy + s * 0.48)
    ctx.stroke()

    // Center basketball circle dot inside cup
    ctx.beginPath()
    ctx.arc(ox + s * 0.50, oy + s * 0.39, s * 0.11, 0, Math.PI * 2)
    ctx.fill()

    // Stem + base pedestal
    ctx.beginPath()
    ctx.moveTo(ox + s * 0.50, oy + s * 0.68)
    ctx.lineTo(ox + s * 0.50, oy + s * 0.84)
    ctx.moveTo(ox + s * 0.30, oy + s * 0.85)
    ctx.lineTo(ox + s * 0.70, oy + s * 0.85)
    ctx.stroke()
  }
}
