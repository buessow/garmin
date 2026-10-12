import Toybox.Lang;

using Toybox.BluetoothLowEnergy as Ble;

// The Dexcom BLE constants, transcribed from xdrip's BluetoothServices.java and the G5/G6 message
// classes. Only the parts that are actually public knowledge in that repo are here - the G7
// authentication itself is not: xdrip delegates it to a downloaded binary plugin (IPluginDA), so
// everything past the challenge is deliberately absent rather than guessed.
module DexcomProtocol {

  // F8083532-849E-531C-C594-30F1F86A4EA5 and its characteristics.
  const CGM_SERVICE = "F8083532-849E-531C-C594-30F1F86A4EA5";
  const COMMUNICATION = "F8083533-849E-531C-C594-30F1F86A4EA5";
  const CONTROL = "F8083534-849E-531C-C594-30F1F86A4EA5";
  const AUTHENTICATION = "F8083535-849E-531C-C594-30F1F86A4EA5";
  const BACKFILL = "F8083536-849E-531C-C594-30F1F86A4EA5";
  // Present only on a G7 - xdrip keys its plugin load off this characteristic existing, so it
  // doubles as the "this really is a G7" check.
  const EXTRA_DATA = "F8083538-849E-531C-C594-30F1F86A4EA5";

  // G7 advertises under this prefix; xdrip matches the same way because a G7's short transmitter
  // id cannot produce the "Dexcom<last two>" name a G5/G6 advertises.
  const NAME_PREFIX = "DXCM";

  // Opcodes, from xdrip's message classes.
  const OP_AUTH_REQUEST = 0x02;   // G7 (Juggluco). G5/G6 used 0x01.
  const OP_AUTH_CHALLENGE = 0x03;
  const OP_AUTH_CHALLENGE_REPLY = 0x04;
  const OP_AUTH_STATUS = 0x05;
  const OP_EGLUCOSE = 0x4e;

  // The last byte of the auth request selects which of the transmitter's two connection slots the
  // client wants. 0x02 is the standard slot the phone app takes; 0x01 is the alternate, which is
  // how xdrip lets an Android Wear watch collect alongside the phone rather than evicting it.
  const SLOT_STANDARD = 0x02;
  const SLOT_ALTERNATE = 0x01;

  const TOKEN_SIZE = 8;

  // opcode, 8 single-use random bytes, then the slot. The token is kept by the caller: the
  // transmitter echoes its hash back in the challenge, which is how the client verifies the
  // transmitter knows the key.
  function authRequest(token as ByteArray, slot as Number) as ByteArray {
    var out = [OP_AUTH_REQUEST]b;
    out.addAll(token);
    out.add(slot);
    return out;
  }

  // Decoded EGlucoseRxMessage, following xdrip's field order exactly. Everything is little-endian
  // and the frame is at least 19 bytes.
  class Glucose {
    var statusRaw as Number = 0;
    var clock as Number = 0;
    var sequence as Number = 0;
    var ageSec as Number = 0;
    var glucose as Number = 0;
    var displayOnly as Boolean = false;
    var state as Number = 0;
    var trend as Number = 0;
    var valid as Boolean = false;

    function initialize(p as ByteArray) {
      if (p.size() < 19 || p[0] != OP_EGLUCOSE) {
        return;
      }
      statusRaw = p[1];
      clock = u32(p, 2);
      sequence = u16(p, 6);
      // xdrip reads and discards a short here before the age field.
      ageSec = u16(p, 10);
      var g = u16(p, 12);
      displayOnly = (g & 0xf000) > 0;
      glucose = g & 0x0fff;
      state = p[14];
      trend = p[15] < 128 ? p[15] : p[15] - 256;   // signed
      valid = true;
    }
  }

  function u16(b as ByteArray, i as Number) as Number {
    return b[i] | (b[i + 1] << 8);
  }

  function u32(b as ByteArray, i as Number) as Number {
    return b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);
  }

  // 32 hex characters to 16 bytes, or null if it is not a well-formed key.
  function parseKey(h as String?) as ByteArray? {
    if (h == null || h.length() != 32) {
      return null;
    }
    var out = []b;
    for (var i = 0; i < 32; i += 2) {
      var hi = nibble(h.substring(i, i + 1) as String);
      var lo = nibble(h.substring(i + 1, i + 2) as String);
      if (hi < 0 || lo < 0) {
        return null;
      }
      out.add((hi << 4) | lo);
    }
    return out;
  }

  function nibble(c as String) as Number {
    var digits = "0123456789abcdef";
    var i = digits.find(c.toLower());
    return i == null ? -1 : i as Number;
  }

  function hex(b as ByteArray?) as String {
    if (b == null) {
      return "-";
    }
    var s = "";
    for (var i = 0; i < b.size(); i++) {
      s += (b[i] < 16 ? "0" : "") + b[i].format("%x");
    }
    return s;
  }
}
