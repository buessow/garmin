import Toybox.Lang;

using Toybox.BluetoothLowEnergy as Ble;
using Toybox.Application.Storage;
using Toybox.Application.Properties;
using Toybox.Cryptography;
using Toybox.System;
using Toybox.Time;
using Toybox.Timer;

// Drives one G7 connection attempt and records everything it sees, so the screen can show what the
// BLE stack actually did rather than a summary. Every transition and every byte in or out is
// appended to a bounded log.
//
// The run deliberately stops at AUTH_CHALLENGED. Answering the challenge needs a key derived from
// the transmitter id, and for a G7 that derivation is not public: xdrip hands the whole
// conversation to a downloaded binary (see DexcomProtocol). What this proves instead is everything
// on the Garmin side - that a fenix7 can bond, that the G7 accepts the alternate slot, and what
// the transmitter actually replies.
class DexcomLink extends Ble.BleDelegate {

  enum State {
    IDLE,
    SCANNING,
    CHOOSING,
    FOUND,
    CONNECTING,
    CONNECTED,
    BONDING,
    DISCOVERED,
    SUBSCRIBING,
    AUTH_SENT,
    AUTH_CHALLENGED,
    NO_KEY,           // challenge arrived, but the response cannot be computed - expected end
    FAILED
  }

  var state as State = IDLE;
  var log as Array<String> = [] as Array<String>;
  var deviceName as String? = null;
  var rssi as Number? = null;
  var bonded as Boolean = false;
  var glucose as DexcomProtocol.Glucose? = null;
  var lastError as String? = null;

  private var device as Ble.Device? = null;
  // Every DXCM* seen during the scan window. An expired sensor still advertises, and a
  // neighbour's does too, so connecting to whichever appears first is wrong - the rider picks,
  // and the pick is remembered.
  //
  // Two maps on purpose: the ScanResult kept is the *latest* (a fresh one is what pairDevice
  // wants), while the RSSI kept is the *best* seen, because a single late reading is a poor
  // signal-strength estimate and it is what the picker sorts on.
  private var seen as Dictionary = {};
  private var bestRssi as Dictionary = {};
  private var picking as Boolean = false;
  // Starts as a signal meter rather than a connector. Which of the five-odd DXCM* in range is
  // actually on your arm is the question everything else depends on, and auto-connecting to
  // whichever advertises first gets in the way of answering it. START picks one and connects.
  var scanOnly as Boolean = true;
  // Latest reading per name, as opposed to bestRssi - moving the watch toward the sensor should
  // show up immediately, and a best-ever value would not fall again.
  private var lastRssi as Dictionary = {};
  private var retryTimer as Timer.Timer = new Timer.Timer();
  // pairDevice() starts an open-ended search: if the sensor never becomes connectable,
  // onConnectedStateChanged simply never fires and the app sits in CONNECTING forever. Observed
  // wedged for 7 minutes. This bounds it.
  private var connectTimer as Timer.Timer = new Timer.Timer();
  private const CONNECT_TIMEOUT_MS = 20000;
  private var token as ByteArray? = null;
  private var scanSeen as Number = 0;

  private const MAX_LOG = 40;
  // The extracted sharedKey was negotiated by Juggluco on the standard slot (0x02). If the sensor
  // binds the key to the slot it was made on, the watch must present on that same slot to reuse it.
  // Flip to DexcomProtocol.SLOT_ALTERNATE to try coexistence once standard is proven.
  private const AUTH_SLOT = DexcomProtocol.SLOT_STANDARD;
  // Two separate questions, previously conflated into one flag.
  //
  // Bonding *during pairing* (CONNECTION_STRATEGY_SECURE_PAIR_BOND) demands security before a
  // single GATT operation has happened. The G7 does not grant it then, and a pairing that never
  // completes is what the 20s connect timeouts were.
  //
  // Bonding *after the auth exchange starts* is the real flow: in the working case Android
  // prompts to pair and the sensor then appears in the Bluetooth list, while the failing
  // second-client case reaches "connected" and is never asked at all. That is the same point
  // xdrip calls bondNow() from - inside the Authentication indication handler.
  private const BOND_AT_PAIRING = false;
  private const BOND_AFTER_CHALLENGE = true;

