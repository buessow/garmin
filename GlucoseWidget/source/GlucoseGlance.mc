using Shared.Log;
using Shared.Util;
using Toybox.Graphics as Gfx;
using Toybox.WatchUi as Ui;

class GlucoseGlance extends Ui.GlanceView {
  hidden static const TAG = "GlucoseGlance";
  hidden var data;

  (:glance)
  function initialize(data) {
    Ui.GlanceView.initialize();
    Log.i(TAG, "initialize");
    me.data = data;
  }

  function onLayout(dc) {
  }
  
  function onGlucose() {
    Log.i(TAG, "onGlucose");
    Ui.requestUpdate();
  }

  function drawText2(dc, x, y, str1, font1, str2, font2) {
    dc.drawText(x, y, font1, str1, Gfx.TEXT_JUSTIFY_LEFT);
    var dim1 = dc.getTextDimensions(str1, font1);
    var dim2 = dc.getTextDimensions(str2, font2);
    var x2 = x + dim1[0] + 2;
    var y2 = y + (dim1[1] - dim2[1]) / 2;
    dc.drawText(x2, y2, font2, str2, Gfx.TEXT_JUSTIFY_LEFT);
  }

  function onUpdate(dc) {
    dc.clear();
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
    // Uncomment next line for layout debugging.
    // dc.drawRectangle(0, 0, dc.getWidth()-1, dc.getHeight()-1);
    var h = dc.getHeight();
    var fontHeight = dc.getFontHeight(Gfx.FONT_GLANCE);
    var numberHeight = dc.getFontHeight(Gfx.FONT_GLANCE_NUMBER);
    var xMargin = 12;
    // The glance window is only about three lines tall and glyphs overshoot their text box by a
    // pixel or two, so keep the rows a little inside it: top row, centered row and bottom row
    // are spread over [yMargin, h - yMargin]. The margin shrinks when the window is tight.
    var yMargin = Util.min(h / 16 + 1, Util.max(0, (h - 3 * fontHeight) / 2));
    var yTop = yMargin;
    var yBottom = h - yMargin - fontHeight;
    var yMid = (yTop + yBottom) / 2;
    dc.drawText(
        xMargin,
        yTop,
        Gfx.FONT_GLANCE,
        "GLUCOSE",
        Gfx.TEXT_JUSTIFY_LEFT);
    // The big number takes the space below the title, centered, but never past the bottom margin.
    var yNumber = yTop + fontHeight + (h - yMargin - yTop - fontHeight - numberHeight) / 2;
    yNumber = Util.min(yNumber, h - yMargin - numberHeight);
    drawText2(
        dc,
        xMargin,
        yNumber,
        data.getGlucoseStr(),
        Gfx.FONT_GLANCE_NUMBER,
        data.getGlucoseUnitStr(),
        Gfx.FONT_GLANCE);
    var xValue = (100 * dc.getWidth()) / 160;
    dc.drawText(
        xValue,
        yTop,
        Gfx.FONT_GLANCE,
        data.getGlucoseAgeStr(),
        Gfx.TEXT_JUSTIFY_LEFT);
    dc.drawText(
        xValue,
        yMid,
        Gfx.FONT_GLANCE,
        data.getGlucoseDeltaPerMinuteStr(),
        Gfx.TEXT_JUSTIFY_LEFT);
    dc.drawText(
        xValue,
        yBottom,
        Gfx.FONT_GLANCE,
        data.getRemainingInsulinStr(),
        Gfx.TEXT_JUSTIFY_LEFT);
  }
}
