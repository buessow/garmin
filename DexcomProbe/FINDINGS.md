# Dexcom G7 direct read — investigation findings

**Question (Sep–Oct 2026):** can a watch read a Dexcom G7 sensor directly over BLE — ideally
alongside the phone, or at least when the phone is out of range — so the glucose apps stop depending
on an HTTP feed from AAPS?

**Answer: no, not on a Garmin, and not by any local/DIY means on any watch.** Every avenue was taken
to a hardware test or to the official Dexcom app's own code, and each is closed for a concrete,
now-understood reason. The phone relay (AAPS→HTTP, or Juggluco's DirectGarminIQ) remains the only
route. Details below; the architecture section explains *why* it can't be worked around.

---

## 1. Bottom line, by avenue

| Avenue | Verdict | Root cause |
|---|---|---|
| fēnix 7 pairs the sensor itself | ❌ impossible | Connect IQ has no ECDSA / EC-point / bignum; pairing needs EC-JPAKE + an ECDSA proof-of-possession *every* connection |
| Second client in **parallel** with the phone (any watch) | ❌ | the phone channel is single-occupancy; the watch channel needs a Dexcom-issued, D2W-enrolled Watch credential we can't get |
| Copy a phone-derived key to the watch ("handoff") | ❌ tested | the auth is per-session (fresh JPAKE each connect) and bound to the keystore key / bond; a copied key doesn't reproduce the sensor's challenge |
| Patch the Dexcom app to mint+export a watch key | ❌ | display private key is non-exportable (hardware keystore); issuance is gated by Play Integrity; and it still couldn't run on the fēnix 7 |
| Root the phone to extract the identity | ❌ | TEE/StrongBox keys aren't reachable by root; can't forge hardware attestation |
| **Wear OS watch (Pixel) running a keks collector** | ⚠️ partial | *can* do the crypto, but only on the **Phone channel** → works **only when the phone is away**, never in parallel |
| Official **Direct-to-Watch** | ❌ in CH | Dexcom only offers phone-tethered *companion* watch display in Switzerland, not direct-to-watch |
| **Phone relay** (AAPS→HTTP / Juggluco DirectGarminIQ) | ✅ | keeps a phone doing the crypto; the watch just displays |

---

## 2. The G7 trust architecture (from decompiling the official Dexcom G7 app)

The decisive understanding came from static-analyzing the official **Dexcom G7 app v2.15.0** (no root:
`adb shell pm path com.dexcom.g7` → `adb pull` the split APKs → `jadx` on `classes5.dex`, the
`com.dexcom.coresdk` dex). The transmitter auth is **Kotlin, not native** (package
`com.dexcom.coresdk`, EC-JPAKE via SpongyCastle `JPAKEUtil`).

It is a **mutual-PKI** scheme rooted in a CA baked into the sensor:

- **Two parties, two certificates.** Each side presents an X.509 cert and validates the other
  against a **trust anchor**. Classes/errors seen: `G7Authenticator`, `Authentication`
  (`generateNewAppKey` / `performAuthWithExistingKey` / `performPkiAndBond`), `ProofOfPossessionExecutor`,
  `TransmitterCertificateRejectedError`, `DisplayCertificateRejectedError`, `DeviceSlotTakenError`,
  `PakeFailed`.
- **The sensor ("transmitter") holds only the root CA *public* cert** (to verify a reading device)
  plus its own per-sensor leaf cert + leaf private key (to prove itself). It does **not** hold the
  root CA private key. Extracting one disposable sensor yields nothing reusable.
- **The root CA private key lives only in Dexcom's cloud HSM** and signs everyone's certs.
- **`CertificateType` = `MobileDevice` | `Transmitter` | `User`.** A reading device (phone *or*
  watch) gets a generic **`MobileDevice`** cert plus a **`User`** (account-bound) cert. The cert does
  **not** encode phone-vs-watch.
- **`DisplayType` is a separate runtime byte**, declared in the BLE auth, not in the cert. Values
  decoded from `transmitterG7/auth/DisplayType.java`:
  `Unknown=0, Medical=1, Phone=2, Watch=3, Receiver=4, …`. The sensor slots a reader by this type;
  `DeviceSlotTakenError` is a type's slot already being held.
- **Certs are cloud-issued, one-time + renewal.** `cgmkit.cloudservices.certificatemanager`
  (`ClmCertificateProvider.fetchDeviceCertificate`/`fetchUserCertificate`, CRMF request to a
  "CLM proxy", `CLMPROXY_RENEWAL_WINDOW_DAYS`) fetches the certs over an **OAuth-authenticated**
  (Dexcom account) connection, with **app-integrity** in the mix (`APPINTEGRITY` = Play Integrity).
  The **private key is generated in the Android hardware keystore** (`IPKIKeystoreManager`,
  `AndroidKeystoreContentSigner` signs the CSR) — **non-exportable**.

**Crucially, the pairing itself is fully local.** `G7Authenticator` / `Authentication` import only
`IBleCommunication` — no cloud/http. The sensor validates the reader's cert against its embedded root
CA and the 4-digit PIN (via JPAKE), entirely offline. **The cloud's only role is issuing the cert.**
That is exactly why xdrip/Juggluco work with no Dexcom account and no internet: they carry an extracted
cert (the "keks").

### What this means for working around it

- **The watch channel needs a real Watch credential.** A cert is generic `MobileDevice`, but the
  sensor still refuses an un-enrolled reader on the Watch slot (see §4). A legitimate watch is set up
  via Dexcom's **Direct-to-Watch** enrollment — the watch gets its own cloud-issued `MobileDevice`
  cert under the account, plus phone↔watch onboarding (`sendExpressOnboardingStatusToWatch`,
  `watchcommunication/SystemStateSyncingService`). You can't self-issue it (root CA private key is in
  Dexcom's HSM; the sensor trusts only its embedded root).
- **Rooting doesn't help.** The display private key is in the TEE/StrongBox — unreachable by root —
  and you can't make hardware attest a software key. Play Integrity is Google-signed; a modified app
  fails it (and rooting would likely break the real Dexcom app).
- **D2W isn't offered in Switzerland.** Dexcom's CH material describes the watch as a *companion*
  that must stay "connected to and within range of your phone" — i.e. no direct-to-watch at all.

---

## 3. The on-wire protocol (from Juggluco's open C++ / observed traces)

`github.com/j-kaltes/Juggluco` → `Common/src/main/cpp/dexcom`. xdrip does the same via a binary
"KEKS" plugin downloaded at runtime (so xdrip source alone doesn't contain it).

- **BLE:** service `F8083532-…`; Authentication `…3535`, Control `…3534`, Backfill `…3536`,
  ExtraData `…3538` (G7). Advertises as `DXCM*`. Glucose = opcode `0x4e`, LE, value `& 0x0fff`.
- **Pairing (every connection, not just the first):** EC-JPAKE over secp256r1 with the 4-digit PIN —
  `…3535` writes `0A 00 / 0A 01 / 0A 02`, 160 B exchanged each way over `…3538`, yields a 32-byte
  `mkSharedKey` (ephemeral, different every time). Then an **ECDSA** cert exchange + proof-of-possession.
  Then an OS-level bond.
- **Auth request:** `[0x02][8 random token][DisplayType byte]` to `…3535`
  (`0x02`=Phone, `0x03`=Watch, `0x01`=Medical).
- **Reconnect op** (`ICrypto.hashChallenge`, the only symmetric op) is available **only after** a
  successful PKI+bond, and in practice we never observed a cheap AES-only reconnect — every connection
  re-ran the full JPAKE.
- **The "keks" identity** shipped in xdrip/Juggluco = `keks_p1/p2/p3.der` (2 certs + 1 EC private
  key): one **shared** extracted Dexcom `MobileDevice` identity, same for all users, revocable by
  Dexcom. Its private key *is* exportable (it's a file), so a usable credential was never the blocker.

---

## 4. What was tested on hardware

Two sensors over the investigation: originally `DXCMwI` (MAC `94:A0:81:03:C5:B8`, PIN 9748); it
expired and was replaced by `DXCMZa` (MAC `94:A0:81:05:73:46`, PIN 2345). Device under test on the
reader side: fēnix 7 Sapphire Solar.

**Tooling / method (for anyone redoing this):**
- Juggluco logs the full handshake as hex to `files/logs/trace.log` (read via `adb run-as tk.glucodata.debug`).
- xdrip's store build is compiled NOLOG; a locally-built **`prodDev`** variant (`dev` build type,
  `minifyEnabled false`, debuggable) logs `Ob1G5StateMachine` + `KEKS-Plugin ::` to logcat.
- Clearing stuck/keyless BLE bonds without root: `adb shell pm clear com.google.android.bluetooth`
  (the BT-stack package on this Pixel; the old `com.android.bluetooth` just returns "Failed"). It
  dropped only the broken DXCM bonds and kept the 15 healthy ones.
- The fēnix 7 is **MTP**, not USB mass storage: `brew install libmtp`; **kill Android File Transfer's
  agent first** or `libusb_claim_interface` returns `-3`. libmtp's sub-folder `sendfile` fails with a
  storage-id error, so push `.prg` into `GARMIN/Apps` via the AFT GUI.

**Per-channel result (keks credential, current sensor):**

| DisplayType declared | byte | result |
|---|---|---|
| Phone | `0x02` | ✅ JPAKE → `auth=1` → `createBond` → `getdatacmd` → glucose (e.g. 143 mg/dL) |
| Medical | `0x01` | ❌ fails |
| **Watch** | **`0x03`** | ❌ JPAKE fully completes, then the sensor **drops the link (`257`)** at the auth request |

`DisplayType.Watch` is confirmed = `0x03` (from the decompiled enum), and the sensor reacts
*differently* to `0x02` vs `0x03`, so the Watch channel **was** genuinely exercised with the keks
credential — and refused. (Small caveat: the Dexcom app also sends a separate `AuthenticationStatus`
message carrying the DisplayType; Juggluco's byte path may be close-but-not-byte-identical. But the
differential sensor reaction makes it very likely we hit the Watch channel.)

**Key-handoff test (the "pair on phone, use on watch" idea):**
1. Juggluco paired fresh on the **Phone** channel (PIN 2345, primary reader off so the slot was free),
   reached `auth=1`, bonded, read glucose; `mkSharedKey` →`sharedkey cbd3d5c923abac23e073be189b844f25`.
2. That key was baked into `DexcomProbe` (`SharedKeyHex`), `.prg` pushed to the fēnix 7, Juggluco
   stopped (slot free).
3. The watch connected unbonded, enabled the Authentication CCCD fine, sent `02 <token> 02`, the
   sensor replied with an AuthChallenge `03 <tokenHash> <challenge>` — but
   `encrypt8AES(cbd3d5…, ourToken)` **did not match** the sensor's `tokenHash` (verified offline:
   neither 16-byte half of `mkSharedKey` reproduces it), and the sensor dropped. The copied key is not
   the key the sensor challenges a different peer with — consistent with per-session JPAKE + the bond
   being tied to the pairing peer.

(Also found + fixed a real `DexcomProbe` bug: it subscribed to the **Control** char `…3534` *before*
auth, which makes the G7 terminate the link with status `19`; Juggluco/xdrip only touch Control after
auth. Fixed to go straight from the Auth CCCD to the auth request.)

---

## 5. Why the fēnix 7 specifically can't (crypto wall)

Connect IQ `Toybox.Cryptography` (unchanged since API 3.0.0) has only Cipher / Hash / HMAC / CMAC /
KeyAgreement(ECDH). **No ECDSA, no EC point add/mul, no bignum.** EC-JPAKE and the ECDSA
proof-of-possession are unimplementable with built-ins. Hand-rolled P-256 (see `P256Bench/`):
one Montgomery field multiply **1.15 ms (sim) → 28.3 ms (device, ~25×)**; extrapolated scalar mult
~80 s, a full EC-JPAKE handshake ~670 s; plus a **~50 ms watchdog** kills any single long function.
So the watch can do the cheap AES reconnect but not the pairing — and pairing is required every time.

**A Wear OS watch (e.g. Pixel Watch) removes this wall** (full Android crypto, real CPU) — it could
run the same keks-based pairing. But it would still only get the **Phone** channel (no Watch
credential), so it works only when the phone is away, not in parallel. That's the one thing a Wear OS
watch unlocks that the fēnix 7 can't; it does **not** enable parallel reading.

---

## 6. The viable path: keep a phone in the loop

- **AAPS → HTTP** → `GlucoseDataField` / `Roadbook` (what runs today).
- **Juggluco DirectGarminIQ** pushes glucose straight to Garmin CIQ devices over BLE; its trace was
  actively trying to reach the fēnix 7 (`90:F1:57:5B:83:41`) and both Edge 1030s but timing out — the
  Garmin-side companion/connection isn't set up. If "glucose on the fēnix 7" is the goal, this is the
  thread to pull.
- "Watch when the phone is away" is only achievable with a **Wear OS watch running a keks collector**
  on the Phone channel (DIY, fragile: shared revocable cert, slot contention with the phone when both
  are present, ongoing maintenance).

---

## 7. Repo / scratch state

- `DexcomProbe/` (uncommitted): fēnix 7 BLE harness — scans `DXCM*` (meter mode, live RSSI, START
  pins one), connects, auth request on the standard slot, answers the AES challenge from a
  `SharedKeyHex` setting. Full trace to screen + `GARMIN/APPS/LOGS/DexcomProbe.TXT`. Keeps the
  Control-subscribe bug fix; the baked test key has been cleared.
- `P256Bench/` (uncommitted): the on-device P-256 timing harness behind the ~25× / ~670 s numbers.
- `~/StudioProjects/dexcom-extracted/` (outside git): `keks_p1/p2/p3.der`, extracted (now-stale)
  session keys, generated GS1/QR pairing codes. Keys are sensor-ephemeral and expire.
- Decompiled Dexcom APK + jadx sources live only in the session scratchpad (not committed).
- Environment left clean: xdrip re-enabled, Juggluco test build (`tk.glucodata.debug`) uninstalled,
  phone Bluetooth back on, Juggluco source reverted to a clean checkout.