  function initialize() {
    BleDelegate.initialize();
  }

  function stateName() as String {
    switch (state) {
      case IDLE: return "IDLE";
      case SCANNING: return "SCANNING";
      case CHOOSING: return "PICK A SENSOR";
      case FOUND: return "FOUND";
      case CONNECTING: return "CONNECTING";
      case CONNECTED: return "CONNECTED";
      case BONDING: return "BONDING";
      case DISCOVERED: return "DISCOVERED";
      case SUBSCRIBING: return "SUBSCRIBING";
      case AUTH_SENT: return "AUTH_SENT";
      case AUTH_CHALLENGED: return "AUTH_CHALLENGED";
      case NO_KEY: return "NO_KEY (expected)";
      case FAILED: return "FAILED";
    }
    return "?";
  }

  // Newest first, so the screen shows what just happened without scrolling.
  //
  // Also println'd: on a device Connect IQ writes that to GARMIN/APPS/LOGS/<AppName>.TXT, so the
  // whole exchange survives a crash and can be read off the watch afterwards. The on-screen copy
  // is capped at MAX_LOG lines and dies with the app, which is no use for a BLE trace.
  private function add(line as String) as Void {
    var t = System.getClockTime();
    var stamped = t.hour.format("%02d") + ":" + t.min.format("%02d") + ":" + t.sec.format("%02d")
        + " " + line;
    System.println(stamped);
    log = ([stamped] as Array<String>).addAll(log);
    if (log.size() > MAX_LOG) {
      log = log.slice(0, MAX_LOG) as Array<String>;
    }
  }

  private function go(s as State, line as String) as Void {
    state = s;
    add(stateName() + " " + line);
  }

  function start() as Void {
    try {
      Ble.setDelegate(self);
      registerProfile();
      // Ask for a bonded link up front. Without this the G7's protected characteristics are
      // unreadable; this constant is why the app needs SDK 5.1.0 and a recent watch.
      // DEFAULT, not SECURE_PAIR_BOND. Evidence that the G7 does not bond at all: xdrip reaches
      // "connected" while Android never prompts to pair and the sensor never appears in the
      // Bluetooth settings list - both of which an unbonded GATT link explains exactly. Asking
      // for a bond as part of pairing therefore demands something the sensor will not do, and a
      // connection that never completes (the 20s timeouts) is what that looks like.
      if (Ble has :setConnectionStrategy) {
        if (BOND_AT_PAIRING) {
          Ble.setConnectionStrategy(Ble.CONNECTION_STRATEGY_SECURE_PAIR_BOND);
          add("connection strategy = secure pair+bond");
        } else {
          Ble.setConnectionStrategy(Ble.CONNECTION_STRATEGY_DEFAULT);
          add("connection strategy = default (no bonding)");
        }
      } else {
        add("setConnectionStrategy unavailable - plain pairing");
      }
      Ble.setScanState(Ble.SCAN_STATE_SCANNING);
      go(SCANNING, "looking for " + DexcomProtocol.NAME_PREFIX + "*");
    } catch (e) {
      fail("start: " + e.getErrorMessage());
    }
  }

  function stop() as Void {
    try {
      connectTimer.stop();
      retryTimer.stop();
      Ble.setScanState(Ble.SCAN_STATE_OFF);
      releaseDevice();
    } catch (e) {
      // Shutting down; nothing useful left to report.
    }
  }

  private function fail(msg as String) as Void {
    lastError = msg;
    go(FAILED, msg);
  }

