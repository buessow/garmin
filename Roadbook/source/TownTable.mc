import Toybox.Lang;

using Shared.Util;
using Toybox.Graphics as Gfx;
using Toybox.System;
using Toybox.Time;

// Renders the town list as a table: name left-aligned, then distance, time-to-go and arrival clock
// time right-aligned. Draws directly from dc dimensions rather than layout XML, since the app spans
// six screen families (240x320 to 480x800) and computing row positions once here is simpler than
// maintaining six near-identical layout.xml files.
//
// A name too wide for its column takes a second line rather than a smaller font, so rows vary in
// height and the draw loop fills the available space instead of working from a fixed row count.
//
// Time-to-go and arrival time share one column, alternating every TIME_TOGGLE_SEC, because giving
// each its own column left too little width for a pass name plus its altitude on the 246px Edges.
// The leading "+" is what tells them apart - "+0:12" is a span, "9:01" is a clock reading - so a
// glance that catches only one of the two still reads correctly.
class TownTable {
  private const MARGIN = 6;
  private const HEADER_FONT = Gfx.FONT_SYSTEM_SMALL;
  private const ROW_FONT = Gfx.FONT_SYSTEM_TINY;
  private const FOOTER_FONT = Gfx.FONT_SYSTEM_XTINY;
  private const DISTANCE_COLUMN_WIDTH = 60;
  // Wide enough for either of the alternating pair ("+1:47", "10:47").
  private const TIME_COLUMN_WIDTH = 46;
  // Slow enough to read at a glance on a bike, quick enough that the other value is never far off.
  static const TIME_TOGGLE_SEC = 3;

  // The heading is the least informative thing on screen - the same word every time - so it is
  // dimmed below the white rows so they keep the eye. Lighter than Gfx.COLOR_LT_GRAY (0xAAAAAA),
  // which was hard to read in sunlight; on a 16bpp Edge a literal shows as is.
  private const TITLE_COLOR = 0xC8C8C8;
  // Teal rather than Gfx.COLOR_BLUE (0x00AAFF), which reads heavy against the black background.
  // There is no teal constant, and these Edges are 16bpp with no fixed palette, so a literal is
  // fine - it is quantised to RGB565, which for a flat UI colour is invisible. Blue is kept a shade
  // above green so a pass can't be taken for the destination's green at a glance, and lighter
  // than the original 0x33CCDD for sunlight, while still clearly not white.
  static const PEAK_COLOR = 0x66DDEE;
  private const STATUS_SYMBOL_WIDTH = 14;
  static const OPEN_COLOR = 0x33CC55;
  static const SOON_COLOR = 0xFF9900;
  static const CLOSED_COLOR = 0xEE3333;

  // Where the last draw put things, so a tap can be mapped back to what it hit (see rowAt): the
  // bottom of the header block (title, course, destination) and [top, bottom, index] per row.
  private var headerBottom as Number = 0;
  private var rowHits as Array = [] as Array;

  function draw(
      dc as Gfx.Dc, towns as Array, course as Dictionary?, destination as Dictionary?,
      statusText as String?, footerText as String?, title as String) as Void {
    var width = dc.getWidth();
    var height = dc.getHeight();

    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);
    dc.clear();

