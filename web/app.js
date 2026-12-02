// Corsa — iOS-style PWA. Map + glass sheet (collapsed / medium / large) with three views:
// home (favorites + nearby), stop (departures by line), trip (stops with times).
// Controls are GlassKit (iOS 26-style CSS kit); the sheet itself is ours (GlassKit's sheet has no detents).
import { attachDroplet } from "https://unpkg.com/@jungherz-de/glasskit@1.41.0/glasskit-droplet.js";

const OWN_TILES = "/tiles/serbia.pmtiles";
const BELGRADE = [20.4601, 44.8166];
const $ = (s) => document.querySelector(s);
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");

// ---------- stop browser behaviour that breaks an app-like UI ----------
// Pinch-zoom of the page (iOS ignores user-scalable=no) and double-tap zoom; the map handles its own gestures.
for (const ev of ["gesturestart", "gesturechange", "gestureend"]) document.addEventListener(ev, (e) => e.preventDefault());
document.addEventListener("dblclick", (e) => { if (!e.target.closest("#map")) e.preventDefault(); });

// ---------- i18n ----------
const away = (unit) => (m) => (m < 1000 ? `${m} ${unit}` : `${(m / 1000).toFixed(1)} k${unit}`);
const I18N = {
  sr: {
    searchPh: "Stajalište", tabSearch: "Pretraga", profile: "Profil", language: "Jezik", favorites: "Omiljeno", nearby: "U blizini", nearCenter: "Oko centra mape",
    stations: "Stajališta", lines: "Linije", noResults: "Ništa nije pronađeno",
    noDeps: "Nema polazaka u narednih sat i po.", now: "sad", min: "min",
    schedNote: "<b>Nema GPS podataka.</b> Vremena su po redu vožnje — vozilo može kasniti ili ne doći.",
    notToday: "Danas ne saobraća", terminus: "Krajnja stanica", stopsCount: (n) => `${n} stajališta`,
    favEmpty: "Dodaj stajalište u omiljeno preko menija „…“.", locate: "Moja lokacija", back: "Nazad",
    favorite: "U omiljeno", more: "Još", share: "Podeli", resize: "Promeni veličinu", away: away("m"),
    tripSched: "Po redu vožnje, bez GPS praćenja.", error: "Nema veze sa serverom. Pokušaj ponovo.",
  },
  ru: {
    searchPh: "Остановка", tabSearch: "Поиск", profile: "Профиль", language: "Язык", favorites: "Избранное", nearby: "Рядом", nearCenter: "Около центра карты",
    stations: "Остановки", lines: "Линии", noResults: "Ничего не найдено",
    noDeps: "Отправлений в ближайшие полтора часа нет.", now: "сейчас", min: "мин",
    schedNote: "<b>Нет GPS-данных.</b> Время по расписанию — автобус может опоздать или не прийти.",
    notToday: "Сегодня не ходит", terminus: "Конечная", stopsCount: (n) => `${n} остановок`,
    favEmpty: "Добавьте остановку в избранное через меню «…».", locate: "Моё местоположение", back: "Назад",
    favorite: "В избранное", more: "Ещё", share: "Поделиться", resize: "Изменить размер", away: away("м"),
    tripSched: "По расписанию, без GPS.", error: "Нет связи с сервером. Попробуйте ещё раз.",
  },
  en: {
    searchPh: "Stop", tabSearch: "Search", profile: "Profile", language: "Language", favorites: "Favorites", nearby: "Nearby", nearCenter: "Around map center",
    stations: "Stops", lines: "Lines", noResults: "No results",
    noDeps: "No departures in the next 90 minutes.", now: "now", min: "min",
    schedNote: "<b>No GPS data.</b> Times are from the timetable — the bus may be late or not come.",
    notToday: "Not running today", terminus: "Terminus", stopsCount: (n) => `${n} stops`,
    favEmpty: "Add a stop to favorites from its “…” menu.", locate: "My location", back: "Back",
    favorite: "Add to favorites", more: "More", share: "Share", resize: "Resize", away: away("m"),
    tripSched: "Timetable only, no GPS tracking.", error: "Can't reach the server. Try again.",
  },
};
const pickLang = () => {
  const saved = localStorage.getItem("corsa.lang");
  if (I18N[saved]) return saved;
  for (const l of navigator.languages ?? []) {
    const k = l.slice(0, 2);
    if (k === "ru" || k === "en") return k;
    if (["sr", "hr", "bs", "me"].includes(k)) return "sr";
  }
  return "sr";
};
let lang = pickLang();
const t = (k, ...a) => (typeof I18N[lang][k] === "function" ? I18N[lang][k](...a) : I18N[lang][k]);
function applyStaticI18n() {
  document.documentElement.lang = lang;
  for (const n of document.querySelectorAll("[data-i18n-label]")) n.setAttribute("aria-label", t(n.dataset.i18nLabel));
  for (const n of document.querySelectorAll("[data-i18n-placeholder]")) n.placeholder = t(n.dataset.i18nPlaceholder);
  for (const n of document.querySelectorAll("[data-i18n]")) n.textContent = t(n.dataset.i18n);
}
const towardText = (s) => (s.toward ? `→ ${s.toward}` : t("terminus"));