  // Ble.Status as a name. The one that matters is anything auth-related: it would mean the G7 is
  // refusing an unbonded link, which is the difference between "bond first" and "no bond needed".
  // AES-128-ECB over the challenge repeated twice; the first 8 bytes are the answer.
  // encrypt8AES: data(8) repeated to 16, AES-128-ECB, first 8 bytes. Same on both sides of the
  // Dexcom challenge-response.
  private function encrypt8(key as ByteArray, data8 as ByteArray) as ByteArray? {
    try {
      var block = []b;
      block.addAll(data8);
      block.addAll(data8);
      var cipher = new Cryptography.Cipher({
          :algorithm => Cryptography.CIPHER_AES128,
          :mode => Cryptography.MODE_ECB,
          :key => key });
      var out = cipher.encrypt(block);
      return out.slice(0, 8) as ByteArray;
    } catch (e) {
      add("encrypt8 failed: " + e.getErrorMessage());
      return null;
    }
  }

  private function statusName(st as Ble.Status) as String {
    if (st == Ble.STATUS_SUCCESS) { return "OK"; }
    if (st == Ble.STATUS_WRITE_FAIL) { return "WRITE_FAIL"; }
    if (st == Ble.STATUS_READ_FAIL) { return "READ_FAIL"; }
    return "status " + st;
  }

  private function uuid(s as String) as Ble.Uuid {
    return Ble.stringToUuid(s);
  }

  private function registerProfile() as Void {
    // Only characteristics listed here are discoverable later - getCharacteristic() returns null
    // for anything not registered, so the CCCD of each notifying characteristic has to be declared
    // too or the subscribe step has nothing to write to.
    var cccd = Ble.cccdUuid();
    Ble.registerProfile({
        :uuid => uuid(DexcomProtocol.CGM_SERVICE),
        :characteristics => [
            { :uuid => uuid(DexcomProtocol.COMMUNICATION) },
            { :uuid => uuid(DexcomProtocol.CONTROL), :descriptors => [cccd] },
            { :uuid => uuid(DexcomProtocol.AUTHENTICATION), :descriptors => [cccd] },
            { :uuid => uuid(DexcomProtocol.BACKFILL), :descriptors => [cccd] },
            { :uuid => uuid(DexcomProtocol.EXTRA_DATA), :descriptors => [cccd] }
        ]});
  }

  function onProfileRegister(uuid as Ble.Uuid, status as Ble.Status) as Void {
    add("profile registered status=" + status);
  }

  function onScanStateChange(scanState as Ble.ScanState, status as Ble.Status) as Void {
    add("scan state=" + scanState + " status=" + status);
  }

  function onScanResults(results as Ble.Iterator) as Void {
    for (var r = results.next(); r != null; r = results.next()) {
      var sr = r as Ble.ScanResult;
      var name = sr.getDeviceName();
      scanSeen++;
      if (name == null || !startsWith(name, DexcomProtocol.NAME_PREFIX)) {
        continue;
      }
      if (!seen.hasKey(name)) {
        add("saw " + name + " " + sr.getRssi() + "dBm");
      }
      // Keep the display tracking the latest reading while scanning: at -95dBm a connection
      // rarely completes, so this doubles as a way to tell whether the watch is close enough.
      if (state == SCANNING || state == CHOOSING) {
        var pref = Storage.getValue("PreferredSensor");
        if (pref == null || name.equals(pref as String)) {
          deviceName = name;
          rssi = sr.getRssi();
        }
      }
      seen.put(name, sr);
      lastRssi.put(name, sr.getRssi());
      var prev = bestRssi.get(name);
      if (prev == null || sr.getRssi() > (prev as Number)) {
        bestRssi.put(name, sr.getRssi());
      }

      if (scanOnly) {
        continue;      // meter mode: record and show, never connect
      }
      var preferred = Storage.getValue("PreferredSensor");
      if (preferred != null) {
        // Pinned: connect to that one and ignore every other DXCM* in range. There are several
        // nearby - a neighbour's sensor accepts the connection and then drops it, which looks
        // exactly like a bonding failure.
        if (name.equals(preferred as String)) {
          add("preferred sensor " + name);
          connectTo(name, false);
          return;
        }
        continue;
      }
    }
    // Otherwise wait out the window so every nearby sensor is listed before choosing.
    if (!picking && seen.size() > 0 && state == SCANNING) {
      picking = true;
      retryTimer.start(method(:onPickWindow), 4000, false);
    }
  }

