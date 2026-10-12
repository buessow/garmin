import Toybox.Lang;

// P-256 field arithmetic in Montgomery form, 9 limbs of 29 bits held in Longs.
//
// Montgomery rather than the NIST Solinas reduction: Solinas wants 32-bit word alignment, and a
// 32x32 product does not fit a signed 64-bit Long, so it would need repacking every multiply.
// Folding by the reduction constant instead was measured (in Python) to need 9 passes to converge,
// because 2^256 mod p is itself 224 bits - the value grows before it shrinks. CIOS settles it in
// one pass.
//
// Two properties of this modulus are exploited: -P^-1 mod 2^29 is 1, so the per-round multiplier m
// is just t0 with no multiply; and P has two zero limbs, so those products are skipped. That is
// 144 limb products per multiply rather than 162.
module P256 {
  const LIMBS = 9;
  const MASK = 0x1fffffffl;

  // Montgomery R^2 mod P, for converting into the domain.
  function r2() as Array<Long> { return [0xc00l, 0x0l, 0x1fff0000l, 0x1fdfffffl, 0x1fbfffffl, 0x1fffffffl, 0x1fffffffl, 0x1ffffffel, 0x13l]; }
  function one() as Array<Long> { return [1l, 0l, 0l, 0l, 0l, 0l, 0l, 0l, 0l]; }

  // out = a*b*R^-1 mod P
  function montMul(a as Array<Long>, b as Array<Long>, out as Array<Long>) as Void {
    var t0 = 0l, t1 = 0l, t2 = 0l, t3 = 0l, t4 = 0l, t5 = 0l, t6 = 0l, t7 = 0l, t8 = 0l, t9 = 0l, t10 = 0l;
    var s; var c; var m; var bi;
    // --- round 0: t += a*b[0], then t += m*P, then t >>= 29
    bi = b[0];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 1: t += a*b[1], then t += m*P, then t >>= 29
    bi = b[1];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 2: t += a*b[2], then t += m*P, then t >>= 29
    bi = b[2];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 3: t += a*b[3], then t += m*P, then t >>= 29
    bi = b[3];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 4: t += a*b[4], then t += m*P, then t >>= 29
    bi = b[4];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 5: t += a*b[5], then t += m*P, then t >>= 29
    bi = b[5];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 6: t += a*b[6], then t += m*P, then t >>= 29
    bi = b[6];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 7: t += a*b[7], then t += m*P, then t >>= 29
    bi = b[7];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    // --- round 8: t += a*b[8], then t += m*P, then t >>= 29
    bi = b[8];
    c = 0l;
    s = t0 + a[0]*bi + c; t0 = s & MASK; c = s >> 29;
    s = t1 + a[1]*bi + c; t1 = s & MASK; c = s >> 29;
    s = t2 + a[2]*bi + c; t2 = s & MASK; c = s >> 29;
    s = t3 + a[3]*bi + c; t3 = s & MASK; c = s >> 29;
    s = t4 + a[4]*bi + c; t4 = s & MASK; c = s >> 29;
    s = t5 + a[5]*bi + c; t5 = s & MASK; c = s >> 29;
    s = t6 + a[6]*bi + c; t6 = s & MASK; c = s >> 29;
    s = t7 + a[7]*bi + c; t7 = s & MASK; c = s >> 29;
    s = t8 + a[8]*bi + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    m = t0;
    c = 0l;
    s = t0 + m*0x1fffffffl + c; t0 = s & MASK; c = s >> 29;
    s = t1 + m*0x1fffffffl + c; t1 = s & MASK; c = s >> 29;
    s = t2 + m*0x1fffffffl + c; t2 = s & MASK; c = s >> 29;
    s = t3 + m*0x1ffl + c; t3 = s & MASK; c = s >> 29;
    s = t4 + c; t4 = s & MASK; c = s >> 29;
    s = t5 + c; t5 = s & MASK; c = s >> 29;
    s = t6 + m*0x40000l + c; t6 = s & MASK; c = s >> 29;
    s = t7 + m*0x1fe00000l + c; t7 = s & MASK; c = s >> 29;
    s = t8 + m*0xffffffl + c; t8 = s & MASK; c = s >> 29;
    s = t9 + c; t9 = s & MASK; t10 += s >> 29;
    t0 = t1; t1 = t2; t2 = t3; t3 = t4; t4 = t5; t5 = t6; t6 = t7; t7 = t8; t8 = t9; t9 = t10; t10 = 0l;
    out[0] = t0;
    out[1] = t1;
    out[2] = t2;
    out[3] = t3;
    out[4] = t4;
    out[5] = t5;
    out[6] = t6;
    out[7] = t7;
    out[8] = t8;
  }
}
