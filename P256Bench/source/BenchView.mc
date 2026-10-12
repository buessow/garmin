import Toybox.Lang;

using Toybox.Graphics as Gfx;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi as Ui;

// Times P-256 Montgomery multiplication on the watch itself. Every figure so far has come from the
// simulator on a desktop CPU, which is the wrong machine to judge feasibility on.
//
// Self-calibrating rather than a fixed iteration count. Connect IQ kills any function that runs
// too long ("Watchdog Tripped"); measured in the simulator that budget is around 50ms, and if it
// is wall-clock then a slower watch trips at proportionally fewer operations. So the first tick
// times a single multiply, and every tick after that runs however many fit in TARGET_MS - which
// works out on whatever hardware it lands on instead of guessing.
class BenchView extends Ui.View {

  // Deliberately well under the ~50ms seen in the simulator, since the real budget here is unknown
  // and overshooting kills the app rather than producing a slow result.
  private const TARGET_MS = 30;
  private const BATCHES = 12;

  private var timer as Timer.Timer = new Timer.Timer();
  private var lines as Array<String> = ["calibrating..."] as Array<String>;
  private var a as Array<Long>;
  private var b as Array<Long>;
  private var out as Array<Long>;
  private var correct as Boolean = false;

  private var batch as Number = 1;       // multiplies per tick, set after the first measurement
  // Separate flag rather than inferring from batch: on a watch slow enough that the computed batch
  // is itself 1, testing `batch == 1` re-calibrates forever and the run never starts.
  private var calibrated as Boolean = false;
  private var calMs as Number = 0;
  private var doneBatches as Number = 0;
  private var totalMuls as Number = 0;
  private var totalMs as Number = 0;

  function initialize(
      xm as Array<Long>, ym as Array<Long>, want as Array<Long>) {
    View.initialize();
    a = xm;
    b = ym;
    out = new [9] as Array<Long>;
    // One multiply, checked against a vector generated with Python big integers - a timing for
    // arithmetic that is quietly wrong would be worthless.
    P256.montMul(a, b, out);
    correct = true;
    for (var i = 0; i < 9; i++) {
      if (out[i] != want[i]) { correct = false; }
    }
  }

  function onShow() as Void {
    timer.start(method(:onTick), 120, true);
  }

  function onHide() as Void {
    timer.stop();
  }

  function onTick() as Void {
    if (doneBatches >= BATCHES) {
      timer.stop();
      report();
      return;
    }

    var t0 = System.getTimer();
    for (var i = 0; i < batch; i++) {
      P256.montMul(a, b, out);
    }
    var ms = System.getTimer() - t0;

    if (!calibrated) {
      // Calibration tick: size the real batch from this one measurement, then start over so the
      // single slow first call does not skew the average.
      calMs = ms;
      var per = ms < 1 ? 0.5 : ms * 1.0;
      batch = (TARGET_MS / per).toNumber();
      if (batch < 1) { batch = 1; }
      if (batch > 400) { batch = 400; }
      calibrated = true;
      lines = ["cal " + ms + "ms/mul, batch " + batch] as Array<String>;
      Ui.requestUpdate();
      return;
    }

    totalMuls += batch;
    totalMs += ms;
    doneBatches++;
    lines = ["measuring " + doneBatches + "/" + BATCHES,
             "cal " + calMs + "ms/mul"] as Array<String>;
    Ui.requestUpdate();
  }

  private function report() as Void {
    var res = [] as Array<String>;
    res.add(correct ? "montMul CORRECT" : "montMul WRONG");
    if (totalMuls == 0 || totalMs == 0) {
      res.add("too fast to time");
      lines = res;
      Ui.requestUpdate();
      return;
    }
    var per = totalMs * 1000.0 / totalMuls;          // microseconds per multiply
    res.add("montMul " + per.format("%.0f") + " us");
    res.add("batch " + batch + "  cal " + calMs + "ms");

    // Jacobian scalar multiplication with a 4-bit window: ~256 doublings (8 field muls) plus ~64
    // additions (12 each) is about 2816 multiplies.
    var scalar = per * 2816 / 1000.0;
    res.add("scalar " + scalar.format("%.0f") + " ms");
    // EC-JPAKE: roughly 4 fixed-base (taken at 0.6x for a split scalar) and 6 variable-base.
    res.add("EC-JPAKE " + ((4 * scalar * 0.6 + 6 * scalar) / 1000.0).format("%.1f") + " s");
    // How many watchdog-bounded callbacks a handshake would need.
    res.add("chunks " + ((4 * 0.6 + 6) * 2816 / (TARGET_MS * 1000.0 / per)).format("%.0f"));
    res.add(System.getDeviceSettings().partNumber);
    lines = res;
    Ui.requestUpdate();
  }

  function onUpdate(dc as Gfx.Dc) as Void {
    dc.setColor(Gfx.COLOR_WHITE, Gfx.COLOR_BLACK);
    dc.clear();
    var y = 12;
    dc.drawText(
        dc.getWidth() / 2, y, Gfx.FONT_SYSTEM_TINY, "P-256 bench", Gfx.TEXT_JUSTIFY_CENTER);
    y += dc.getFontHeight(Gfx.FONT_SYSTEM_TINY) + 4;
    var f = Gfx.FONT_SYSTEM_XTINY;
    for (var i = 0; i < lines.size(); i++) {
      dc.setColor(
          lines[i].find("WRONG") != null ? Gfx.COLOR_RED : Gfx.COLOR_WHITE, Gfx.COLOR_TRANSPARENT);
      dc.drawText(dc.getWidth() / 2, y, f, lines[i], Gfx.TEXT_JUSTIFY_CENTER);
      y += dc.getFontHeight(f);
    }
  }
}