  // End of the scan window: one candidate connects straight away, several need a choice.
  function onPickWindow() as Void {
    picking = false;
    if (state != SCANNING) { return; }
    if (scanOnly) { return; }
    if (Storage.getValue("PreferredSensor") != null) {
      // Still waiting for the pinned one; do not settle for whatever else is in range.
      picking = true;
      retryTimer.start(method(:onPickWindow), 4000, false);
      return;
    }
    var names = seen.keys() as Array<String>;
    if (names.size() == 1) {
      // Only one in range and nothing pinned - but say so, because with several sensors about
      // this is the case most likely to grab the wrong one.
      add("only " + names[0] + " in range - connecting unpinned");
      connectTo(names[0], false);
      return;
    }
    Ble.setScanState(Ble.SCAN_STATE_OFF);
    go(CHOOSING, names.size() + " sensors - press select");
  }

  function pinned() as String? {
    var v = Storage.getValue("PreferredSensor");
    return v == null ? null : v as String;
  }

  function candidates() as Array<String> {
    return seen.keys() as Array<String>;
  }

  // Latest reading, for the meter. rssiOf() stays best-ever, which is what the picker sorts on.
  function lastRssiOf(name as String) as Number {
    var v = lastRssi.get(name);
    return v == null ? -999 : v as Number;
  }

  function rssiOf(name as String) as Number {
    var v = bestRssi.get(name);
    return v == null ? -999 : v as Number;
  }

  // Candidates strongest first. Not a decision - just ordering, so the nearest sensor is the one
  // under the cursor when the picker opens. Insertion-sort: there are only ever a handful.
  function candidatesByRssi() as Array<String> {
    var names = seen.keys() as Array<String>;
    for (var i = 1; i < names.size(); i++) {
      var n = names[i];
      var r = rssiOf(n);
      var j = i - 1;
      while (j >= 0 && rssiOf(names[j]) < r) {
        names[j + 1] = names[j];
        j--;
      }
      names[j + 1] = n;
    }
    return names;
  }

  // The Device this app already has paired under this name, or null. pairDevice() throws
  // "Device already paired" if one is outstanding, so an earlier attempt that was not unpaired
  // makes every later attempt fail - reuse it rather than trying to create a second.
  private function pairedByName(name as String) as Ble.Device? {
    try {
      var it = Ble.getPairedDevices();
      for (var d = it.next(); d != null; d = it.next()) {
        var dev = d as Ble.Device;
        var n = dev.getName();
        if (n != null && n.equals(name)) {
          return dev;
        }
      }
    } catch (e) {
      add("getPairedDevices: " + e.getErrorMessage());
    }
    return null;
  }

  // Releases any pairing this app holds, so the next attempt starts clean.
  private function releaseDevice() as Void {
    var d = device;
    device = null;
    if (d == null) {
      return;
    }
    try {
      Ble.unpairDevice(d);
      add("unpaired");
    } catch (e) {
      add("unpair: " + e.getErrorMessage());
    }
  }

  // Connects to one named sensor and remembers it, so later runs skip the picker.
  // remember=true only when the rider picked from the menu. Storing it on every attempt - which
  // is what this used to do - meant the preference was overwritten by whatever happened to
  // advertise first, so it never actually pinned anything.
  function connectTo(name as String, remember as Boolean) as Void {
    var sr = seen.get(name);
    if (sr == null) {
      fail("no scan result for " + name);
      return;
    }
    if (remember) {
      Storage.setValue("PreferredSensor", name);
      scanOnly = false;          // an explicit pick is what turns the meter into a connector
      add("remembered " + name + " - connecting from now on");
    }
    deviceName = name;
    rssi = rssiOf(name);
    try {
      Ble.setScanState(Ble.SCAN_STATE_OFF);
    } catch (e) {
    }

    var already = pairedByName(name);
    if (already != null) {
      device = already;
      add("already paired - reusing");
      if (already.isConnected()) {
        bonded = already.isBonded();
        go(CONNECTED, name);
        discoverTries = 0;
        discover(already);
      } else {
        go(CONNECTING, name + " (reconnecting)");
        connectTimer.start(method(:onConnectTimeout), CONNECT_TIMEOUT_MS, false);
      }
      return;
    }

    try {
      device = Ble.pairDevice(sr as Ble.ScanResult);
      go(CONNECTING, name);
      connectTimer.start(method(:onConnectTimeout), CONNECT_TIMEOUT_MS, false);
    } catch (e) {
      // Most likely still paired from an attempt that did not clean up; drop it and rescan.
      add("pairDevice: " + e.getErrorMessage());
      releaseDevice();
      go(FAILED, "pair failed - rescanning");
      retryTimer.start(method(:onRescan), 3000, false);
    }
  }