// ---------- tiny DOM helper (text only — GTFS data never goes through innerHTML) ----------
function h(tag, props = {}, ...kids) {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k === "class") n.className = v;
    else if (k === "style") {
      for (const [p, val] of Object.entries(v)) if (val != null) p.startsWith("--") ? n.style.setProperty(p, val) : (n.style[p] = val);
    }
    else if (k.startsWith("on")) n.addEventListener(k.slice(2), v);
    else n.setAttribute(k, v === true ? "" : v);
  }
  for (const c of kids.flat()) if (c != null && c !== false) n.append(c);
  return n;
}
const chevron = () => {
  const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("class", "chev"); s.setAttribute("aria-hidden", "true");
  s.innerHTML = '<path d="M9 5l7 7-7 7"/>'; // static markup
  return s;
};
// GlassKit grouped list. Rows are <li role="button"> so keyboard and VoiceOver can activate them.
const section = (text) => h("div", { class: "glass-list__section-header" }, text);
const list = (items) => h("ul", { class: "glass-list" }, items);
function item({ leading, title, subtitle, trailing, onclick }) {
  return h("li", {
    class: "glass-list__item glass-list__item--interactive", role: "button", tabindex: "0", onclick,
    onkeydown: (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); onclick(); } },
  },
    leading ? h("span", { class: "glass-list__leading" }, leading) : null,
    h("div", { class: "glass-list__content" },
      h("div", { class: "glass-list__title" }, title),
      subtitle ? h("div", { class: "glass-list__subtitle" }, subtitle) : null),
    h("div", { class: "glass-list__trailing" }, trailing ?? chevron()));
}
const chip = (r, small) =>
  h("span", { class: `chip${small ? " small" : ""}`, style: { background: r.color || null, color: r.text_color || null } }, r.name ?? "");

// Skeletons keep the layout still while data loads (same row heights as the real content).
const skelLine = (cls = "") => h("span", { class: `skel ${cls}` });
function skeletonList(n, { lead = false, sub = true } = {}) {
  return h("ul", { class: "glass-list", "aria-hidden": "true" }, Array.from({ length: n }, () =>
    h("li", { class: "glass-list__item skel-row" },
      lead ? h("span", { class: "glass-list__leading" }, skelLine("skel-chip")) : null,
      h("div", { class: "glass-list__content" }, skelLine("skel-title"), sub ? skelLine("skel-sub") : null),
      lead ? skelLine("skel-wait") : null)));
}
const skeletonTimeline = (n) => h("ol", { class: "timeline", "aria-hidden": "true" }, Array.from({ length: n }, () =>
  h("li", {}, h("div", { class: "stop" }, skelLine("skel-time"), h("span", { class: "rail" }, h("i")), skelLine("skel-title")))));
// Swap a placeholder for real content with a short fade (native lists fade rows in).
function reveal(target, ...nodes) {
  target.replaceChildren(...nodes);
  target.removeAttribute("aria-busy");
  if (!reducedMotion.matches) for (const n of nodes) n.classList?.add("fade-in");
}

const api = async (path) => {
  const r = await fetch(path);
  if (!r.ok) throw new Error(`${r.status}`);
  return r.json();
};

// ---------- favorites ----------
const favs = () => JSON.parse(localStorage.getItem("corsa.fav") || "[]");
const isFav = (id) => favs().some((f) => f.id === id);
function toggleFav(st) {
  const all = favs();
  const next = isFav(st.id) ? all.filter((f) => f.id !== st.id) : [...all, { id: st.id, name: st.name, toward: st.toward }];
  localStorage.setItem("corsa.fav", JSON.stringify(next));
}

