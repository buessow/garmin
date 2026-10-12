import Toybox.Lang;

using Toybox.Application;
using Toybox.Timer;
using Toybox.WatchUi as Ui;

class DexcomProbeApp extends Application.AppBase {
  private var link as DexcomLink?;
  private var view as DexcomProbeView?;
  // The BLE callbacks land whenever the stack feels like it; a slow repaint keeps the screen
  // honest without a requestUpdate() on every single byte.
  private var timer as Timer.Timer = new Timer.Timer();

  function initialize() {
    AppBase.initialize();
  }

  function onStart(state as Dictionary?) as Void {
  }

  function onStop(state as Dictionary?) as Void {
    timer.stop();
    var l = link;
    if (l != null) {
      l.stop();
    }
  }

  function getInitialView() as [ Ui.Views ] or [ Ui.Views, Ui.InputDelegates ] {
    var l = new DexcomLink();
    var v = new DexcomProbeView(l);
    link = l;
    view = v;
    l.start();
    timer.start(method(:onTick), 1000, true);
    return [ v, new DexcomProbeDelegate(v, l) ];
  }

  function onTick() as Void {
    Ui.requestUpdate();
  }
}
