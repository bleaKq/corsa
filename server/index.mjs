import express from "express";
import { fileURLToPath } from "node:url";
import { openDb, getStops, getStopsAsGeoJSON, getStoptimes, getTrips, getRoutes, getShapesAsGeoJSON } from "gtfs";
import * as basemaps from "@protomaps/basemaps";
import { gtfsConfig, PORT } from "./config.mjs";
import { belgradeClock, upcoming } from "./arrivals.mjs";
import { groupDepartures, distM } from "./stations.mjs";

const db = openDb(gtfsConfig); // throws if the DB isn't built yet — run `npm run import` first.

// --- data loaded once (changes only on GTFS re-import) ---
const stops = getStops({}, ["stop_id", "stop_name", "stop_lat", "stop_lon"]);
const stopById = new Map(stops.map((s) => [s.stop_id, s]));

// Each platform is its own stop — people pick the side of the road. Its direction label is
// the next stop most trips continue to (~1.5 s once at startup).
const nextStop = new Map();
for (const r of db.prepare(`
  SELECT stop_id, next_id, COUNT(*) AS c FROM (
    SELECT stop_id, LEAD(stop_id) OVER (PARTITION BY trip_id ORDER BY stop_sequence) AS next_id FROM stop_times
  ) WHERE next_id IS NOT NULL GROUP BY stop_id, next_id`).iterate()) {
  if (!nextStop.has(r.stop_id) || r.c > nextStop.get(r.stop_id).c) nextStop.set(r.stop_id, r);
}
const stations = stops.map((s) => ({
  id: s.stop_id, name: s.stop_name.trim(), lat: s.stop_lat, lon: s.stop_lon, stopIds: [s.stop_id],
  toward: stopById.get(nextStop.get(s.stop_id)?.next_id)?.stop_name?.trim() ?? null, // null = terminus
}));
const stationById = new Map(stations.map((s) => [s.id, s]));

const hex = (c) => (c ? (c.startsWith("#") ? c : `#${c}`) : null);
const routesById = new Map(getRoutes().map((r) => [r.route_id, r]));
const routeInfo = (id) => {
  const r = routesById.get(id) ?? {};
  return { route_id: id, name: r.route_short_name, color: hex(r.route_color), text_color: hex(r.route_text_color) };
};

const stopsGeo = getStopsAsGeoJSON();
for (const f of stopsGeo.features) {
  f.properties = { stop_id: f.properties.stop_id, station_id: f.properties.stop_id, name: f.properties.stop_name };
}

// Scheduled departures from a set of platforms within the window. No live feed yet, so
// every time is `source: "schedule"` — the client must show it as such.
function departures(stopIds, windowSec = 5400) {
  const clock = belgradeClock();
  const cols = ["trip_id", "stop_id", "departure_timestamp", "stop_sequence"];
  const todayRows = getStoptimes({ stop_id: stopIds, date: clock.today }, cols);
  const yesterdayRows = getStoptimes({ stop_id: stopIds, date: clock.yesterday }, cols);
  const cand = upcoming(todayRows, yesterdayRows, clock.sec, windowSec, Infinity);

  const tripIds = [...new Set([...cand, ...todayRows].map((r) => r.trip_id))];
  const trips = new Map(
    (tripIds.length ? getTrips({ trip_id: tripIds }, ["trip_id", "route_id", "trip_headsign"]) : []).map((t) => [t.trip_id, t])
  );

  // Drop trips that END here — nobody can board them.
  const lastSeq = new Map();
  if (cand.length)
    for (const r of getStoptimes({ trip_id: [...new Set(cand.map((c) => c.trip_id))] }, ["trip_id", "stop_sequence"]))
      lastSeq.set(r.trip_id, Math.max(lastSeq.get(r.trip_id) ?? 0, r.stop_sequence));

  const deps = cand
    .filter((c) => c.stop_sequence < lastSeq.get(c.trip_id))
    .map((c) => {
      const t = trips.get(c.trip_id) ?? {};
      return { route_id: t.route_id, headsign: t.trip_headsign, wait: c.wait, trip_id: c.trip_id, stop_id: c.stop_id };
    });

  // Lines that use these platforms in GTFS but have no trip here today.
  const today = new Set(todayRows.map((r) => trips.get(r.trip_id)?.route_id));
  const allTrips = [...new Set(getStoptimes({ stop_id: stopIds }, ["trip_id"]).map((r) => r.trip_id))];
  const allRoutes = new Set(getTrips({ trip_id: allTrips }, ["route_id"]).map((t) => t.route_id));
  const notRunningToday = [...allRoutes].filter((id) => !today.has(id)).map(routeInfo);

  const lines = groupDepartures(deps).map((r) => ({ ...routeInfo(r.route_id), ...r, source: "schedule" }));
  return { live: false, reason: "no_gps_feed", lines, notRunningToday };
}

const app = express();
app.use(express.static(fileURLToPath(new URL("../web", import.meta.url))));
// Our own map tiles (PMTiles). express.static serves HTTP Range requests, which PMTiles needs.
app.use("/tiles", express.static(fileURLToPath(new URL("./tiles", import.meta.url))));

app.get("/api/health", (_req, res) => res.json({ ok: true }));
app.get("/api/stops", (_req, res) => res.json(stopsGeo));
app.get("/api/stations", (_req, res) => res.json(stations.map(({ id, name, lat, lon, toward }) => ({ id, name, lat, lon, toward }))));