// ---------- map ----------
const dark = matchMedia("(prefers-color-scheme: dark)");
let ownTiles = false;
async function detectTiles() {
  const head = await fetch(OWN_TILES, { method: "HEAD" }).catch(() => null);
  ownTiles = !!head?.ok;
  if (ownTiles) maplibregl.addProtocol("pmtiles", new pmtiles.Protocol().tile);
}
function mapStyle() {
  const flavor = dark.matches ? "dark" : "light";
  if (!ownTiles) return `https://tiles.openfreemap.org/styles/${dark.matches ? "dark" : "positron"}`;
  return {
    version: 8,
    // shortcut: fonts/sprites from Protomaps' public assets, self-host before release.
    glyphs: "https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf",
    sprite: `https://protomaps.github.io/basemaps-assets/sprites/v4/${flavor}`,
    sources: { protomaps: { type: "vector", url: `pmtiles://${location.origin}${OWN_TILES}` } },
    // shortcut: Protomaps tiles carry name:sr (Cyrillic) but not name:sr-Latn; Latin labels need our own planetiler build.
    layers: basemaps.layers("protomaps", basemaps.namedFlavor(flavor), { lang }),
  };
}
// diff:false — a diffed style swap drops our own sources/layers and may skip "style.load".
const restyle = () => map.setStyle(mapStyle(), { diff: false });

await detectTiles();
const map = new maplibregl.Map({
  container: "map", style: mapStyle(), center: BELGRADE, zoom: 15, attributionControl: false,
  pitchWithRotate: false,
});

let stopsData = null;
let lineData = { type: "FeatureCollection", features: [] };
let userPos = null;
let selectedStop = null;

