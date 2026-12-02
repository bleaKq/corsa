// Scheduled arrivals from GTFS. Pure functions — no DB — so they can be tested.

const TZ = "Europe/Belgrade";

// Belgrade local date (YYYYMMDD numbers for today/yesterday) and seconds since local midnight.
export function belgradeClock(now = new Date()) {
  const p = Object.fromEntries(
    new Intl.DateTimeFormat("en-GB", {
      timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
    }).formatToParts(now).map((x) => [x.type, Number(x.value)])
  );
  const ymd = (d) => d.getUTCFullYear() * 10000 + (d.getUTCMonth() + 1) * 100 + d.getUTCDate();
  const today = new Date(Date.UTC(p.year, p.month - 1, p.day));
  const yesterday = new Date(today.getTime() - 86400000);
  return { today: ymd(today), yesterday: ymd(yesterday), sec: p.hour * 3600 + p.minute * 60 + p.second };
}

// Merge today's trips with yesterday's after-midnight trips (GTFS times like 24:32:00),
// keep those departing within the window, soonest first.
export function upcoming(todayRows, yesterdayRows, nowSec, windowSec = 3600, limit = 30) {
  const out = [];
  for (const r of todayRows) {
    const wait = r.departure_timestamp - nowSec;
    if (wait >= 0 && wait <= windowSec) out.push({ ...r, wait });
  }
  for (const r of yesterdayRows) {
    const wait = r.departure_timestamp - 86400 - nowSec;
    if (wait >= 0 && wait <= windowSec) out.push({ ...r, wait });
  }
  return out.sort((a, b) => a.wait - b.wait).slice(0, limit);
}
