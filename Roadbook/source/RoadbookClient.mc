import Toybox.Lang;

using Shared;
using Shared.Log;
using Toybox.Activity;
using Toybox.Application.Properties;

// Wraps Shared.HttpClient to call GET /device/roadbook and parse the response into a flat
// array of town dictionaries: {:name, :distanceMeter, :place, :larger}. "larger" marks every town
// or city (the server already applies its population thresholds to `place`), plus the response's
// nextLargerTown, merged into the same row if it's already among nextTowns.
//
// Also surfaces the uploaded course as {:name, :lengthMeter, :ascentMeter}, the server's own
// "status" string, and separately the course's own destination as
// {:name, :distanceMeter, :durationSecond} - reverse-geocoded from the route's final point, so
// unlike the town rows it is not dropped just because nothing settlement-shaped sits near the
// endpoint or the endpoint is further out than any corridor search would look. lat/lon are
// optional: omitting them asks for the course only, which is the one request that works before
// the device has a GPS fix. A selected `poi` mode asks the server for only that route-side category
// and parses it into a second flat row array for the same distance/time renderer. POI rows retain
// their coordinates so a selection can be handed to Garmin's native waypoint navigation.
class RoadbookClient {
  private static const TAG = "RoadbookClient";

  private var httpClient as Shared.HttpClient;
  private var requestPending as Boolean = false;
  private var callback as (Method(
      towns as Array, pois as Array, course as Dictionary?, destination as Dictionary?,
      status as String?, errorMessage as String?, transientError as Boolean) as Void)?;

  function initialize() {
    // NOT "no course uploaded": a bare 404 only says the server answered and the path wasn't
    // there, which after the next-towns -> roadbook rename most likely means an old server or a
    // wrong ServerUrl. The server sends status "no course uploaded" in the body when that is
    // genuinely the reason, and onResult below prefers it - so this label is only ever seen when
    // we have no idea, and it should not claim to know.
    httpClient = new Shared.HttpClient(
        Properties.getValue("ServerUrl") as String, "bad server URL", "cannot reach server");
  }

  function isRequestPending() as Boolean {
    return requestPending;
  }

  function requestRoadbook(
      lat as Double?, lon as Double?, poi as String?,
      callback as Method(
          towns as Array, pois as Array, course as Dictionary?, destination as Dictionary?,
          status as String?, errorMessage as String?, transientError as Boolean) as Void) as Void {
    if (requestPending) {
      return;
    }
    requestPending = true;
    me.callback = callback;
    var parameters = {
        "passcode" => Properties.getValue("Passcode") as String,
        "count" => (Properties.getValue("Count") as Number).toString(),
        "bufferMeter" => (Properties.getValue("BufferMeter") as Number).toString(),
        "offCourseMeter" => (Properties.getValue("OffCourseMeter") as Number).toString() };
    if (poi != null) {
      parameters["poi"] = poi;
      parameters["poiCount"] = (Properties.getValue("PoiCount") as Number).toString();
    }
    if (lat != null && lon != null) {
      parameters["lat"] = lat.format("%.6f");
      parameters["lon"] = lon.format("%.6f");
      addActivityTotals(parameters);
    }
    httpClient.get("roadbook", method(:onResult), parameters);
  }

  // Activity.Info describes the path actually ridden, not progress along the uploaded course.
  // That distinction is intentional: the server terrain-normalizes these cumulative totals, so
  // an early detour can still inform predictions after the rider rejoins the planned route.
  // Garmin exposes all fields as nullable. Send them as one complete observation or not at all;
  // a partial sample cannot separate slow riding from extra climbing.
  static function addActivityTotals(parameters as Dictionary) as Void {
    var info = Activity.getActivityInfo();
    if (info == null || info.timerTime == null || info.elapsedDistance == null ||
        info.totalAscent == null || info.timerTime <= 0 || info.elapsedDistance < 0 ||
        info.totalAscent < 0) {
      return;
    }
    parameters["movingTimeSecond"] = (info.timerTime / 1000.0).format("%.1f");
    parameters["riddenDistanceMeter"] = info.elapsedDistance.format("%.1f");
    parameters["riddenAscentMeter"] = info.totalAscent.toString();
  }