const accent = () => (dark.matches ? "#0a84ff" : "#007aff");
const stopStroke = () => ["case", ["==", ["get", "station_id"], selectedStop ?? ""], accent(), dark.matches ? "#636366" : "#8e8e93"];
const stopStrokeW = () => ["case", ["==", ["get", "station_id"], selectedStop ?? ""], 3.5, 1.5];
function addOverlays() {
  map.addSource("stops", { type: "geojson", data: stopsData ?? { type: "FeatureCollection", features: [] } });
  map.addSource("line", { type: "geojson", data: lineData });
  map.addSource("me", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
  map.addLayer({
    id: "line-casing", type: "line", source: "line", layout: { "line-join": "round", "line-cap": "round" },
    paint: { "line-color": dark.matches ? "#000" : "#fff", "line-width": 9, "line-opacity": 0.9 },
  });
  map.addLayer({
    id: "line", type: "line", source: "line", layout: { "line-join": "round", "line-cap": "round" },
    paint: { "line-color": ["coalesce", ["get", "color"], accent()], "line-width": 5 },
  });
  map.addLayer({
    id: "stops", type: "circle", source: "stops", minzoom: 13,
    paint: {
      "circle-radius": ["interpolate", ["linear"], ["zoom"], 13, 2.5, 17, 7],
      "circle-color": dark.matches ? "#e5e5ea" : "#fff",
      "circle-stroke-color": stopStroke(),
      "circle-stroke-width": stopStrokeW(),
      "circle-stroke-width-transition": { duration: 250 },
    },
  });
  map.addLayer({
    id: "stop-names", type: "symbol", source: "stops", minzoom: 16,
    layout: { "text-field": ["get", "name"], "text-size": 12, "text-offset": [0, 1.1], "text-anchor": "top", "text-font": ["Noto Sans Regular"], "text-optional": true },
    paint: { "text-color": dark.matches ? "#ebebf5" : "#3a3a3c", "text-halo-color": dark.matches ? "#000" : "#fff", "text-halo-width": 1.4 },
  });
  map.addLayer({ id: "me-halo", type: "circle", source: "me", paint: { "circle-radius": 16, "circle-color": accent(), "circle-opacity": 0.18 } });
  map.addLayer({ id: "me", type: "circle", source: "me", paint: { "circle-radius": 7, "circle-color": accent(), "circle-stroke-color": "#fff", "circle-stroke-width": 2.5 } });
  setMe(userPos);
}
function highlightStop(id) {
  selectedStop = id;
  if (!map.getLayer("stops")) return;
  map.setPaintProperty("stops", "circle-stroke-color", stopStroke());
  map.setPaintProperty("stops", "circle-stroke-width", stopStrokeW());
}
function setMe(pos) {
  map.getSource("me")?.setData({ type: "FeatureCollection", features: pos ? [{ type: "Feature", geometry: { type: "Point", coordinates: pos }, properties: {} }] : [] });
}
function setLine(fc) {
  lineData = fc;
  map.getSource("line")?.setData(fc);
}

map.on("style.load", addOverlays);
dark.addEventListener("change", restyle); // overlays re-added on style.load
api("/api/stops").then((d) => { stopsData = d; map.getSource("stops")?.setData(d); }).catch(() => {});
map.on("click", "stops", (e) => {
  const p = e.features[0]?.properties;
  if (p?.station_id) openStation(p.station_id, { hint: { name: p.name } });
});
map.on("mouseenter", "stops", () => (map.getCanvas().style.cursor = "pointer"));
map.on("mouseleave", "stops", () => (map.getCanvas().style.cursor = ""));

// ---------- sheet with detents ----------
const sheet = $("#sheet");
const content = $("#content");
const dock = $("#dock");
const DETENTS = ["collapsed", "medium", "large"];
const narrow = () => window.innerWidth < 700;
function detentHeights() {
  const H = window.innerHeight;
  const sat = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--sat")) || 0; // safe-area top
  // Collapsed = exactly the dock: the card hides behind it and unfolds out of it.
  return { collapsed: dock.offsetHeight, medium: Math.round(H * 0.46), large: H - sat - 12 };
}
let detent = "medium";
function layoutSheet() {
  const d = detentHeights();
  document.documentElement.style.setProperty("--dock-h", `${d.collapsed}px`);
  // Content fills the visible card above the dock. Collapsed uses the medium size so the card
  // unfolds without a reflow. The docked full sheet reaches the screen's bottom, so there the
  // dock's own inset (8px + safe area) lies inside the card too.
  const sab = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--sab")) || 0;
  const visible = detent === "collapsed" ? d.medium : d[detent];
  const bottomGap = detent === "large" && narrow() ? d.collapsed + 8 + sab : d.collapsed;
  const head = sheet.querySelector(".sheet-head").offsetHeight;
  sheet.style.setProperty("--content-h", `${Math.max(0, visible - head - bottomGap)}px`);
  sheet.style.setProperty("--sheet-h", `${d.large}px`);
  sheet.style.setProperty("--sheet-y", `${d.large - d[detent]}px`);
  sheet.dataset.detent = detent;
  document.body.classList.toggle("sheet-open", detent !== "collapsed");
}
// Map padding is fixed to the medium sheet, so changing the detent never moves the map.
function layoutMap() {
  const d = detentHeights();
  map.setPadding(narrow() ? { top: 0, right: 0, left: 0, bottom: d.medium } : { top: 0, right: 0, bottom: 0, left: 420 });
}
function setDetent(d) {
  detent = d;
  if (d !== "large") content.scrollTop = 0;
  layoutSheet();
}
window.addEventListener("resize", () => { layoutSheet(); layoutMap(); });
// Header height changes per view (search field, subtitle arriving with data) → content height follows.
new ResizeObserver(() => layoutSheet()).observe(sheet.querySelector(".sheet-head"));

// Drag the sheet from its background, its header or the dock. Lists and the timeline keep
// scrolling when the full sheet is scrolled; any other area always moves the sheet.
const scrollsContent = (el) => content.contains(el) && el.closest(".glass-list, .timeline");
let drag = null;
let suppressClick = false;
function startDrag(e) {
  if (e.target.closest("input") || (e.pointerType === "mouse" && e.button !== 0)) return;
  const inList = scrollsContent(e.target);
  if (inList && detent === "large" && content.scrollTop > 0) return;
  const d = detentHeights();
  drag = { y0: e.clientY, t0: performance.now(), base: d.large - d[detent], moved: false, id: e.pointerId, inList };
}
sheet.addEventListener("pointerdown", startDrag);
dock.addEventListener("pointerdown", startDrag);
// move/up on window: a fast flick leaves the sheet before the 8 px threshold is reached.
window.addEventListener("pointermove", (e) => {
  if (!drag || e.pointerId !== drag.id) return;
  const dy = e.clientY - drag.y0;
  if (!drag.moved) {
    if (Math.abs(dy) < 8) return;
    if (drag.inList && detent === "large" && dy < 0) { drag = null; return; } // let the list scroll
    drag.moved = true;
    sheet.classList.add("dragging");
    document.body.classList.add("sheet-open"); // the card shows while it's pulled out of the dock
    cancelRestore();
  }
  const d = detentHeights();
  // Rubber-band past the ends like UIKit sheets instead of a hard stop.
  let y = drag.base + dy;
  const maxY = d.large - d.collapsed;
  if (y < 0) y = -Math.sqrt(-y) * 2;
  if (y > maxY) y = maxY + Math.sqrt(y - maxY) * 2;
  sheet.style.setProperty("--sheet-y", `${y}px`);
  drag.last = { y, dy, t: performance.now() };
});
const endDrag = (e) => {
  if (!drag || e.pointerId !== drag.id) return;
  if (drag.moved) {
    sheet.classList.remove("dragging");
    const d = detentHeights();
    const v = (drag.last?.dy ?? 0) / Math.max(1, (drag.last?.t ?? drag.t0) - drag.t0); // px/ms
    const fling = Math.max(-160, Math.min(160, v * 180)); // a flick moves at most ~one detent further
    const visible = d.large - (drag.last?.y ?? drag.base) - fling;
    setDetent(DETENTS.reduce((best, k) => (Math.abs(d[k] - visible) < Math.abs(d[best] - visible) ? k : best), "medium"));
    suppressClick = true;
    setTimeout(() => (suppressClick = false), 50);
  }
  drag = null;
};
window.addEventListener("pointerup", endDrag);
window.addEventListener("pointercancel", endDrag);
for (const el of [sheet, dock]) el.addEventListener("click", (e) => { if (suppressClick) { e.stopPropagation(); e.preventDefault(); } }, true);
$("#grabber").addEventListener("click", () => { cancelRestore(); setDetent(DETENTS[(DETENTS.indexOf(detent) + 1) % 3]); });

// Moving the map tucks the sheet into the dock (like Apple Maps) and brings it back once the map settles.
let restoreTo = null;
let restoreTimer = null;
function cancelRestore() { clearTimeout(restoreTimer); restoreTo = null; }
map.on("movestart", (e) => {
  if (!e.originalEvent || !narrow()) return; // only user gestures, only the bottom-sheet layout
  clearTimeout(restoreTimer);
  if (restoreTo == null && detent !== "collapsed") { restoreTo = detent; setDetent("collapsed"); }
});
map.on("moveend", () => {
  if (restoreTo == null) return;
  clearTimeout(restoreTimer);
  restoreTimer = setTimeout(() => { const d = restoreTo; restoreTo = null; setDetent(d); }, 650);
});

// ---------- tabs + navigation between views ----------
const ROOT = { search: "home", favorites: "favorites", profile: "profile" };
let tab = "search";
const stack = [];
let current = null;
const header = { title: $("#title"), subtitle: $("#subtitle"), back: $("#back"), more: $("#more"), search: $("#search-wrap") };
function clearMapSelection() { setLine({ type: "FeatureCollection", features: [] }); highlightStop(null); }
function show(view, { push = true } = {}) {
  if (push && current) stack.push(current);
  current = view;
  render(push && stack.length ? "push" : null);
}
function selectTab(name) {
  cancelRestore();
  for (const b of dock.querySelectorAll("[data-tab]")) {
    const on = b.dataset.tab === name;
    b.classList.toggle("is-active", on);
    if (on) b.setAttribute("aria-current", "page"); else b.removeAttribute("aria-current");
  }
  if (name === tab) {
    // Same tab: open the card, or pop to the tab's root, or tuck the card away (iOS tab bar behaviour).
    if (detent === "collapsed") setDetent("medium");
    else if (stack.length) { stack.length = 0; current = { kind: ROOT[name] }; clearMapSelection(); render("pop"); }
    else setDetent("collapsed");
    return;
  }
  tab = name;
  stack.length = 0;
  current = { kind: ROOT[name] };
  clearMapSelection();
  render("fade");
  if (detent === "collapsed") setDetent("medium");
}
for (const b of dock.querySelectorAll("[data-tab]")) b.addEventListener("click", () => selectTab(b.dataset.tab));
$("#back").addEventListener("click", () => {
  current = stack.pop() ?? { kind: ROOT[tab] };
  if (current.kind === ROOT[tab]) clearMapSelection();
  if (current.kind === "station") highlightStop(current.id);
  render("pop");
});
// "…" menu of a stop (GlassKit menu in the browser's popover top layer).
const menu = $("#more-menu");
const syncMenu = () => $("#menu-fav").setAttribute("aria-checked", String(!!current?.data && isFav(current.data.id)));
menu.addEventListener("toggle", (e) => {
  header.more.setAttribute("aria-expanded", String(e.newState === "open"));
  if (e.newState !== "open") return;
  syncMenu();
  // Top-layer popovers aren't placed by the browser: right-align under the "…" button (GlassKit's gkPlace pattern).
  const a = header.more.getBoundingClientRect();
  menu.style.margin = "0";
  menu.style.left = `${Math.max(8, a.right - menu.offsetWidth)}px`;
  menu.style.top = `${a.bottom + 8}px`;
});
$("#menu-fav").addEventListener("click", () => {
  if (current?.kind !== "station" || !current.data) return;
  toggleFav(current.data);
  syncMenu();
  menu.hidePopover();
});
$("#menu-share").addEventListener("click", async () => {
  menu.hidePopover();
  if (!current?.data) return;
  const url = `${location.origin}/#s=${encodeURIComponent(current.data.id)}`;
  try {
    if (navigator.share) await navigator.share({ title: current.data.name, url }); // native share sheet
    else await navigator.clipboard.writeText(url);
  } catch { /* user cancelled */ }
});

// Navigation animation: new view slides in from the trailing edge, back slides from the leading edge.
// A tab switch cross-fades instead of sliding (iOS does not slide between tabs).
function animateNav(dir) {
  if (!dir || reducedMotion.matches) return;
  for (const el of [content, $(".head-title")]) {
    el.classList.remove("nav-push", "nav-pop", "fade-in");
    void el.offsetWidth; // restart the animation
    el.classList.add(dir === "push" ? "nav-push" : dir === "pop" ? "nav-pop" : "fade-in");
  }
}
function render(dir) {
  const v = current;
  header.back.hidden = stack.length === 0;
  header.search.hidden = v.kind !== "home";
  header.more.hidden = v.kind !== "station";
  content.replaceChildren();
  content.scrollTop = 0;
  animateNav(dir);
  if (v.kind === "home") renderHome();
  if (v.kind === "favorites") renderFavorites();
  if (v.kind === "profile") renderProfile();
  if (v.kind === "station") renderStation(v);
  if (v.kind === "trip") renderTrip(v);
}

// ---------- formatting ----------
const fmtMin = (sec) => Math.round(sec / 60);
function waitsView(waits, live) {
  const [first, ...rest] = waits;
  const m = fmtMin(first);
  const cls = live ? "live" : m < 1 ? "" : "sched"; // "~" only before a number
  return h("span", { class: "waits" },
    h("span", { class: `wait-first ${cls}` }, m < 1 ? t("now") : String(m), m < 1 ? null : h("span", { class: "unit" }, t("min"))),
    rest.length ? h("span", { class: "wait-more" }, rest.map(fmtMin).join(", ")) : null,
  );
}
const clock = (sec) => `${String(Math.floor(sec / 3600) % 24).padStart(2, "0")}:${String(Math.floor(sec / 60) % 60).padStart(2, "0")}`;
const nowSec = () => {
  const p = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Belgrade", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date());
  return Number(p.find((x) => x.type === "hour").value) * 3600 + Number(p.find((x) => x.type === "minute").value) * 60;
};
const schedNote = () => {
  const n = h("div", { class: "note" }, h("span", { class: "dot", "aria-hidden": "true" }));
  const txt = h("span");
  txt.innerHTML = t("schedNote"); // static, our own string with <b>
  n.append(txt);
  return n;
};
const failed = (retry) => h("button", { class: "empty", type: "button", onclick: retry }, t("error"));

// ---------- home ----------
let stationsIndex = null;
let nearbyTimer = null;
let nearBox = null;
function renderHome() {
  header.title.textContent = t("tabSearch");
  header.subtitle.textContent = "";
  const q = $("#search").value.trim();
  if (q) return renderSearch(q);
  nearBox = h("div", { "aria-busy": "true" }, skeletonList(4));
  content.append(section(userPos ? t("nearby") : t("nearCenter")), nearBox);
  loadNearby();
}
function renderFavorites() {
  header.title.textContent = t("favorites");
  header.subtitle.textContent = "";
  const fav = favs();
  content.append(fav.length ? list(fav.map((f) => stationRow(f))) : h("div", { class: "empty" }, t("favEmpty")));
}
function renderProfile() {
  header.title.textContent = t("profile");
  header.subtitle.textContent = "";
  // Language: GlassKit segmented control with the iOS 26 gliding "droplet".
  const seg = h("div", { class: "glass-segmented glass-segmented--full glass-segmented--droplet", role: "group", "aria-label": t("language") },
    Object.keys(I18N).map((k) =>
      h("button", { class: "glass-segmented__item", type: "button", "aria-pressed": String(k === lang), onclick: () => setLang(k) },
        k === "sr" ? "Srpski" : k === "ru" ? "Русский" : "English")));
  content.append(section(t("language")), seg, h("div", { class: "attrib" }, "© OpenStreetMap · Protomaps · GTFS: Grad Beograd"));
  attachDroplet(seg);
}
// Refreshes keep the old list on screen until the new one arrives — no flash, no jump.
async function loadNearby() {
  const box = nearBox;
  const [lon, lat] = userPos ?? map.getCenter().toArray();
  try {
    const stops = await api(`/api/nearby?lat=${lat}&lon=${lon}`);
    if (current?.kind !== "home" || !box.isConnected) return;
    reveal(box, stops.length ? list(stops.map((s) => stationRow(s, true))) : h("div", { class: "empty" }, t("noDeps")));
  } catch { if (box.isConnected) reveal(box, failed(loadNearby)); }
}
function stationRow(s, withLines) {
  const sub = h("span", { class: "row-sub" }, h("span", { class: "toward" }, towardText(s)));
  if (s.distM != null) sub.append(h("span", { class: "dist" }, t("away", s.distM)));
  const lines = withLines && s.lines?.length
    ? h("span", { class: "row-lines" }, s.lines.slice(0, 4).map((l) => h("span", { class: "mini" }, chip(l, true), `${fmtMin(l.waits[0]) < 1 ? t("now") : "~" + fmtMin(l.waits[0])}`)))
    : null;
  return item({ title: s.name, subtitle: h("span", {}, sub, lines), onclick: () => openStation(s.id, { hint: s }) });
}
map.on("moveend", () => {
  if (current?.kind !== "home" || userPos || $("#search").value.trim() || !nearBox?.isConnected) return;
  clearTimeout(nearbyTimer);
  nearbyTimer = setTimeout(loadNearby, 400);
});

// ---------- search ----------
$("#search").addEventListener("input", () => { if (current.kind === "home") render(); });
$("#search").addEventListener("focus", () => { cancelRestore(); setDetent("large"); });
async function renderSearch(q) {
  content.append(section(t("stations")), skeletonList(5));
  stationsIndex ??= await api("/api/stations").catch(() => null);
  if (current?.kind !== "home" || $("#search").value.trim() !== q) return;
  if (!stationsIndex) return reveal(content, failed(() => render()));
  const norm = (s) => s.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "").replace(/đ/g, "dj");
  const nq = norm(q);
  const hits = stationsIndex.filter((s) => norm(s.name).includes(nq)).slice(0, 40);
  content.replaceChildren(section(t("stations")), hits.length ? list(hits.map((s) => stationRow(s))) : h("div", { class: "empty" }, t("noResults")));
}

