import Toybox.Lang;

using Toybox.Application;
using Toybox.WatchUi as Ui;

class P256BenchApp extends Application.AppBase {
  function initialize() { AppBase.initialize(); }

  // Operands and expected product in Montgomery form, generated with Python big integers so the
  // app can prove the arithmetic before it reports a time for it.
  function getInitialView() as [ Ui.Views ] or [ Ui.Views, Ui.InputDelegates ] {
    return [ new BenchView(
        [0x927d735l, 0x176ea84al, 0x14aca66bl, 0x451c3f2l, 0x2e92596l, 0x3273744l, 0x1eefb415l, 0xdae0a45l, 0xf22d0dl],
        [0x53f6625l, 0x18bf98acl, 0x1e61cbbal, 0x119db515l, 0x3036dc2l, 0xb20bedfl, 0x18164087l, 0x14568b4dl, 0x6ac520l],
        [0x8d07f3fl, 0x1a6c61b9l, 0x1c1c3658l, 0x13238a35l, 0x540c51fl, 0x152f44del, 0x507cc88l, 0xa5eacb1l, 0x7dc700l]) ];
  }
}