  // Clears the remembered choice, so the next scan asks again.
  function forgetSensor() as Void {
    Storage.deleteValue("PreferredSensor");
    scanOnly = true;
    add("forgot sensor - back to scan-only");
  }

  // The sensor never became connectable. Most likely it is not advertising right now, or its
  // connection slots are taken - a G7 holds only a couple, and the phone has one.
  function onConnectTimeout() as Void {
    if (state != CONNECTING) {
      return;
    }
    add("connect timed out after " + (CONNECT_TIMEOUT_MS / 1000) + "s - releasing");
    releaseDevice();
    go(FAILED, "timeout - rescanning");
    retryTimer.start(method(:onRescan), 2000, false);
  }

  private var connectedAtMs as Number = 0;

  function onConnectedStateChanged(dev as Ble.Device, connState as Ble.ConnectionState) as Void {
    connectTimer.stop();
    device = dev;
    bonded = dev.isBonded();
    var held = connectedAtMs == 0 ? 0 : (System.getTimer() - connectedAtMs);
    add("conn state=" + connState + " bonded=" + bonded
        + (connState == Ble.CONNECTION_STATE_CONNECTED ? "" : " held " + held + "ms"));
    if (connState == Ble.CONNECTION_STATE_CONNECTED) {
      connectedAtMs = System.getTimer();
    }
    if (connState != Ble.CONNECTION_STATE_CONNECTED) {
      if (state != NO_KEY) {
        go(FAILED, "disconnected - rescanning");
        // The sensor advertises again shortly; retrying beats waiting for a button press.
        retryTimer.start(method(:onRescan), 3000, false);
      }
      return;
    }
    // Name comes from the scan result: Device.getName() is documented to return null until the
    // GAP name has been received, which mid-connect it usually has not.
    go(CONNECTED, deviceName == null ? "?" : deviceName as String);

    // Deliberately NOT bonding here. Requesting a bond straight after connect made the G7 drop
    // the link every time (conn state=1 then immediately 0). xdrip only bonds from inside the
    // Authentication indication handler - i.e. after indications are enabled and the auth exchange
    // has begun - so bonding on connect is out of order as far as the sensor is concerned.
    discoverTries = 0;
    discover(dev);
  }

  // Fires when security is negotiated - whether we asked, or the sensor demanded it. On the
  // phone this is the moment Android shows its pairing prompt.
  function onEncryptionStatus(dev as Ble.Device, status as Ble.Status) as Void {
    bonded = dev.isBonded();
    add("ENCRYPTION " + statusName(status) + " bonded=" + bonded);
    if (status == Ble.STATUS_SUCCESS) {
      discover(dev);
    }
  }

  private var discoverTries as Number = 0;

