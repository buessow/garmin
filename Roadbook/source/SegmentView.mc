import Toybox.Lang;

using Shared;
using Shared.Log;
using Shared.Util;
using Toybox.Application.Properties;
using Toybox.Graphics as Gfx;
using Toybox.Math;
using Toybox.System;
using Toybox.WatchUi as Ui;

// One stretch of the course in detail: from the rider - or, without a usable position, the course
// start - to a selected town/pass/POI or the course end. Shows the profile in the web roadbook's
// gradient colors, the distance per gradient band, and distance, climbing, riding time and arrival.
// The server computes all of it (GET /device/roadbook/segment), with the same pace and wind as the
// roadbook rows, so the time here matches the row it was opened from.
class SegmentView extends Ui.View {
  private static const TAG = "SegmentView";
  private static const MARGIN = 6;
  private static const NAME_FONT = Gfx.FONT_SYSTEM_SMALL;
  private static const TEXT_FONT = Gfx.FONT_SYSTEM_TINY;
  private static const TIME_FONT = Gfx.FONT_SYSTEM_MEDIUM;
  private static const LABEL_FONT = Gfx.FONT_SYSTEM_XTINY;
  // The histogram's axis labels when the server sends none (one that predates bandLabels):
  // each band's bound nearer zero, "%" only on the last one (no room for it on the first).
  private static const DEFAULT_BAND_LABELS =
      ["-14", "-11", "-8", "-5", "-2", "0", "2", "5", "8", "11", "+14%"];

  private var name as String;
  private var nameColor as Number;
  // Meters from the course start, as the roadbook rows report it; null = the course end.
  private var toMeter as Number?;
  private var position as [Double, Double]?;
  private var http as Shared.HttpClient;
  private var pending as Boolean = false;
  private var segment as Dictionary? = null;
  private var status as String = "loading...";

  // A pass/high point: its segment can also be the whole climb (see onAction).
  private var isPeak as Boolean;
  private var climbMode as Boolean = false;
  private var lastActionMs as Number = -1000;

  function initialize(
      name as String, nameColor as Number, toMeter as Number?, position as [Double, Double]?,
      isPeak as Boolean) {
    View.initialize();
    me.name = name;
    me.isPeak = isPeak;
    me.nameColor = nameColor;
    me.toMeter = toMeter;
    me.position = position;
    http = new Shared.HttpClient(
        Properties.getValue("ServerUrl") as String, "bad server URL", "cannot reach server");
  }

  function onShow() as Void {
    if (segment == null) {
      load();
    }
  }

  function load() as Void {
    if (pending) {
      return;
    }
    pending = true;
    status = "loading...";
    Ui.requestUpdate();
    var parameters = {
        "passcode" => Properties.getValue("Passcode") as String,
        "offCourseMeter" => (Properties.getValue("OffCourseMeter") as Number).toString(),
        // About one point per 4px - finer than the gradient bands can show anyway.
        "points" => (System.getDeviceSettings().screenWidth / 4).toString() };
    var to = toMeter;
    if (to != null) {
      parameters["toMeter"] = to.toString();
      if (climbMode) {
        parameters["climb"] = "true";
      }
    }
    var pos = position;
    if (pos != null) {
      parameters["lat"] = pos[0].format("%.6f");
      parameters["lon"] = pos[1].format("%.6f");
      RoadbookClient.addActivityTotals(parameters);
    }
    http.get("roadbook/segment", method(:onResult), parameters);
  }

  // Select/tap on the segment: a pass switches between "from here" and its whole climb, anything
  // else just reloads (e.g. after riding on).
  function onAction() as Void {
    // One tap can arrive both as Select and as a tap; acting twice would toggle straight back.
    var now = System.getTimer();
    if (now - lastActionMs < 500) {
      return;
    }
    lastActionMs = now;
    if (isPeak) {
      climbMode = !climbMode;
    }
    load();
  }

  function onResult(result as Dictionary<String, Object>) as Void {
    pending = false;
    var code = result["httpCode"] as Number;
    var serverStatus = result["status"];
    if (code != 200) {
      Log.i(TAG, "onResult failed " + code + " " + serverStatus);
      // Like the roadbook, a hiccup keeps what is already on screen; the status line says why.
      status = (serverStatus instanceof String ? serverStatus as String
          : result["errorMessage"] as String) + " (" + code + ")";
    } else if (serverStatus instanceof String) {
      segment = null;
      status = serverStatus as String;
    } else {
      segment = result;
      status = "";
    }
    Ui.requestUpdate();
  }

