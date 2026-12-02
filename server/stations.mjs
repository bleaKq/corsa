// Small pure helpers for stops — tested in stations.test.mjs.

const R = 6371000;
export function distM(aLat, aLon, bLat, bLon) {
  const x = ((bLon - aLon) * Math.PI) / 180 * Math.cos(((aLat + bLat) / 2) * Math.PI / 180);
  const y = ((bLat - aLat) * Math.PI) / 180;
  return Math.sqrt(x * x + y * y) * R; // equirectangular: fine at city scale
}

// Departures (already filtered/sorted, each {route_id, headsign, wait, trip_id, stop_id})
// → one row per line+direction with its next few waits.
export function groupDepartures(deps, perLine = 3) {
  const rows = new Map();
  for (const d of deps) {
    const key = `${d.route_id}|${d.headsign}`;
    if (!rows.has(key)) rows.set(key, { route_id: d.route_id, headsign: d.headsign, stop_id: d.stop_id, trip_id: d.trip_id, waits: [] });
    const r = rows.get(key);
    if (r.waits.length < perLine) r.waits.push(d.wait);
  }
  return [...rows.values()].sort((a, b) => a.waits[0] - b.waits[0]);
}
