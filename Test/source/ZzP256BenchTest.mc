import Toybox.Lang;

using Toybox.System;

// Benchmark of P-256 field multiplication under four implementations, to see what the usual
// optimisations are actually worth in the Monkey C VM rather than on paper.
//
// 9 limbs of 29 bits: a product is 58 bits and summing 9 of them reaches ~61.2, so everything
// stays inside signed 64-bit Long with no intermediate carry - the carry pass runs once at the end.
const MASK29 = 0x1fffffffl;

(:test)
class ZzP256BenchTest {

  // (A) Baseline: array-indexed schoolbook, 10 limbs of 28 bits, separate zero and carry passes.
  static function mulArray10(a as Array<Long>, b as Array<Long>, acc as Array<Long>) as Void {
    for (var i = 0; i < 20; i++) { acc[i] = 0l; }
    for (var i = 0; i < 10; i++) {
      var ai = a[i];
      for (var j = 0; j < 10; j++) { acc[i + j] += ai * b[j]; }
    }
    var carry = 0l;
    for (var i = 0; i < 20; i++) {
      var v = acc[i] + carry;
      acc[i] = v & 0xfffffffl;
      carry = v >> 28;
    }
  }

  // (B) Same shape, 9 limbs of 29 bits: 81 limb products instead of 100.
  static function mulArray9(a as Array<Long>, b as Array<Long>, acc as Array<Long>) as Void {
    for (var i = 0; i < 17; i++) { acc[i] = 0l; }
    for (var i = 0; i < 9; i++) {
      var ai = a[i];
      for (var j = 0; j < 9; j++) { acc[i + j] += ai * b[j]; }
    }
    var carry = 0l;
    for (var i = 0; i < 17; i++) {
      var v = acc[i] + carry;
      acc[i] = v & MASK29;
      carry = v >> 29;
    }
  }

  // (C) Fully unrolled into locals. The point of this one is that array reads/writes and index
  // arithmetic are interpreted bytecode too - moving the 81 products into straight-line local
  // arithmetic removes all of it from the hot path.
  static function mulUnrolled(a as Array<Long>, b as Array<Long>, out as Array<Long>) as Void {
    var a0 = a[0];
    var a1 = a[1];
    var a2 = a[2];
    var a3 = a[3];
    var a4 = a[4];
    var a5 = a[5];
    var a6 = a[6];
    var a7 = a[7];
    var a8 = a[8];
    var b0 = b[0];
    var b1 = b[1];
    var b2 = b[2];
    var b3 = b[3];
    var b4 = b[4];
    var b5 = b[5];
    var b6 = b[6];
    var b7 = b[7];
    var b8 = b[8];
    var c0 = a0*b0;
    var c1 = a0*b1 + a1*b0;
    var c2 = a0*b2 + a1*b1 + a2*b0;
    var c3 = a0*b3 + a1*b2 + a2*b1 + a3*b0;
    var c4 = a0*b4 + a1*b3 + a2*b2 + a3*b1 + a4*b0;
    var c5 = a0*b5 + a1*b4 + a2*b3 + a3*b2 + a4*b1 + a5*b0;
    var c6 = a0*b6 + a1*b5 + a2*b4 + a3*b3 + a4*b2 + a5*b1 + a6*b0;
    var c7 = a0*b7 + a1*b6 + a2*b5 + a3*b4 + a4*b3 + a5*b2 + a6*b1 + a7*b0;
    var c8 = a0*b8 + a1*b7 + a2*b6 + a3*b5 + a4*b4 + a5*b3 + a6*b2 + a7*b1 + a8*b0;
    var c9 = a1*b8 + a2*b7 + a3*b6 + a4*b5 + a5*b4 + a6*b3 + a7*b2 + a8*b1;
    var c10 = a2*b8 + a3*b7 + a4*b6 + a5*b5 + a6*b4 + a7*b3 + a8*b2;
    var c11 = a3*b8 + a4*b7 + a5*b6 + a6*b5 + a7*b4 + a8*b3;
    var c12 = a4*b8 + a5*b7 + a6*b6 + a7*b5 + a8*b4;
    var c13 = a5*b8 + a6*b7 + a7*b6 + a8*b5;
    var c14 = a6*b8 + a7*b7 + a8*b6;
    var c15 = a7*b8 + a8*b7;
    var c16 = a8*b8;
    var carry = 0l;
    var t;
    t = c0 + carry; out[0] = t & MASK29; carry = t >> 29;
    t = c1 + carry; out[1] = t & MASK29; carry = t >> 29;
    t = c2 + carry; out[2] = t & MASK29; carry = t >> 29;
    t = c3 + carry; out[3] = t & MASK29; carry = t >> 29;
    t = c4 + carry; out[4] = t & MASK29; carry = t >> 29;
    t = c5 + carry; out[5] = t & MASK29; carry = t >> 29;
    t = c6 + carry; out[6] = t & MASK29; carry = t >> 29;
    t = c7 + carry; out[7] = t & MASK29; carry = t >> 29;
    t = c8 + carry; out[8] = t & MASK29; carry = t >> 29;
    t = c9 + carry; out[9] = t & MASK29; carry = t >> 29;
    t = c10 + carry; out[10] = t & MASK29; carry = t >> 29;
    t = c11 + carry; out[11] = t & MASK29; carry = t >> 29;
    t = c12 + carry; out[12] = t & MASK29; carry = t >> 29;
    t = c13 + carry; out[13] = t & MASK29; carry = t >> 29;
    t = c14 + carry; out[14] = t & MASK29; carry = t >> 29;
    t = c15 + carry; out[15] = t & MASK29; carry = t >> 29;
    t = c16 + carry; out[16] = t & MASK29; carry = t >> 29;
  }

