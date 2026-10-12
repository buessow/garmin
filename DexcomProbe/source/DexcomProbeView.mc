import Toybox.Lang;

using Toybox.Graphics as Gfx;
using Toybox.WatchUi as Ui;

// Everything the link saw, on one scrolling screen: the state machine at the top, whatever the
// transmitter has told us in the middle, and the raw byte log below. Drawn from dc dimensions
// rather than a layout because this is a debugging surface, not a product screen.
class DexcomProbeView extends Ui.View {
  private const MARGIN = 4;
  private const HEAD_FONT = Gfx.FONT_SYSTEM_TINY;
  private const LOG_FONT = Gfx.FONT_SYSTEM_XTINY;
  private const FOOTER_FONT = Gfx.FONT_SYSTEM_XTINY;

  private var link as DexcomLink;
  // First visible log line, moved by up/down so a long exchange can be read on a small screen.
  var scroll as Number = 0;

  function initialize(link as DexcomLink) {
    View.initialize();
    me.link = link;
  }

  function onUpdate(dc as Gfx.Dc) as Void {
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);
    dc.clear();
    var w = dc.getWidth();
    var y = MARGIN;

    // State first: it is the thing you look at to know whether the run is progressing or stuck.
    dc.setColor(stateColor(), Gfx.COLOR_TRANSPARENT);
    dc.drawText(w / 2, y, HEAD_FONT, link.stateName(), Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(HEAD_FONT);

    dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
    var dev = link.deviceName == null ? "no device" : link.deviceName as String;
    if (link.rssi != null) {
      dev += "  " + link.rssi + "dBm";
    }
    dev += link.bonded ? "  BONDED" : "  unbonded";
    var pin = link.pinned();
    if (pin != null) {
      dev += "  [" + pin + "]";
    }
    dc.drawText(w / 2, y, LOG_FONT, dev, Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(LOG_FONT);

    // Decoded glucose, when a 0x4e frame has actually arrived. Drawn field by field rather than
    // summarised - the point of the app is seeing every value the transmitter sent.
    var g = link.glucose;
    if (g != null) {
      dc.setColor(Gfx.COLOR_GREEN, Gfx.COLOR_TRANSPARENT);
      dc.drawText(
          w / 2, y, LOG_FONT, "mg/dL " + g.glucose + (g.displayOnly ? " (disp)" : ""),
          Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(LOG_FONT);
      dc.drawText(
          w / 2, y, LOG_FONT,
          "trend " + g.trend + "  state " + g.state + "  age " + g.ageSec + "s",
          Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(LOG_FONT);
      dc.drawText(
          w / 2, y, LOG_FONT, "seq " + g.sequence + "  clk " + g.clock + "  st " + g.statusRaw,
          Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(LOG_FONT);
    }

    var err = link.lastError;
    if (err != null) {
      dc.setColor(Gfx.COLOR_RED, Gfx.COLOR_TRANSPARENT);
      dc.drawText(w / 2, y, LOG_FONT, err, Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(LOG_FONT);
    }

    // Controls spelled out: this is a debug screen, and "hold UP to forget" is not something
    // anyone guesses. Only shown while there is nothing connected, so it does not eat log space
    // once the interesting part starts.
    if (link.state == DexcomLink.SCANNING || link.state == DexcomLink.CHOOSING
        || link.state == DexcomLink.FAILED) {
      dc.setColor(Gfx.COLOR_DK_GRAY, Gfx.COLOR_TRANSPARENT);
      dc.drawText(
          w / 2, y, FOOTER_FONT, "START=connect to one  hold UP=meter", Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(FOOTER_FONT);
    }

    // Meter mode: every DXCM* in range with its live signal, strongest first. Hold the watch
    // against your own sensor and the one that jumps is yours.
    if (link.scanOnly) {
      var names = link.candidatesByRssi();
      dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
      for (var i = 0; i < names.size() && i < 6; i++) {
        var nm = names[i];
        dc.drawText(
            MARGIN, y, LOG_FONT, nm + "  " + link.lastRssiOf(nm) + " (best " + link.rssiOf(nm) + ")",
            Gfx.TEXT_JUSTIFY_LEFT);
        y += dc.getFontHeight(LOG_FONT);
      }
      if (names.size() == 0) {
        dc.setColor(Gfx.COLOR_LT_GRAY, Gfx.COLOR_TRANSPARENT);
        dc.drawText(w / 2, y, LOG_FONT, "scanning...", Gfx.TEXT_JUSTIFY_CENTER);
        y += dc.getFontHeight(LOG_FONT);
      }
    }

    y += 2;
    dc.setColor(Gfx.COLOR_DK_GRAY, Gfx.COLOR_TRANSPARENT);
    dc.drawLine(0, y, w, y);
    y += 2;

    // The log, newest first, clipped to what is left of the screen.
    var lineH = dc.getFontHeight(LOG_FONT);
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
    var i = scroll;
    while (i < link.log.size() && y + lineH <= dc.getHeight()) {
      dc.drawText(MARGIN, y, LOG_FONT, link.log[i], Gfx.TEXT_JUSTIFY_LEFT);
      y += lineH;
      i++;
    }
  }

  private function stateColor() as Number {
    if (link.state == DexcomLink.FAILED) {
      return Gfx.COLOR_RED;
    }
    // The expected end of the run is not a failure, so it gets its own colour rather than red.
    if (link.state == DexcomLink.NO_KEY || link.state == DexcomLink.AUTH_CHALLENGED) {
      return Gfx.COLOR_YELLOW;
    }
    return 0x33CCDD;
  }
}

// Up/down scroll the log; select restarts the run, which is the usual thing to want after it
// stalls or the transmitter wanders off.
class DexcomProbeDelegate extends Ui.BehaviorDelegate {
  private var view as DexcomProbeView;
  private var link as DexcomLink;

  function initialize(view as DexcomProbeView, link as DexcomLink) {
    BehaviorDelegate.initialize();
    me.view = view;
    me.link = link;
  }

  function onNextPage() as Boolean {
    if (view.scroll < link.log.size() - 1) {
      view.scroll++;
      Ui.requestUpdate();
    }
    return true;
  }

  function onPreviousPage() as Boolean {
    if (view.scroll > 0) {
      view.scroll--;
      Ui.requestUpdate();
    }
    return true;
  }

  function onSelect() as Boolean {
    if (link.candidates().size() > 0) {
      var names = link.candidatesByRssi();
      var menu = new Ui.Menu2({ :title => "Which sensor?" });
      for (var i = 0; i < names.size(); i++) {
        menu.addItem(new Ui.MenuItem(
            names[i], link.rssiOf(names[i]) + " dBm", names[i], {}));
      }
      Ui.pushView(menu, new SensorPickDelegate(link), Ui.SLIDE_UP);
      return true;
    }
    link.stop();
    link.start();
    view.scroll = 0;
    Ui.requestUpdate();
    return true;
  }

  // Forgets the remembered sensor and starts over - the way back if the wrong one was picked.
  function onMenu() as Boolean {
    link.forgetSensor();
    link.stop();
    link.start();
    view.scroll = 0;
    Ui.requestUpdate();
    return true;
  }
}


// Picks which of the nearby sensors to talk to. An expired sensor and a neighbour's both advertise
// as DXCM*, so the strongest signal is not reliably the right one - the rider decides, and
// DexcomLink stores the answer.
class SensorPickDelegate extends Ui.Menu2InputDelegate {
  private var link as DexcomLink;

  function initialize(link as DexcomLink) {
    Menu2InputDelegate.initialize();
    me.link = link;
  }

  function onSelect(item as Ui.MenuItem) as Void {
    link.connectTo(item.getId() as String, true);   // an explicit pick is what gets remembered
    Ui.popView(Ui.SLIDE_DOWN);
  }

  function onBack() as Void {
    Ui.popView(Ui.SLIDE_DOWN);
  }
}