app.get("/api/stations/:id", (req, res) => {
  const st = stationById.get(req.params.id);
  if (!st) return res.status(404).json({ error: "unknown station" });
  res.json({ id: st.id, name: st.name, toward: st.toward, lat: st.lat, lon: st.lon, ...departures(st.stopIds) });
});

app.get("/api/nearby", (req, res) => {
  const lat = Number(req.query.lat), lon = Number(req.query.lon);
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return res.status(400).json({ error: "lat/lon required" });
  const near = stations
    .map((s) => ({ s, d: distM(lat, lon, s.lat, s.lon) }))
    .filter((x) => x.d <= 1500)
    .sort((a, b) => a.d - b.d)
    .slice(0, 8);
  res.json(near.map(({ s, d }) => {
    const dep = departures(s.stopIds, 3600);
    return { id: s.id, name: s.name, toward: s.toward, lat: s.lat, lon: s.lon, distM: Math.round(d), live: dep.live, lines: dep.lines.slice(0, 10) };
  }));
});

// One trip's stops with scheduled times — the "full" sheet timeline.
app.get("/api/trips/:id", (req, res) => {
  const [trip] = getTrips({ trip_id: req.params.id }, ["trip_id", "route_id", "trip_headsign"]);
  if (!trip) return res.status(404).json({ error: "unknown trip" });
  const rows = getStoptimes({ trip_id: trip.trip_id }, ["stop_id", "stop_sequence", "departure_timestamp"], [["stop_sequence", "ASC"]]);
  res.json({
    ...routeInfo(trip.route_id),
    trip_id: trip.trip_id,
    headsign: trip.trip_headsign,
    source: "schedule",
    stops: rows.map((r) => ({
      stop_id: r.stop_id,
      station_id: r.stop_id,
      name: stopById.get(r.stop_id)?.stop_name,
      sec: r.departure_timestamp % 86400, // clock time of day; past-midnight trips wrap
    })),
  });
});

// All lines, for search by number ("26", "EKO1"). Sorted naturally: 2, 2L, 3, …, 26, 26A.
const routeList = [...routesById.values()]
  .map((r) => ({ ...routeInfo(r.route_id), long_name: r.route_long_name?.trim() || null, type: r.route_type }))
  .sort((a, b) => String(a.name).localeCompare(String(b.name), "sr", { numeric: true }));
app.get("/api/routes", (_req, res) => res.json(routeList));

// A line's stops per direction, taken from its longest trip in that direction (short-turn trips skip stops).
const routeTrips = db.prepare(`
  SELECT t.trip_id, t.trip_headsign AS headsign, COALESCE(t.direction_id, t.trip_headsign) AS dir, COUNT(*) AS n
  FROM trips t JOIN stop_times st ON st.trip_id = t.trip_id WHERE t.route_id = ? GROUP BY t.trip_id`);
const routeCache = new Map();
app.get("/api/routes/:id", (req, res) => {
  const id = req.params.id;
  if (!routesById.has(id)) return res.status(404).json({ error: "unknown route" });
  if (!routeCache.has(id)) {
    const longest = new Map();
    for (const t of routeTrips.iterate(id)) if (!longest.has(t.dir) || t.n > longest.get(t.dir).n) longest.set(t.dir, t);
    const directions = [...longest.entries()].sort(([a], [b]) => String(a).localeCompare(String(b))).map(([, t]) => ({
      headsign: t.headsign,
      trip_id: t.trip_id,
      stops: getStoptimes({ trip_id: t.trip_id }, ["stop_id"], [["stop_sequence", "ASC"]])
        .map((s) => ({ stop_id: s.stop_id, name: stopById.get(s.stop_id)?.stop_name?.trim() ?? "", toward: stationById.get(s.stop_id)?.toward ?? null })),
    }));
    routeCache.set(id, { ...routeInfo(id), long_name: routesById.get(id).route_long_name?.trim() || null, directions });
  }
  res.json(routeCache.get(id));
});

// Map style for the native app: our Serbia PMTiles + Protomaps layers, like the web map.
// ?theme=dark|light&lang=en|ru|sr. shortcut: fonts/sprites from Protomaps' public assets, self-host before release.
app.get("/api/style.json", (req, res) => {
  const flavor = req.query.theme === "light" ? "light" : "dark";
  const lang = ["en", "ru", "sr"].includes(req.query.lang) ? req.query.lang : "sr";
  const origin = `${req.get("x-forwarded-proto") ?? req.protocol}://${req.get("host")}`;
  res.json({
    version: 8,
    glyphs: "https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf",
    sprite: `https://protomaps.github.io/basemaps-assets/sprites/v4/${flavor}`,
    sources: { protomaps: { type: "vector", url: `pmtiles://${origin}/tiles/serbia.pmtiles`, attribution: "© OpenStreetMap" } },
    layers: basemaps.layers("protomaps", basemaps.namedFlavor(flavor), { lang }),
  });
});

// Line geometry for drawing on the map.
const shapeCache = new Map();
app.get("/api/routes/:id/shape", (req, res) => {
  const id = req.params.id;
  if (!shapeCache.has(id)) shapeCache.set(id, getShapesAsGeoJSON({ route_id: id }));
  res.json(shapeCache.get(id));
});

app.listen(PORT, () => console.log(`Corsa server on http://localhost:${PORT}`));
