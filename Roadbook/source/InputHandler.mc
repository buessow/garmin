import Toybox.Lang;

using Shared.Log;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi as Ui;

// Overrides the BehaviorDelegate *behaviours* rather than raw keys: edge1030 has no enter key at
// all (only start/lap/menu/esc) and edge530 is button-only with no touchscreen, so neither
// onSelect nor onTap alone covers every target - together they do. onMenu opens the roadbook's
// POI/settings menu; while a POI category is showing, Back returns to the ordinary roadbook.
//
// A tap on a town/pass row opens its segment, a tap on the header the segment to the course end.
// On touch Edges a tap can arrive as Select - with no position, and possibly before the finger has
// even lifted - so on those Select waits briefly for the touch's own position (onRelease/onTap)
// and only opens the segment menu when none comes, i.e. for a real button press.
class InputHandler extends Ui.BehaviorDelegate {
  private static const TAG = "InputHandler";
  // How long a touch position stays the explanation for a Select/tap arriving around it.
  private static const TOUCH_WINDOW_MS = 1000;
  // How long a Select on a touch Edge waits for the touch position before it counts as a button.
  private static const SELECT_WAIT_MS = 300;

  private var view as RoadbookView;
  private var touchY as Number? = null;
  private var touchMs as Number = 0;
  // When a touch was last acted on, so a touch delivered as both Select and tap acts only once.
  private var touchHandledMs as Number = -TOUCH_WINDOW_MS;
  private var selectPending as Boolean = false;
  private var selectTimer as Timer.Timer = new Timer.Timer();

  function initialize(view as RoadbookView) {
    Ui.BehaviorDelegate.initialize();
    me.view = view;
  }

  function onSelect() as Boolean {
    var now = System.getTimer();
    Log.i(TAG, "onSelect");
    if (now - touchHandledMs < TOUCH_WINDOW_MS) {
      return true;
    }
    var y = touchY;
    if (y != null && now - touchMs < TOUCH_WINDOW_MS) {
      return onTouch(y);
    }
    if (System.getDeviceSettings().isTouchScreen) {
      // Possibly a tap the system is about to hand to the selectable under the finger
      // (onSelectable) or follow with its position - see the class comment. Not consumed, like
      // GlucoseWidget's onSelect: consuming it here can keep the tap from reaching the selectable.
      selectPending = true;
      selectTimer.start(method(:onSelectTimeout), SELECT_WAIT_MS, false);
      return false;
    }
    return onButton();
  }

  function onSelectTimeout() as Void {
    if (!selectPending) {
      return;
    }
    selectPending = false;
    Log.i(TAG, "select without a touch position: button");
    onButton();
  }

  // Not consumed: a release is followed by the tap/Select behaviour, which acts on this position.
  // Acts on it itself only when a Select already arrived and is waiting for it.
  function onRelease(clickEvent as Ui.ClickEvent) as Boolean {
    var y = clickEvent.getCoordinates()[1];
    Log.i(TAG, "onRelease y=" + y);
    touchY = y;
    touchMs = System.getTimer();
    if (selectPending) {
      selectPending = false;
      selectTimer.stop();
      return onTouch(y);
    }
    return false;
  }

  function onTap(clickEvent as Ui.ClickEvent) as Boolean {
    var y = clickEvent.getCoordinates()[1];
    Log.i(TAG, "onTap y=" + y);
    if (selectPending) {
      selectPending = false;
      selectTimer.stop();
    }
    if (System.getTimer() - touchHandledMs < TOUCH_WINDOW_MS) {
      return true;
    }
    return onTouch(y);
  }

  // A tap on a row or the header, already mapped to it by the system (see RowSelectable). Acts
  // once the selectable is selected, i.e. on the tap itself rather than on a highlight.
  function onSelectable(event as Ui.SelectableEvent) as Boolean {
    var instance = event.getInstance();
    if (!(instance instanceof RowSelectable) || instance.getState() != :stateSelected) {
      return false;
    }
    Log.i(TAG, "onSelectable target=" + (instance as RowSelectable).target);
    instance.setState(:stateDefault);
    selectPending = false;
    selectTimer.stop();
    touchHandledMs = System.getTimer();
    if (view.startImportedCourse()) {
      return true;
    }
    view.showSegment((instance as RowSelectable).target);
    return true;
  }

  // Checked before the POI menu, and before refresh, because right after a download the status line
  // reads "select to start course" - so for that one press Select has to mean what it says, on a
  // POI screen as much as on the roadbook. The offer is one-shot, so the next press goes back to
  // opening the POI menu or refreshing as usual.
  private function onTouch(y as Number) as Boolean {
    touchHandledMs = System.getTimer();
    touchY = null;
    if (view.startImportedCourse()) {
      return true;
    }
    if (view.openPoiNavigationMenu()) {
      return true;
    }
    var target = view.segmentTargetAt(y);
    if (target != null) {
      view.showSegment(target);
      return true;
    }
    view.refresh();
    return true;
  }

  // A real Select button: no position, so the segments come from a menu.
  private function onButton() as Boolean {
    if (view.startImportedCourse()) {
      return true;
    }
    if (view.openPoiNavigationMenu()) {
      return true;
    }
    view.openSegmentMenu();
    return true;
  }

  function onMenu() as Boolean {
    var menu = new RoadbookMenu();
    Ui.pushView(menu, new RoadbookMenuDelegate(view), Ui.SLIDE_UP);
    return true;
  }

  function onBack() as Boolean {
    return view.showRoadbook();
  }
}