  function onUpdate(dc as Gfx.Dc) as Void {
    var width = dc.getWidth();
    var height = dc.getHeight();
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);
    dc.clear();

    var y = MARGIN;
    dc.setColor(nameColor, Gfx.COLOR_TRANSPARENT);
    dc.drawText(width / 2, y, NAME_FONT,
        TownTable.truncate(dc, name, NAME_FONT, width - MARGIN * 2), Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(NAME_FONT);

    var seg = segment;
    if (seg == null) {
      dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawText(width / 2, height / 2, TEXT_FONT, status, Gfx.TEXT_JUSTIFY_CENTER);
      return;
    }

    dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
    var from;
    if (seg["climb"] == true) {
      var altitudes = seg["altitudeMeter"] as Array<Number>;
      from = "climb from " + (altitudes.size() > 0 ? altitudes[0] + " m" : "low point");
    } else {
      from = seg["fromStart"] == true ? "from course start" : "from here";
    }
    // A pass names the other mode a tap switches to.
    if (isPeak && status.length() == 0) {
      from += climbMode ? " - tap: from here" : " - tap: climb";
    }
    dc.drawText(width / 2, y, LABEL_FONT,
        status.length() > 0 ? from + " - " + status : from, Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(LABEL_FONT) + 2;

    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
    dc.drawText(width / 2, y, TEXT_FONT,
        TownTable.formatDistance(seg["distanceMeter"] as Number) + "   +" + seg["ascentMeter"] +
            " m   -" + seg["descentMeter"] + " m",
        Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(TEXT_FONT);

    // Riding time excluding stops, and the clock time that makes - from the course start it reads
    // as "if you set off now".
    var duration = seg["durationSecond"];
    if (duration != null) {
      var second = duration as Number;
      // The arrival always counts from the rider: for a climb that starts elsewhere the server
      // sends that time separately (none when the rider has no position or is past the top).
      var ahead = seg["climb"] == true ? seg["aheadSecond"] : second;
      dc.drawText(width / 2, y, TIME_FONT,
          TownTable.formatHoursMinutes(second) + " h" +
              (ahead == null ? "" : "   " + TownTable.formatClock(Util.nowSec() + (ahead as Number))),
          Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(TIME_FONT);
    }
    y += 4;

    // The rest of the screen: profile on top, histogram below, about 3:2.
    var labelHeight = dc.getFontHeight(LABEL_FONT);
    var space = height - y - MARGIN;
    var profileHeight = space * 3 / 5;
    // A full label of room at the top for the max value above its line; half at the bottom, where
    // the lowest grid label is centred on its line.
    drawProfile(dc, seg, MARGIN, y + labelHeight, width - MARGIN, y + profileHeight - labelHeight / 2);
    drawHistogram(dc, seg, MARGIN, y + profileHeight + 4, width - MARGIN, height - MARGIN);
  }

  // Filled under the line across the full width, each stretch in its gradient band's color.
  // Behind it about four grid lines at round altitudes, labelled at the left; over it the segment's
  // own lowest and highest point as dotted lines labelled at the right.
  private function drawProfile(
      dc as Gfx.Dc, seg as Dictionary, left as Number, top as Number, right as Number,
      bottom as Number) as Void {
    var altitudes = seg["altitudeMeter"] as Array<Number>;
    var bands = seg["gradientBand"] as Array<Number>;
    var colors = seg["bandColors"] as Array<Number>;
    var n = altitudes.size();
    if (n < 2 || bottom - top < 10) {
      return;
    }
    var low = altitudes[0];
    var high = altitudes[0];
    for (var i = 1; i < n; i++) {
      if (altitudes[i] < low) { low = altitudes[i]; }
      if (altitudes[i] > high) { high = altitudes[i]; }
    }
    var step = gridStep(high - low);
    var axisLow = Math.floor(low.toFloat() / step).toNumber() * step;
    var axisHigh = Math.ceil(high.toFloat() / step).toNumber() * step;
    if (axisHigh <= axisLow) {
      axisHigh = axisLow + step;
    }
    var range = axisHigh - axisLow;
    var plotHeight = bottom - top;
    var width = right - left;
    var labelHeight = dc.getFontHeight(LABEL_FONT);
    var lowY = bottom - (low - axisLow) * plotHeight / range;
    var highY = bottom - (high - axisLow) * plotHeight / range;

    // Behind the profile: the round grid lines and their labels, right-aligned in one column
    // (as wide as the widest label) so the digits line up.
    var labelRight = left + dc.getTextWidthInPixels(axisHigh.toString(), LABEL_FONT);
    for (var altitude = axisLow; altitude <= axisHigh; altitude += step) {
      var y = bottom - (altitude - axisLow) * plotHeight / range;
      dc.setColor(Gfx.COLOR_DK_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawLine(left, y, right, y);
      // Left out where it would run into the max value (above its line) or the min value (below).
      var clearOfMax = y + labelHeight / 2 <= highY - labelHeight || y - labelHeight / 2 >= highY;
      var clearOfMin = y - labelHeight / 2 >= lowY + labelHeight || y + labelHeight / 2 <= lowY;
      if (clearOfMax && clearOfMin) {
        drawAxisLabel(dc, labelRight, y, altitude.toString(), Gfx.TEXT_JUSTIFY_RIGHT, Gfx.COLOR_LT_GRAY);
      }
    }

    var previousX = left;
    var previousY = bottom - (altitudes[0] - axisLow) * plotHeight / range;
    for (var i = 1; i < n; i++) {
      var x = left + width * i / (n - 1);
      var ay = bottom - (altitudes[i] - axisLow) * plotHeight / range;
      var band = i - 1 < bands.size() ? bands[i - 1] : 5;
      dc.setColor(colors[band], Gfx.COLOR_TRANSPARENT);
      dc.fillPolygon([[previousX, bottom], [previousX, previousY], [x, ay], [x, bottom]]);
      previousX = x;
      previousY = ay;
    }

    // Over the profile: the segment's own lowest and highest point.
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
    drawDottedLine(dc, left, right, highY);
    drawDottedLine(dc, left, right, lowY);
    // The max value sits on its line and the min value hangs below its own, so neither covers
    // the profile line itself. The min value stays within the plot when the low point is at the
    // bottom of the axis.
    dc.drawText(right, highY - labelHeight, LABEL_FONT, high.toString(), Gfx.TEXT_JUSTIFY_RIGHT);
    var minLabelTop = lowY + labelHeight <= bottom ? lowY : bottom - labelHeight;
    dc.drawText(right, minLabelTop, LABEL_FONT, low.toString(), Gfx.TEXT_JUSTIFY_RIGHT);
  }

  // A round altitude step that gives about four grid lines over [range] meters.
  private function gridStep(range as Number) as Number {
    var steps = [10, 20, 25, 50, 100, 200, 250, 500, 1000];
    for (var i = 0; i < steps.size(); i++) {
      if (range / steps[i] <= 4) {
        return steps[i];
      }
    }
    return 1000;
  }

  // Vertically centred on the line at [y], no background.
  private function drawAxisLabel(
      dc as Gfx.Dc, x as Number, y as Number, text as String, justify as Number,
      color as Number) as Void {
    dc.setColor(color, Gfx.COLOR_TRANSPARENT);
    dc.drawText(x, y, LABEL_FONT, text, justify | Gfx.TEXT_JUSTIFY_VCENTER);
  }

  // Dotted, to set the segment's own min/max apart from the round grid lines.
  private function drawDottedLine(dc as Gfx.Dc, left as Number, right as Number, y as Number) as Void {
    for (var x = left; x < right; x += 6) {
      dc.drawLine(x, y, x + 3 < right ? x + 3 : right, y);
    }
  }

  // One bar per gradient band, steepest descent left to steepest climb right, each in its band's
  // color, its height the distance in that band; km above every bar that has any.
  private function drawHistogram(
      dc as Gfx.Dc, seg as Dictionary, left as Number, top as Number, right as Number,
      bottom as Number) as Void {
    var meters = seg["histogramMeter"] as Array<Number>;
    var colors = seg["bandColors"] as Array<Number>;
    var count = meters.size();
    if (count == 0) {
      return;
    }
    var most = 1;
    for (var i = 0; i < count; i++) {
      if (meters[i] > most) { most = meters[i]; }
    }
    var labelHeight = dc.getFontHeight(LABEL_FONT);
    var barBottom = bottom - labelHeight;
    var barTop = top + labelHeight;
    var slot = (right - left) / count;
    for (var i = 0; i < count; i++) {
      var x = left + slot * i;
      var barHeight = meters[i] * (barBottom - barTop) / most;
      if (meters[i] > 0 && barHeight < 1) {
        barHeight = 1;
      }
      dc.setColor(colors[i], Gfx.COLOR_TRANSPARENT);
      dc.fillRectangle(x + 1, barBottom - barHeight, slot - 2, barHeight);
      if (meters[i] >= 100 && slot >= 16) {
        dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
        dc.drawText(x + slot / 2, barBottom - barHeight - labelHeight, LABEL_FONT,
            (meters[i] / 1000.0).format("%.1f"), Gfx.TEXT_JUSTIFY_CENTER);
      }
    }
    // Axis: each band's bound nearer zero under its bar, as the server labels them ("-14%" ...
    // "0" ... "+14%"). The outermost labels are aligned to the screen edges, the widest ones.
    var labels = seg["bandLabels"];
    if (labels == null || (labels as Array).size() != count) {
      labels = DEFAULT_BAND_LABELS;
    }
    if ((labels as Array).size() == count) {
      dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
      for (var i = 0; i < count; i++) {
        var label = (labels as Array)[i] as String;
        if (i == 0) {
          dc.drawText(left, barBottom, LABEL_FONT, label, Gfx.TEXT_JUSTIFY_LEFT);
        } else if (i == count - 1) {
          dc.drawText(right, barBottom, LABEL_FONT, label, Gfx.TEXT_JUSTIFY_RIGHT);
        } else {
          dc.drawText(left + slot * i + slot / 2, barBottom, LABEL_FONT, label, Gfx.TEXT_JUSTIFY_CENTER);
        }
      }
    }
  }
}

// Back returns to the roadbook (the default); Select or a tap is SegmentView.onAction: a pass
// toggles between "from here" and its whole climb, anything else reloads.
class SegmentDelegate extends Ui.BehaviorDelegate {
  private var view as SegmentView;

  function initialize(view as SegmentView) {
    Ui.BehaviorDelegate.initialize();
    me.view = view;
  }

  function onSelect() as Boolean {
    view.onAction();
    return true;
  }

  function onTap(clickEvent as Ui.ClickEvent) as Boolean {
    view.onAction();
    return true;
  }
}

// The button-only way to pick a segment (Edges without a touchscreen, or when a tap is awkward):
// the course end first, then every roadbook row, then a plain refresh - Select used to refresh.
class SegmentMenu extends Ui.Menu2 {
  function initialize(rows as Array, destinationName as String?) {
    Menu2.initialize({ :title => "Show segment" });
    addItem(new Ui.MenuItem(
        destinationName == null ? "Course end" : "To " + destinationName, "course end", -1, {}));
    for (var i = 0; i < rows.size(); i++) {
      var row = rows[i] as Dictionary;
      if (row[:courseMeter] == null) {
        continue;
      }
      addItem(new Ui.MenuItem(
          RoadbookView.rowLabel(row), TownTable.formatDistance(row[:distanceMeter] as Number), i, {}));
    }
    addItem(new Ui.MenuItem("Refresh", null, :refresh, {}));
  }
}

class SegmentMenuDelegate extends Ui.Menu2InputDelegate {
  private var view as RoadbookView;

  function initialize(view as RoadbookView) {
    Ui.Menu2InputDelegate.initialize();
    me.view = view;
  }

  function onSelect(item as Ui.MenuItem) as Void {
    var id = item.getId();
    // Replaces the menu with the segment, so Back from there returns to the roadbook.
    Ui.popView(Ui.SLIDE_IMMEDIATE);
    if (id == :refresh) {
      view.refresh();
    } else {
      view.showSegment(id as Number);
    }
  }
}

// An invisible tap target over one roadbook row ([target] = its index) or the header (-1, the
// course end) - see RoadbookView.layTapTargets.
class RowSelectable extends Ui.Selectable {
  var target as Number;

  function initialize(target as Number, top as Number, width as Number, height as Number) {
    Selectable.initialize({
        :locX => 0, :locY => top, :width => width, :height => height,
        :stateDefault => Gfx.COLOR_TRANSPARENT, :stateHighlighted => Gfx.COLOR_TRANSPARENT,
        :stateSelected => Gfx.COLOR_TRANSPARENT, :stateDisabled => Gfx.COLOR_TRANSPARENT });
    me.target = target;
  }
}
