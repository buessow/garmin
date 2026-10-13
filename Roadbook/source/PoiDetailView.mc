import Toybox.Lang;

using Shared.Util;
using Toybox.Graphics as Gfx;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi as Ui;

// One POI in detail, opened from its row in the POI table (or the POI menu on button Edges): its
// opening status and hours on arrival, how far ahead and off the route it is, the riding time and
// the arrival time, with two buttons at the bottom: navigate on the Garmin, or open it in Google
// Maps on the phone. On Edges without a touchscreen Select opens the same two actions as a menu.
// Back returns to the table.
class PoiDetailView extends Ui.View {
  private static const MARGIN = 6;
  private static const NAME_FONT = Gfx.FONT_SYSTEM_SMALL;
  private static const TEXT_FONT = Gfx.FONT_SYSTEM_TINY;
  private static const TIME_FONT = Gfx.FONT_SYSTEM_MEDIUM;
  private static const LABEL_FONT = Gfx.FONT_SYSTEM_XTINY;

  var poi as Dictionary;
  var onFailure as Method;

  function initialize(poi as Dictionary, onFailure as Method) {
    View.initialize();
    me.poi = poi;
    me.onFailure = onFailure;
  }

  function onUpdate(dc as Gfx.Dc) as Void {
    var width = dc.getWidth();
    var height = dc.getHeight();
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);
    dc.clear();
    var y = MARGIN;

    var name = poi[:displayName] != null ? poi[:displayName] as String : poi[:name] as String;
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
    dc.drawText(width / 2, y, NAME_FONT,
        TownTable.truncate(dc, name, NAME_FONT, width - MARGIN * 2), Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(NAME_FONT) + 6;

    // Opening status: the table's symbol, then the words, then the hours on the arrival day.
    var status = poi[:openingStatus];
    if (status != null) {
      var text = TownTable.openingStatusText(status as String);
      var textWidth = dc.getTextWidthInPixels(text, TEXT_FONT);
      var lineHeight = dc.getFontHeight(TEXT_FONT);
      var left = (width - textWidth - 16) / 2;
      TownTable.drawOpeningStatus(dc, left + 6, y + lineHeight / 2, status as String);
      dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
      dc.drawText(left + 16, y, TEXT_FONT, text, Gfx.TEXT_JUSTIFY_LEFT);
      y += lineHeight;
    }
    var hours = poi[:openingHours];
    if (hours != null) {
      dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawText(width / 2, y, TEXT_FONT,
          TownTable.truncate(dc, "hours: " + (hours as String), TEXT_FONT, width - MARGIN * 2),
          Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(TEXT_FONT);
    }
    y += 6;

    // Distance ahead along the route, and how far off it the place is.
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
    var distance = TownTable.formatDistance(poi[:distanceMeter] as Number);
    var offRoute = poi[:offRouteMeter];
    if (offRoute != null) {
      distance += "  +" + TownTable.formatDistance(offRoute as Number) + " off";
    }
    dc.drawText(width / 2, y, TEXT_FONT, distance, Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(TEXT_FONT);

    // Riding time from here (excluding stops) and the arrival clock time.
    var duration = poi[:durationSecond];
    if (duration != null) {
      var second = duration as Number;
      dc.drawText(width / 2, y, TIME_FONT,
          TownTable.formatHoursMinutes(second) + " h   " + TownTable.formatClock(Util.nowSec() + second),
          Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(TIME_FONT);
    }

    drawButtons(dc, width, height);
  }

  // Two buttons side by side at the bottom, each with an invisible selectable over it so the
  // system maps a tap to it - the way the roadbook rows work (see RowSelectable).
  private function drawButtons(dc as Gfx.Dc, width as Number, height as Number) as Void {
    var buttonHeight = dc.getFontHeight(TEXT_FONT) + 16;
    var top = height - MARGIN - buttonHeight;
    var gap = 6;
    var buttonWidth = (width - MARGIN * 2 - gap) / 2;
    var labels = ["Navigate", "Google Maps"];
    var actions = [:garmin, :googleMaps];
    var targets = [] as Array<Ui.Drawable>;
    for (var i = 0; i < 2; i++) {
      var left = MARGIN + i * (buttonWidth + gap);
      dc.setColor(Gfx.COLOR_DK_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.fillRoundedRectangle(left, top, buttonWidth, buttonHeight, 6);
      dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
      dc.drawText(left + buttonWidth / 2, top + buttonHeight / 2, TEXT_FONT, labels[i],
          Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER);
      targets.add(new ActionSelectable(actions[i], left, top, buttonWidth, buttonHeight));
    }
    setLayout(targets);
  }

  function perform(action as Symbol) as Void {
    var actions = new PoiActionMenuDelegate(poi, onFailure);
    if (action == :garmin) {
      actions.navigateOnGarmin();
    } else {
      actions.openGoogleMaps();
    }
  }

  // The actions for this POI - the menu the POI selection used to open directly.
  function openActions() as Void {
    Ui.pushView(new PoiActionMenu(poi), new PoiActionMenuDelegate(poi, onFailure), Ui.SLIDE_UP);
  }
}

// A button on the POI detail screen: [action] is :garmin or :googleMaps.
class ActionSelectable extends Ui.Selectable {
  var action as Symbol;

  function initialize(action as Symbol, left as Number, top as Number, width as Number, height as Number) {
    Selectable.initialize({
        :locX => left, :locY => top, :width => width, :height => height,
        :stateDefault => Gfx.COLOR_TRANSPARENT, :stateHighlighted => Gfx.COLOR_TRANSPARENT,
        :stateSelected => Gfx.COLOR_TRANSPARENT, :stateDisabled => Gfx.COLOR_TRANSPARENT });
    me.action = action;
  }
}

// A tap on a button reaches onSelectable (the touch Edges deliver taps as Select, with the system
// mapping them to the selectable underneath). A Select that no button follows within a moment is a
// real button press - on Edges without a touchscreen - and opens the actions as a menu.
class PoiDetailDelegate extends Ui.BehaviorDelegate {
  private static const SELECT_WAIT_MS = 300;

  private var view as PoiDetailView;
  private var lastActionMs as Number = -1000;
  private var selectPending as Boolean = false;
  private var selectTimer as Timer.Timer = new Timer.Timer();

  function initialize(view as PoiDetailView) {
    Ui.BehaviorDelegate.initialize();
    me.view = view;
  }

  function onSelectable(event as Ui.SelectableEvent) as Boolean {
    var instance = event.getInstance();
    if (!(instance instanceof ActionSelectable) || instance.getState() != :stateSelected) {
      return false;
    }
    instance.setState(:stateDefault);
    selectPending = false;
    selectTimer.stop();
    var now = System.getTimer();
    if (now - lastActionMs >= 500) {
      lastActionMs = now;
      view.perform((instance as ActionSelectable).action);
    }
    return true;
  }

  function onSelect() as Boolean {
    if (System.getTimer() - lastActionMs < 500) {
      return true;
    }
    if (System.getDeviceSettings().isTouchScreen) {
      // Possibly a tap the system is about to hand to a button; not consumed, so it can.
      selectPending = true;
      selectTimer.start(method(:onSelectTimeout), SELECT_WAIT_MS, false);
      return false;
    }
    view.openActions();
    return true;
  }

  function onSelectTimeout() as Void {
    if (selectPending) {
      selectPending = false;
      view.openActions();
    }
  }
}