  private function discover(dev as Ble.Device) as Void {
    // Dump whatever the stack has discovered so far. "service not there yet" on its own cannot
    // distinguish "discovery incomplete" from "this peripheral exposes nothing to us".
    if (discoverTries == 0) {
      var n = 0;
      try {
        var it = dev.getServices();
        for (var sv = it.next(); sv != null; sv = it.next()) {
          n++;
          add("  svc " + (sv as Ble.Service).getUuid().toString().substring(0, 8));
        }
      } catch (e) {
        add("getServices threw: " + e.getErrorMessage());
      }
      add("services visible: " + n);
    }

    var svc = dev.getService(uuid(DexcomProtocol.CGM_SERVICE));
    if (svc == null) {
      // Discovery can lag the connect callback, so do not call it a failure on the first look.
      discoverTries++;
      add("CGM service not there yet (try " + discoverTries + ")");
      if (discoverTries < 6) {
        retryTimer.start(method(:onRetry), 150, false);
        return;
      }
      fail("no CGM service after " + discoverTries + " tries");
      return;
    }
    var extra = svc.getCharacteristic(uuid(DexcomProtocol.EXTRA_DATA));
    add("CGM service found, ExtraData=" + (extra == null ? "absent (G5/G6?)" : "present (G7)"));
    go(DISCOVERED, "");
    subscribe(svc, DexcomProtocol.AUTHENTICATION);
  }

  // Enabling notifications is a descriptor write, and the writes have to be serialised: the stack
  // allows one outstanding GATT operation, so each step is kicked off by the previous completion.
  private function subscribe(svc as Ble.Service, charUuid as String) as Void {
    var ch = svc.getCharacteristic(uuid(charUuid));
    if (ch == null) {
      fail("characteristic missing: " + charUuid.substring(0, 8));
      return;
    }
    var cccd = ch.getDescriptor(Ble.cccdUuid());
    if (cccd == null) {
      fail("no CCCD on " + charUuid.substring(0, 8));
      return;
    }
    go(SUBSCRIBING, charUuid.substring(0, 8));
    // 0x02 = indications, which is what xdrip enables on Authentication; Control uses 0x01.
    var bits = charUuid.equals(DexcomProtocol.AUTHENTICATION) ? [0x02, 0x00]b : [0x01, 0x00]b;
    cccd.requestWrite(bits);
  }

  function onDescriptorWrite(descriptor as Ble.Descriptor, status as Ble.Status) as Void {
    var ch = descriptor.getCharacteristic();
    var u = ch.getUuid().toString();
    add("cccd " + statusName(status) + " on " + u.substring(0, 8) + " bonded=" + device.isBonded());
    if (status != Ble.STATUS_SUCCESS) {
      fail("cccd write failed " + status);
      return;
    }
    var svc = ch.getService();
    if (isUuid(ch, DexcomProtocol.AUTHENTICATION)) {
      // Do NOT subscribe Control (F8083534) before authenticating: the G7 terminates the link
      // (reason 19) when an unauthenticated client enables Control indications. Juggluco/xdrip
      // only touch Control after auth, so go straight to the auth request here.
      sendAuthRequest(svc);
      return;
    }
    if (isUuid(ch, DexcomProtocol.CONTROL)) {
      sendAuthRequest(svc);
    }
  }

  // The one message this app sends. AUTH_SLOT is the standard (phone) slot 0x02: the key-handoff
  // test reuses a session key Juggluco derived on that same slot, so the watch must present on it.
  private function sendAuthRequest(svc as Ble.Service) as Void {
    var auth = svc.getCharacteristic(uuid(DexcomProtocol.AUTHENTICATION));
    if (auth == null) {
      fail("no Authentication characteristic");
      return;
    }
    token = Cryptography.randomBytes(DexcomProtocol.TOKEN_SIZE);
    var msg = DexcomProtocol.authRequest(token as ByteArray, AUTH_SLOT);
    add(">> auth req slot=0x" + AUTH_SLOT.format("%02x") + " " + DexcomProtocol.hex(msg));
    try {
      auth.requestWrite(msg, { :writeType => Ble.WRITE_TYPE_WITH_RESPONSE });
      go(AUTH_SENT, "");
    } catch (e) {
      fail("write auth: " + e.getErrorMessage());
    }
  }

  function onCharacteristicWrite(ch as Ble.Characteristic, status as Ble.Status) as Void {
    add("write ack " + statusName(status) + " bonded=" + device.isBonded());
    if (status != Ble.STATUS_SUCCESS) {
      fail("write failed " + status);
    }
  }