// ---------- stop ----------
function openStation(id, { hint } = {}) {
  highlightStop(id);
  const view = { kind: "station", id, hint };
  if (current?.kind === "station") { current = view; render(); } // replace, don't stack stops
  else show(view);
  cancelRestore();
  if (detent === "collapsed") setDetent("medium");
}
async function renderStation(v) {
  // Title from what we already know (row or map), so the header doesn't jump when data arrives.
  header.title.textContent = v.data?.name ?? v.hint?.name ?? "";
  header.subtitle.textContent = v.hint && "toward" in v.hint ? towardText(v.hint) : "";
  const body = h("div", { "aria-busy": "true" }, skelLine("skel-note"), section(t("lines")), skeletonList(5, { lead: true, sub: false }));
  content.append(body);
  try {
    const st = await api(`/api/stations/${encodeURIComponent(v.id)}`);
    if (current !== v) return;
    v.data = st;
    header.title.textContent = st.name;
    header.subtitle.textContent = [towardText(st), userPos ? t("away", Math.round(distance(userPos, [st.lon, st.lat]))) : null].filter(Boolean).join(" · ");
    map.easeTo({ center: [st.lon, st.lat], zoom: Math.max(map.getZoom(), 16), duration: 600 });

    const parts = [];
    if (!st.live) parts.push(schedNote());
    parts.push(section(t("lines")));
    parts.push(st.lines.length
      ? list(st.lines.map((l) => item({ leading: chip(l), title: l.headsign ?? "", trailing: waitsView(l.waits, l.source === "live"), onclick: () => openTrip(l) })))
      : h("div", { class: "empty" }, t("noDeps")));
    if (st.notRunningToday.length)
      parts.push(h("div", { class: "note off" }, h("span", { class: "dot", "aria-hidden": "true" }),
        h("div", {}, h("b", {}, t("notToday")), h("div", { class: "chips" }, st.notRunningToday.map((r) => chip(r, true))))));
    reveal(body, ...parts);
  } catch { reveal(body, failed(() => render())); }
}