  // "town" and "city" as sent by the server, which also lifts big villages by population.
  private function isLargerPlace(place) as Boolean {
    return place != null && (place.equals("town") || place.equals("city"));
  }

  function onResult(result as Dictionary<String, Object>) as Void {
    requestPending = false;
    var cb = callback;
    if (cb == null) {
      return;
    }
    var code = result["httpCode"] as Number;
    var serverStatus = result["status"];
    if (code != 200) {
      Log.i(TAG, "onResult failed " + code + " " + serverStatus);
      cb.invoke(
          [] as Array, [] as Array, null, null, null,
          errorText(code, serverStatus, result["errorMessage"]), isTransientError(code));
      return;
    }

    var course = null;
    var c = result["course"];
    if (c != null) {
      var cd = c as Dictionary;
      // :ascentMeter stays untyped - the GPX may have had no elevation data, so it can be null.
      // :durationSecond likewise: the server only predicts when it has a stored elevation profile
      // for the course, and older uploads have none. Unlike the row durations this one covers the
      // whole course from its start, not the part still ahead of the rider.
      course = {
          :name => cd["name"] as String,
          :lengthMeter => cd["lengthMeter"] as Number,
          :ascentMeter => cd["ascentMeter"],
          :durationSecond => cd["durationSecond"] };
    }

    var towns = [] as Array;
    var nextTowns = result["nextTowns"] as Array;
    for (var i = 0; i < nextTowns.size(); i++) {
      var t = nextTowns[i] as Dictionary;
      // :durationSecond is the predicted riding time from the rider's current position to this
      // row, excluding stops - so it is only meaningful together with the distance in the same
      // response. Untyped: null whenever the course has no stored elevation profile.
      towns.add({
          :name => t["name"] as String,
          :distanceMeter => t["distanceMeter"] as Number,
          :durationSecond => t["durationSecond"],
          // Position along the course - what a segment request sends back (see SegmentView).
          :courseMeter => t["courseMeter"],
          :place => t["place"],
          :larger => isLargerPlace(t["place"]) });
    }

    var pois = [] as Array;
    var nextPois = result["nextPois"];
    if (nextPois != null) {
      var poiRows = nextPois as Array;
      for (var i = 0; i < poiRows.size(); i++) {
        var p = poiRows[i] as Dictionary;
        var name = p["name"] as String;
        var kind = p["kind"] as String;
        pois.add({
            :name => name,
            :displayName => poiDisplayName(name, kind),
            :distanceMeter => p["distanceMeter"] as Number,
            // Optional for compatibility while the server is deployed. This is the one-way
            // straight-line distance between the route and the POI, not route distance ahead.
            :offRouteMeter => p["offRouteMeter"],
            :durationSecond => p["durationSecond"],
          // Position along the course - what a segment request sends back (see SegmentView).
          :courseMeter => p["courseMeter"],
            :kind => kind,
            // open / closing_soon / closed / opening_soon / unknown at the projected arrival;
            // null for POIs without opening hours (water, toilet) or from an older server.
            :openingStatus => p["openingStatus"],
            // The hours on the arrival day as text, e.g. "07:00-23:00"; null when unknown.
            :openingHours => p["openingHours"],
            // Untyped so a new client remains usable while an older server (which omitted POI
            // coordinates) is still being replaced. The row can still be displayed; selecting it
            // reports that navigation is unavailable instead of failing the whole response.
            :latitude => p["latitude"],
            :longitude => p["longitude"],
            :larger => false,
            :peak => false });
      }
    }

    var largerTown = result["nextLargerTown"];
    if (largerTown != null) {
      var lt = largerTown as Dictionary;
      var name = lt["name"] as String;
      var existing = findByName(towns, name);
      if (existing != null) {
        existing[:larger] = true;
      } else {
        towns.add({
            :name => name,
            :distanceMeter => lt["distanceMeter"] as Number,
            :durationSecond => lt["durationSecond"],
          // Position along the course - what a segment request sends back (see SegmentView).
          :courseMeter => lt["courseMeter"],
            :place => lt["place"],
            :larger => true });
      }
    }

    // Passes and high points go into the same array as the towns and the whole thing is sorted by
    // distance, so the rider reads one list of what's coming rather than two. :name is null when
    // the server found no matching summit/col - TownTable labels those by altitude.
    var nextPeaks = result["nextPeaks"];
    if (nextPeaks != null) {
      var peaks = nextPeaks as Array;
      for (var i = 0; i < peaks.size(); i++) {
        var p = peaks[i] as Dictionary;
        towns.add({
            :name => p["name"],
            :distanceMeter => p["distanceMeter"] as Number,
            :durationSecond => p["durationSecond"],
          // Position along the course - what a segment request sends back (see SegmentView).
          :courseMeter => p["courseMeter"],
            :altitudeMeter => p["altitudeMeter"] as Number,
            :place => null,
            :larger => false,
            :peak => true });
      }
      sortByDistance(towns);
    }

    // Not folded into `towns`: it must survive even when the row list runs out of screen space,
    // which a plain row in a sorted, droppable list cannot guarantee.
    var destination = null;
    var d = result["destination"];
    if (d != null) {
      var dd = d as Dictionary;
      destination = {
          :name => dd["name"] as String,
          :distanceMeter => dd["distanceMeter"] as Number,
          :durationSecond => dd["durationSecond"],
          // Position along the course - what a segment request sends back (see SegmentView).
          :courseMeter => dd["courseMeter"] };
    }

    Log.i(TAG, "onResult " + towns.size() + " roadbook rows, " + pois.size() +
        " POIs, status " + serverStatus);
    cb.invoke(
        towns, pois, course, destination,
        serverStatus instanceof String ? serverStatus as String : null, null, false);
  }

