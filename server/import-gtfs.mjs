import { mkdir } from "node:fs/promises";
import { dirname } from "node:path";
import { importGtfs } from "gtfs";
import { gtfsConfig } from "./config.mjs";

// Downloads the Belgrade GTFS zip and (re)builds the SQLite DB. Run on a schedule later.
await mkdir(dirname(gtfsConfig.sqlitePath), { recursive: true }); // node-gtfs won't create it
await importGtfs(gtfsConfig);
console.log("GTFS imported into", gtfsConfig.sqlitePath);