    var y = MARGIN;
    // clear() above leaves white as the foreground; the heading sets its own from here on.
    dc.setColor(TITLE_COLOR, Gfx.COLOR_TRANSPARENT);
    dc.drawText(width / 2, y, HEADER_FONT, title, Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(HEADER_FONT) + 4;

    // Read once for the whole screen rather than per row, so every arrival time drawn - here for
    // the destination, below for the towns/peaks - is anchored to the same instant and alternates
    // between time-to-go and arrival clock in lockstep.
    var nowSec = Util.nowSec();
    var showArrival = showsArrival(nowSec);

    // The uploaded course this list is based on - two lines, name then length/ascent. Drawn
    // before maxRows is computed below so the town list gives up rows for it rather than
    // overflowing the screen.
    if (course != null) {
      dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
      var courseName = course[:name] as String;
      dc.drawText(
          width / 2, y, ROW_FONT,
          truncate(dc, courseName, ROW_FONT, width - MARGIN * 2), Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(ROW_FONT);

      var summary = formatDistance(course[:lengthMeter] as Number);
      var ascentMeter = course[:ascentMeter];
      if (ascentMeter != null) {
        summary += "  " + (ascentMeter as Number) + " m up";
      }
      // The whole course from its start, unlike the per-row times, which count from here - so it
      // gets no "+" and no arrival time, neither of which would mean anything mid-ride. The "h"
      // keeps it from reading as a clock time next to the other two figures.
      var courseSecond = course[:durationSecond];
      if (courseSecond != null) {
        summary += "  " + formatHoursMinutes(courseSecond as Number) + " h";
      }
      dc.drawText(width / 2, y, ROW_FONT, summary, Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(ROW_FONT) + 4;
    }

    // Where the course ends, and how far/long that is from here - drawn here rather than as a row
    // in the list below so it can never be squeezed off-screen by a long list of towns and peaks;
    // the server itself guarantees this field for the same reason. Unlike the course summary
    // above, this is relative to the rider right now, so it gets the same live "+"/arrival-clock
    // toggle as the rows below rather than a plain duration.
    if (destination != null) {
      dc.setColor(Gfx.COLOR_GREEN, Gfx.COLOR_TRANSPARENT);
      var destSuffix = "  " + formatDistance(destination[:distanceMeter] as Number);
      var destSecond = destination[:durationSecond];
      if (destSecond != null) {
        var sec = destSecond as Number;
        destSuffix += "  " +
            (showArrival ? formatClock(nowSec + sec) : "+" + formatHoursMinutes(sec));
      }
      // The name gets truncated, not the suffix - the distance and time are the more useful half
      // of the line when space runs short.
      var destNameWidth =
          width - MARGIN * 2 - dc.getTextWidthInPixels(destSuffix, ROW_FONT);
      var destName = truncate(dc, destination[:name] as String, ROW_FONT, destNameWidth);
      dc.drawText(width / 2, y, ROW_FONT, destName + destSuffix, Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(ROW_FONT) + 4;
    }

    headerBottom = y;
    rowHits = [] as Array;

    if (statusText != null && statusText.length() > 0) {
      dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawText(width / 2, y, ROW_FONT, statusText, Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(ROW_FONT) + 4;
    }

    var footerHeight = footerText != null ? dc.getFontHeight(FOOTER_FONT) + MARGIN : 0;
    var lineHeight = dc.getFontHeight(ROW_FONT);
    var rowHeight = lineHeight + 6;
    // Rows are no longer a fixed height (a wrapped name takes two lines), so the loop below stops
    // when the next row would cross this instead of precomputing a row count.
    var limitY = height - footerHeight - MARGIN;

    // The time column costs name width, so only reserve it when the server actually predicted
    // something: it sends no durations at all for a course uploaded before elevation profiles were
    // kept, and those riders keep the old full-width layout. Scans every town rather than only the
    // ones that fit, so the column doesn't appear and vanish as the visible row count changes.
    var timeWidth = 0;
    for (var i = 0; i < towns.size(); i++) {
      if ((towns[i] as Dictionary)[:durationSecond] != null) {
        timeWidth = TIME_COLUMN_WIDTH;
        break;
      }
    }

    var nameWidth = width - MARGIN * 2 - DISTANCE_COLUMN_WIDTH - timeWidth;
    for (var i = 0; i < towns.size(); i++) {
      var town = towns[i] as Dictionary;
      var larger = town[:larger] == true;
      var peak = town[:peak] == true;
      var name;
      if (peak) {
        // The altitude is the point of a high-point row, and the only label it has when the
        // server couldn't match a named col or summit to it. No unit: a bare number next to a pass
        // name reads as an altitude, and the column is short of width as it is.
        var altitude = "" + (town[:altitudeMeter] as Number);
        var peakName = town[:name];
        name = peakName == null ? altitude : (peakName as String) + " " + altitude;
      } else {
        var displayName = town[:displayName];
        name = displayName == null ? town[:name] as String : displayName as String;
        var offRouteMeter = town[:offRouteMeter];
        if (offRouteMeter != null) {
          name += " (" + formatDistance(offRouteMeter as Number) + " off)";
        }
      }
      if (larger) {
        name = name.toUpper();
      }

      // Wrapping rather than shrinking the font: these are read at a glance while riding, and the
      // time columns leave a peak row like "Grimselpass 2164" too little width on the 246px Edges.
      // The break lands between name and altitude, which is where it reads best anyway.
      // Food POIs get their opening status as a small symbol right after the name, room for which
      // is kept when wrapping.
      var openingStatus = town[:openingStatus];
      var nameX = MARGIN;
      var lines = wrapName(dc, name, openingStatus == null ? nameWidth : nameWidth - STATUS_SYMBOL_WIDTH);
      var thisHeight = lines.size() > 1 ? rowHeight + lineHeight : rowHeight;
      if (y + thisHeight > limitY) {
        break;
      }

      dc.setColor(
          peak ? PEAK_COLOR : (larger ? Gfx.COLOR_YELLOW : Gfx.COLOR_WHITE),
          Gfx.COLOR_TRANSPARENT);
      dc.drawText(nameX, y, ROW_FONT, lines[0], Gfx.TEXT_JUSTIFY_LEFT);
      if (lines.size() > 1) {
        dc.drawText(nameX, y + lineHeight, ROW_FONT, lines[1], Gfx.TEXT_JUSTIFY_LEFT);
      }
      // Distance then time, on the first line of a wrapped row. A row can be missing its duration
      // while others have one, so the distance column keeps its place either way instead of
      // sliding right.
      dc.drawText(
          width - MARGIN - timeWidth, y, ROW_FONT,
          formatDistance(town[:distanceMeter] as Number), Gfx.TEXT_JUSTIFY_RIGHT);
      var durationSecond = town[:durationSecond];
      if (durationSecond != null) {
        var second = durationSecond as Number;
        dc.drawText(
            width - MARGIN, y, ROW_FONT,
            showArrival ? formatClock(nowSec + second) : "+" + formatHoursMinutes(second),
            Gfx.TEXT_JUSTIFY_RIGHT);
      }
      if (openingStatus != null) {
        var last = lines.size() - 1;
        drawOpeningStatus(
            dc, nameX + dc.getTextWidthInPixels(lines[last], ROW_FONT) + STATUS_SYMBOL_WIDTH / 2 + 1,
            y + lineHeight * last + lineHeight / 2, openingStatus as String);
      }
      rowHits.add([y, y + thisHeight, i]);
      y += thisHeight;
    }

    if (footerText != null) {
      dc.setColor(Gfx.COLOR_DK_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawText(
          width / 2, height - footerHeight, FOOTER_FONT, footerText, Gfx.TEXT_JUSTIFY_CENTER);
    }
  }

  // One line when the name fits, two when it doesn't - split at the last space that still fits, so
  // "Grimselpass 2164" breaks into "Grimselpass" / "2164". Falls back to truncating when there
  // is no usable space (a single long word, or a first word already too wide).
  private function wrapName(dc as Gfx.Dc, text as String, maxWidth as Number) as Array<String> {
    if (dc.getTextWidthInPixels(text, ROW_FONT) <= maxWidth) {
      return [text];
    }
    var split = lastSpaceThatFits(dc, text, maxWidth);
    if (split < 0) {
      return [truncate(dc, text, ROW_FONT, maxWidth)];
    }
    return [
        text.substring(0, split) as String,
        truncate(dc, text.substring(split + 1, text.length()) as String, ROW_FONT, maxWidth)];
  }

  // Index of the last space whose preceding text still fits, or -1. Prefixes only get wider, so the
  // scan can stop at the first space that doesn't fit.
  private function lastSpaceThatFits(
      dc as Gfx.Dc, text as String, maxWidth as Number) as Number {
    var best = -1;
    for (var i = 0; i < text.length(); i++) {
      if (!(text.substring(i, i + 1) as String).equals(" ")) {
        continue;
      }
      if (dc.getTextWidthInPixels(text.substring(0, i) as String, ROW_FONT) > maxWidth) {
        break;
      }
      best = i;
    }
    return best;
  }

  // The last draw's tap areas as [top, bottom, target]: the header (target -1, the course end)
  // and each visible row (target = its index). RoadbookView lays selectables over them.
  function tapAreas() as Array {
    var areas = [[0, headerBottom, -1]] as Array;
    for (var i = 0; i < rowHits.size(); i++) {
      areas.add(rowHits[i]);
    }
    return areas;
  }

  // What a tap at screen height [y] hit in the last drawn table: -1 for the header (title, course,
  // destination), a row's index into the towns array, or null for neither.
  function rowAt(y as Number) as Number? {
    if (y < headerBottom) {
      return -1;
    }
    for (var i = 0; i < rowHits.size(); i++) {
      var hit = rowHits[i] as Array<Number>;
      if (y >= hit[0] && y < hit[1]) {
        return hit[2];
      }
    }
    return null;
  }

  // Open at arrival: filled green dot; closing soon: orange ring with a dot; opening soon: green
  // ring; closed: filled red dot; unknown: a grey "?". Shapes as well as colours, so the states
  // stay apart in sunlight or for a rider who can't tell red from green.
  static function drawOpeningStatus(dc as Gfx.Dc, x as Number, y as Number, status as String) as Void {
    var r = 5;
    dc.setPenWidth(2);
    if (status.equals("open")) {
      dc.setColor(OPEN_COLOR, Gfx.COLOR_TRANSPARENT);
      dc.fillCircle(x, y, r);
    } else if (status.equals("closing_soon")) {
      dc.setColor(SOON_COLOR, Gfx.COLOR_TRANSPARENT);
      dc.drawCircle(x, y, r);
      dc.fillCircle(x, y, 2);
    } else if (status.equals("opening_soon")) {
      dc.setColor(OPEN_COLOR, Gfx.COLOR_TRANSPARENT);
      dc.drawCircle(x, y, r);
    } else if (status.equals("closed")) {
      dc.setColor(CLOSED_COLOR, Gfx.COLOR_TRANSPARENT);
      dc.fillCircle(x, y, r);
    } else {
      dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawText(x, y, Gfx.FONT_SYSTEM_XTINY, "?", Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER);
    }
    dc.setPenWidth(1);
  }

  // The opening status as words, for the POI selection menu.
  static function openingStatusText(status as String) as String {
    if (status.equals("open")) { return "open"; }
    if (status.equals("closing_soon")) { return "closes soon"; }
    if (status.equals("opening_soon")) { return "opens soon"; }
    if (status.equals("closed")) { return "closed"; }
    return "hours unknown";
  }

  static function truncate(
      dc as Gfx.Dc, text as String, font as Gfx.FontType, maxWidth as Number) as String {
    if (dc.getTextWidthInPixels(text, font) <= maxWidth) {
      return text;
    }
    var truncated = text;
    while (truncated.length() > 1 &&
        dc.getTextWidthInPixels(truncated + "…", font) > maxWidth) {
      truncated = truncated.substring(0, truncated.length() - 1) as String;
    }
    return truncated + "…";
  }

  // Which half of the pair is showing. Derived from the clock rather than a counter, so TownTable
  // keeps no state and RoadbookView can spot the flip with the same call.
  static function showsArrival(nowSec as Number) as Boolean {
    return (nowSec / TIME_TOGGLE_SEC) % 2 == 0;
  }

  // Always H:MM, never "48 min": the minutes form is ambiguous once a "+" marks it as a span, and
  // H:MM lines the time-to-go column up digit-for-digit with the arrival clock beside it.
  static function formatHoursMinutes(second as Number) as String {
    var minute = (second + 30) / 60;
    return (minute / 60) + ":" + (minute % 60).format("%02d");
  }

  // Device-local wall clock, honouring the watch's 12/24-hour setting. Arrival is computed from
  // "now" rather than from when the server answered, so it stays consistent with the "+" span next
  // to it and reads as "when you get there if you set off now" while the rider is stopped.
  // Also used by PoiNavigationMenu.
  static function formatClock(epochSec as Number) as String {
    var info = Time.Gregorian.info(new Time.Moment(epochSec), Time.FORMAT_SHORT);
    var hour = info.hour;
    if (!System.getDeviceSettings().is24Hour) {
      hour = hour % 12;
      if (hour == 0) {
        hour = 12;
      }
    }
    return hour + ":" + info.min.format("%02d");
  }

  static function formatDistance(distanceMeter as Number) as String {
    if (distanceMeter < 1000) {
      return distanceMeter + " m";
    }
    return (distanceMeter / 1000.0).format("%.1f") + " km";
  }
}