  // What the rider sees for a failed request: the reason in a few words, plus the raw code so a
  // report like "server busy (502)" can be matched to the server's logs. The server names its own
  // reasons ("unknown passcode", "no course uploaded", ...), which beat any generic label - but
  // Garmin doesn't always hand us the body on an error code.
  private function errorText(code as Number, serverStatus, fallback) as String {
    if (serverStatus instanceof String) {
      return (serverStatus as String) + " (" + code + ")";
    }
    var label = null;
    if (code == 502 || code == 503 || code == 504) {
      label = "server busy";
    } else if (code >= 500) {
      label = "server error";
    } else if (code == -104 || code == -1 || code == -2 || code == -3 || code == -4 ||
        code == -1004) {
      label = "no phone link";
    } else if (code == 0 || code == -300) {
      label = "no server conn";
    } else if (code == -402 || code == -403) {
      label = "reply too big";
    } else if (fallback instanceof String) {
      label = fallback as String;
    } else {
      label = "error";
    }
    return label + " (" + code + ")";
  }

  // Failures that say nothing about the course or the data already on screen - the connection
  // or the server had a moment - so the view keeps showing the last good rows (with their age)
  // instead of an empty table. A 4xx means this request is wrong (bad passcode, no course) and
  // whatever is on screen should not be trusted.
  private function isTransientError(code as Number) as Boolean {
    return code <= 0 || code >= 500 || code == 408 || code == 429;
  }

  // Insertion sort: the list is at most a couple of dozen rows and already nearly ordered (both
  // sources arrive sorted), so this beats hauling in anything cleverer.
  private function sortByDistance(rows as Array) as Void {
    for (var i = 1; i < rows.size(); i++) {
      var row = rows[i] as Dictionary;
      var distance = row[:distanceMeter] as Number;
      var j = i - 1;
      while (j >= 0 && ((rows[j] as Dictionary)[:distanceMeter] as Number) > distance) {
        rows[j + 1] = rows[j];
        j--;
      }
      rows[j + 1] = row;
    }
  }

  private function findByName(towns as Array, name as String) as Dictionary? {
    for (var i = 0; i < towns.size(); i++) {
      var town = towns[i] as Dictionary;
      if ((town[:name] as String).equals(name)) {
        return town;
      }
    }
    return null;
  }

  // The food screen mixes three categories, so show which kind each row is. Preserve the short
  // fallback used by unnamed OSM entries rather than producing "Bar: Bar".
  private function poiDisplayName(name as String, kind as String) as String {
    var label = null;
    switch (kind) {
      case "restaurant":
        label = "Restaurant";
        break;
      case "bar":
        label = "Bar";
        break;
      case "bakery":
        label = "Bakery";
        break;
      default:
        return name;
    }
    return name.equals(label as String) ? name : (label as String) + ": " + name;
  }
}
