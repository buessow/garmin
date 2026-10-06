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
      status as String?, errorMessage as String?) as Void)?;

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
          status as String?, errorMessage as String?) as Void) as Void {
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
  private function addActivityTotals(parameters as Dictionary) as Void {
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
      // The server names the reason ("unknown passcode", "no course uploaded", ...), which beats
      // HttpClient's generic per-code label - but Garmin doesn't always hand us the body on an
      // error code, so keep the label as a fallback.
      var message = serverStatus instanceof String
          ? serverStatus as String
          : (result["errorMessage"] as String);
      cb.invoke([] as Array, [] as Array, null, null, null, message);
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
            :kind => kind,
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
          :durationSecond => dd["durationSecond"] };
    }

    Log.i(TAG, "onResult " + towns.size() + " roadbook rows, " + pois.size() +
        " POIs, status " + serverStatus);
    cb.invoke(
        towns, pois, course, destination,
        serverStatus instanceof String ? serverStatus as String : null, null);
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