  function onCharacteristicChanged(ch as Ble.Characteristic, value as ByteArray) as Void {
    add("<< " + ch.getUuid().toString().substring(0, 8) + " " + DexcomProtocol.hex(value));
    if (value.size() == 0) {
      return;
    }
    var op = value[0];
    if (op == DexcomProtocol.OP_EGLUCOSE) {
      var g = new DexcomProtocol.Glucose(value);
      if (g.valid) {
        glucose = g;
        add("glucose " + g.glucose + " trend " + g.trend + " age " + g.ageSec + "s");
      }
      return;
    }
    // AES reconnect (Juggluco RequestAuth phase): the sensor replies with its own proof over our
    // token in value[1..9] and a fresh challenge in value[9..17]. This is not gated on a specific
    // opcode - reaching a >=17-byte reply while AUTH_SENT is the trigger.
    if (state == AUTH_SENT && value.size() >= 17) {
      var keyHex = Properties.getValue("SharedKeyHex");
      var key = DexcomProtocol.parseKey(keyHex == null ? null : keyHex as String);
      if (key == null) {
        add("no shared key set - cannot answer challenge");
        go(NO_KEY, "set Shared key (32 hex)");
        return;
      }
      // Verify the sensor holds the same key: encrypt8AES(key, ourToken) must equal value[1..9].
      var expect = encrypt8(key as ByteArray, token as ByteArray);
      var sensorProof = value.slice(1, 9) as ByteArray;
      var verified = expect != null && DexcomProtocol.hex(expect).equals(DexcomProtocol.hex(sensorProof));
      add("sensor proof " + (verified ? "VERIFIED" : "mismatch"));
      // Answer the sensor's challenge regardless, so a mismatch still shows the sensor's reaction.
      var challenge = value.slice(9, 17) as ByteArray;
      var reply = encrypt8(key as ByteArray, challenge);
      if (reply != null) {
        var answer = [DexcomProtocol.OP_AUTH_CHALLENGE_REPLY]b;
        answer.addAll(reply as ByteArray);
        add(">> challenge reply " + DexcomProtocol.hex(answer));
        var svc = ch.getService();
        var auth = svc.getCharacteristic(uuid(DexcomProtocol.AUTHENTICATION));
        if (auth != null) {
          go(AUTH_CHALLENGED, "answered");
          try {
            auth.requestWrite(answer, { :writeType => Ble.WRITE_TYPE_WITH_RESPONSE });
          } catch (e) {
            add("challenge reply write failed: " + e.getErrorMessage());
          }
        }
      }
      return;
    }

    if (op == DexcomProtocol.OP_AUTH_STATUS && value.size() >= 3) {
      var auth = value[1];
      var bnd = value[2];
      add("AUTH STATUS auth=" + auth + " bond=" + bnd + (bnd == 3 ? " (FAIL)" : ""));
      if (auth == 1 && bnd != 3) {
        go(AUTH_CHALLENGED, "AUTHENTICATED");
      } else {
        go(FAILED, "auth rejected bond=" + bnd);
      }
    }
  }

  function onCharacteristicRead(
      ch as Ble.Characteristic, status as Ble.Status, value as ByteArray) as Void {
    add("read " + status + " " + DexcomProtocol.hex(value));
  }

  function onRescan() as Void {
    if (state == NO_KEY) { return; }
    // Must unpair, not just forget: a pairing left outstanding makes the next pairDevice throw
    // "Device already paired".
    releaseDevice();
    seen = {};
    bestRssi = {};
    discoverTries = 0;
    picking = false;
    try {
      Ble.setScanState(Ble.SCAN_STATE_SCANNING);
      go(SCANNING, "rescan");
    } catch (e) {
      add("rescan failed: " + e.getErrorMessage());
    }
  }

  function onRetry() as Void {
    var d = device;
    if (d != null) { discover(d); }
  }

  private function isUuid(ch as Ble.Characteristic, s as String) as Boolean {
    return ch.getUuid().equals(uuid(s));
  }

  private function startsWith(s as String, prefix as String) as Boolean {
    return s.length() >= prefix.length() && s.substring(0, prefix.length()).equals(prefix);
  }
}