  // (D) Squaring: cross terms counted once and doubled, so 45 products instead of 81. Doublings
  // dominate a scalar multiplication, so this is the one that matters most there.
  static function sqrUnrolled(a as Array<Long>, out as Array<Long>) as Void {
    var a0 = a[0];
    var a1 = a[1];
    var a2 = a[2];
    var a3 = a[3];
    var a4 = a[4];
    var a5 = a[5];
    var a6 = a[6];
    var a7 = a[7];
    var a8 = a[8];
    var c0 = a0*a0;
    var c1 = 2l*(a0*a1);
    var c2 = 2l*(a0*a2) + a1*a1;
    var c3 = 2l*(a0*a3 + a1*a2);
    var c4 = 2l*(a0*a4 + a1*a3) + a2*a2;
    var c5 = 2l*(a0*a5 + a1*a4 + a2*a3);
    var c6 = 2l*(a0*a6 + a1*a5 + a2*a4) + a3*a3;
    var c7 = 2l*(a0*a7 + a1*a6 + a2*a5 + a3*a4);
    var c8 = 2l*(a0*a8 + a1*a7 + a2*a6 + a3*a5) + a4*a4;
    var c9 = 2l*(a1*a8 + a2*a7 + a3*a6 + a4*a5);
    var c10 = 2l*(a2*a8 + a3*a7 + a4*a6) + a5*a5;
    var c11 = 2l*(a3*a8 + a4*a7 + a5*a6);
    var c12 = 2l*(a4*a8 + a5*a7) + a6*a6;
    var c13 = 2l*(a5*a8 + a6*a7);
    var c14 = 2l*(a6*a8) + a7*a7;
    var c15 = 2l*(a7*a8);
    var c16 = a8*a8;
    var carry = 0l;
    var t;
    t = c0 + carry; out[0] = t & MASK29; carry = t >> 29;
    t = c1 + carry; out[1] = t & MASK29; carry = t >> 29;
    t = c2 + carry; out[2] = t & MASK29; carry = t >> 29;
    t = c3 + carry; out[3] = t & MASK29; carry = t >> 29;
    t = c4 + carry; out[4] = t & MASK29; carry = t >> 29;
    t = c5 + carry; out[5] = t & MASK29; carry = t >> 29;
    t = c6 + carry; out[6] = t & MASK29; carry = t >> 29;
    t = c7 + carry; out[7] = t & MASK29; carry = t >> 29;
    t = c8 + carry; out[8] = t & MASK29; carry = t >> 29;
    t = c9 + carry; out[9] = t & MASK29; carry = t >> 29;
    t = c10 + carry; out[10] = t & MASK29; carry = t >> 29;
    t = c11 + carry; out[11] = t & MASK29; carry = t >> 29;
    t = c12 + carry; out[12] = t & MASK29; carry = t >> 29;
    t = c13 + carry; out[13] = t & MASK29; carry = t >> 29;
    t = c14 + carry; out[14] = t & MASK29; carry = t >> 29;
    t = c15 + carry; out[15] = t & MASK29; carry = t >> 29;
    t = c16 + carry; out[16] = t & MASK29; carry = t >> 29;
  }

  static function fill(n as Number) as Array<Long> {
    var v = new [n] as Array<Long>;
    for (var i = 0; i < n; i++) { v[i] = (0x0abcdefl + i) & MASK29; }
    return v;
  }

  (:test)
  static function bench(log) {
    var a = fill(10);
    var b = fill(10);
    var acc = new [20] as Array<Long>;
    var n = 400;
    var t0;

    for (var i = 0; i < 50; i++) { mulArray10(a, b, acc); }
    t0 = System.getTimer();
    for (var i = 0; i < n; i++) { mulArray10(a, b, acc); }
    var tA = (System.getTimer() - t0) * 1000.0 / n;

    for (var i = 0; i < 50; i++) { mulArray9(a, b, acc); }
    t0 = System.getTimer();
    for (var i = 0; i < n; i++) { mulArray9(a, b, acc); }
    var tB = (System.getTimer() - t0) * 1000.0 / n;

    for (var i = 0; i < 50; i++) { mulUnrolled(a, b, acc); }
    t0 = System.getTimer();
    for (var i = 0; i < n; i++) { mulUnrolled(a, b, acc); }
    var tC = (System.getTimer() - t0) * 1000.0 / n;

    for (var i = 0; i < 50; i++) { sqrUnrolled(a, acc); }
    t0 = System.getTimer();
    for (var i = 0; i < n; i++) { sqrUnrolled(a, acc); }
    var tD = (System.getTimer() - t0) * 1000.0 / n;

    System.println("BENCH A array10x28 = " + tA.format("%.1f") + " us");
    System.println("BENCH B array9x29  = " + tB.format("%.1f") + " us");
    System.println("BENCH C unrolled   = " + tC.format("%.1f") + " us");
    System.println("BENCH D squaring   = " + tD.format("%.1f") + " us");

    // Scalar mult: ~256 doublings (4 squarings + 4 muls each) + ~64 windowed adds (12 muls each).
    var naive = (256 * 8 + 64 * 12) * tA / 1000.0;
    var best = (256 * (4 * tD + 4 * tC) + 64 * 12 * tC) / 1000.0;
    System.println("BENCH scalar naive = " + naive.format("%.0f") + " ms");
    System.println("BENCH scalar opt   = " + best.format("%.0f") + " ms");
    System.println("BENCH speedup      = " + (naive / best).format("%.1f") + "x");
    return true;
  }
}
