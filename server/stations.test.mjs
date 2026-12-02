import assert from "node:assert/strict";
import { groupDepartures, distM } from "./stations.mjs";

// ~111 m per 0.001° latitude.
assert.ok(Math.abs(distM(44.8, 20.4, 44.801, 20.4) - 111) < 2);

const rows = groupDepartures([
  { route_id: "26", headsign: "Dorćol", wait: 120, trip_id: "a", stop_id: "1" },
  { route_id: "2", headsign: "Pristanište", wait: 300, trip_id: "b", stop_id: "1" },
  { route_id: "26", headsign: "Dorćol", wait: 660, trip_id: "c", stop_id: "1" },
  { route_id: "26", headsign: "Dorćol", wait: 900, trip_id: "d", stop_id: "1" },
  { route_id: "26", headsign: "Dorćol", wait: 1200, trip_id: "e", stop_id: "1" },
]);
assert.deepEqual(rows.map((r) => [r.route_id, r.trip_id, r.waits]), [["26", "a", [120, 660, 900]], ["2", "b", [300]]]);

console.log("stations ok");
