import assert from "node:assert/strict";
import { belgradeClock, upcoming } from "./arrivals.mjs";

// 23:30 UTC on 1 Dec = 00:30 Belgrade on 2 Dec (CET, UTC+1).
const c = belgradeClock(new Date("2026-12-01T23:30:00Z"));
assert.deepEqual(c, { today: 20261202, yesterday: 20261201, sec: 1800 });

// Month boundary: yesterday of 1 Jan is 31 Dec.
assert.equal(belgradeClock(new Date("2027-01-01T10:00:00Z")).yesterday, 20261231);

const today = [
  { trip_id: "past", departure_timestamp: 1000 },
  { trip_id: "soon", departure_timestamp: 2400 },   // 10 min
  { trip_id: "late", departure_timestamp: 9000 },   // outside 1h window
];
const yesterday = [
  { trip_id: "night", departure_timestamp: 86400 + 2100 }, // 24:35 from yesterday's service = 5 min
  { trip_id: "gone", departure_timestamp: 86400 + 600 },
];
const r = upcoming(today, yesterday, 1800);
assert.deepEqual(r.map((x) => [x.trip_id, x.wait]), [["night", 300], ["soon", 600]]);

console.log("arrivals ok");