// ---------- trip ----------
function openTrip(line) {
  cancelRestore();
  show({ kind: "trip", tripId: line.trip_id, fromStop: line.stop_id, route: line });
  setDetent("large");
}
async function renderTrip(v) {
  const r = v.route;
  header.title.replaceChildren(h("span", { class: "trip-title" }, chip(r), v.trip?.headsign ?? r.headsign ?? ""));
  header.subtitle.textContent = t("tripSched");
  const body = h("div", { "aria-busy": "true" }, skeletonTimeline(12));
  content.append(schedNote(), body);
  api(`/api/routes/${encodeURIComponent(r.route_id)}/shape`).then((fc) => {
    for (const f of fc.features) f.properties = { ...f.properties, color: r.color };
    setLine(fc);
  }).catch(() => {});
  try {
    const trip = v.trip ?? (await api(`/api/trips/${encodeURIComponent(v.tripId)}`));
    if (current !== v) return;
    v.trip = trip;
    header.subtitle.textContent = t("stopsCount", trip.stops.length);
    const now = nowSec();
    const hereIdx = trip.stops.findIndex((s) => s.stop_id === v.fromStop);
    const tl = h("ol", { class: "timeline", style: { "--line": r.color || null } });
    trip.stops.forEach((s, i) => {
      const past = s.sec < now - 60 && now - s.sec < 12 * 3600;
      tl.append(h("li", {}, h("button", {
        class: `stop${past ? " past" : ""}${i === hereIdx ? " here" : ""}`, type: "button",
        onclick: () => s.station_id && openStation(s.station_id, { hint: { name: s.name } }),
      }, h("span", { class: "t" }, clock(s.sec)), h("span", { class: "rail" }, h("i")), h("span", { class: "n" }, s.name ?? ""))));
    });
    reveal(body, tl);
    const here = tl.querySelector(".here"); // scroll only the sheet, never the page
    if (here) content.scrollTop = here.offsetTop - content.offsetTop - content.clientHeight / 2;
  } catch { reveal(body, failed(() => render())); }
}

