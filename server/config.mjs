// Shared config for import + API.
import { fileURLToPath } from "node:url";
export const GTFS_URL =
  "https://data.gov.rs/s/resources/gradski-javni-prevoz-u-beogradu-gtfs/20261105-115729/bgprev-belgrade-rs-3-.zip";

export const PORT = Number(process.env.PORT) || 4000;

export const gtfsConfig = {
  sqlitePath: process.env.GTFS_DB || fileURLToPath(new URL("./db/gtfs.db", import.meta.url)),
  agencies: [{ url: GTFS_URL }],
};