// ---------- location ----------
function distance([aLon, aLat], [bLon, bLat]) {
  const x = ((bLon - aLon) * Math.PI) / 180 * Math.cos(((aLat + bLat) / 2) * Math.PI / 180);
  const y = ((bLat - aLat) * Math.PI) / 180;
  return Math.sqrt(x * x + y * y) * 6371000;
}
let watching = false;
function locate(fly = true) {
  if (!navigator.geolocation) return;
  if (!watching) {
    watching = true;
    navigator.geolocation.watchPosition((p) => {
      const first = !userPos;
      userPos = [p.coords.longitude, p.coords.latitude];
      setMe(userPos);
      $("#locate").classList.add("active");
      if (first && fly) map.easeTo({ center: userPos, zoom: 16 });
      if (first && current?.kind === "home") render();
    }, () => { watching = false; $("#locate").classList.remove("active"); }, { enableHighAccuracy: true, maximumAge: 10000 });
  } else if (userPos) map.easeTo({ center: userPos, zoom: 16 });
}
$("#locate").addEventListener("click", () => locate(true));
// Ask for location only on tap (HIG: request in context), unless already granted.
navigator.permissions?.query({ name: "geolocation" }).then((p) => { if (p.state === "granted") locate(true); }).catch(() => {});

function setLang(k) {
  if (k === lang) return;
  lang = k;
  localStorage.setItem("corsa.lang", k);
  applyStaticI18n();
  restyle();
  // Let the droplet finish gliding before the home view is rebuilt.
  setTimeout(() => render(), reducedMotion.matches ? 0 : 320);
}

// ---------- start ----------
applyStaticI18n();
attachDroplet(dock.querySelector(".glass-tab-bar")); // the drop glides between tabs and follows .is-active
layoutMap();
show({ kind: "home" }, { push: false });
setDetent("medium");
// Links shared from the app: /?s=<stop_id> opens that stop.
const sharedStop = new URLSearchParams(location.search).get("s");
if (sharedStop) openStation(sharedStop);
