import { initializeApp } from "https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js";
import { getAuth, GoogleAuthProvider, signInWithPopup, signOut, onAuthStateChanged }
  from "https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js";
import { getFirestore, collection, doc, getDoc, getDocs, setDoc, addDoc, deleteDoc,
  query, where, orderBy, limit, Timestamp, serverTimestamp, getCountFromServer, writeBatch, documentId }
  from "https://www.gstatic.com/firebasejs/10.14.1/firebase-firestore.js";
import { firebaseConfig, ADMIN_EMAIL } from "/config.js";

const app = initializeApp(firebaseConfig);
const auth = getAuth(app);
const db = getFirestore(app);

/* ---------- helpers ---------- */
const $ = (s, r = document) => r.querySelector(s);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const toDate = (t) => (t && t.toDate ? t.toDate() : null);
const fmt = (t) => { const d = toDate(t); return d ? d.toLocaleString() : "-"; };
const view = $("#view");
const dlg = $("#dlg");
const gmap = (lat, lng) => `https://www.google.com/maps?q=${lat},${lng}`;
const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
// minutes since midnight; accepts "9:30", "09.30", "13:30". Hours 1-6 count as PM (college hours).
const classMin = (t) => {
  const m = String(t || "").trim().replace(".", ":").split(":");
  let h = parseInt(m[0], 10); const mi = parseInt(m[1], 10);
  if (isNaN(h) || isNaN(mi)) return 9999;
  if (h >= 1 && h <= 6) h += 12;
  return h * 60 + mi;
};
const byTimeDesc = (a, b) => (b.time?.seconds || 0) - (a.time?.seconds || 0);

const ICON = {
  dashboard: '<path d="M3 13h8V3H3zM13 21h8v-8h-8zM13 3v6h8V3zM3 21h8v-6H3z"/>',
  users: '<path d="M17 21v-2a4 4 0 0 0-4-4H7a4 4 0 0 0-4 4v2"/><circle cx="10" cy="7" r="4"/><path d="M21 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/>',
  opens: '<path d="M22 12h-4l-3 9L9 3l-3 9H2"/>',
  map: '<path d="M21 10c0 7-9 13-9 13S3 17 3 10a9 9 0 0 1 18 0z"/><circle cx="12" cy="10" r="3"/>',
  routine: '<rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18"/>',
  exams: '<path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2"/><rect x="8" y="2" width="8" height="4" rx="1"/><path d="M9 14l2 2 4-4"/>',
  activity: '<path d="M3 3v18h18"/><path d="M7 15l4-4 3 3 5-6"/>',
  chats: '<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>',
  releases: '<path d="M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"/><path d="M3.27 6.96L12 12.01l8.73-5.05M12 22.08V12"/>',
  notes: '<rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="8.5" cy="8.5" r="1.5"/><path d="M21 15l-5-5L5 21"/>',
  notices: '<path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9M13.73 21a2 2 0 0 1-3.46 0"/>',
  downloads: '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4M7 10l5 5 5-5M12 15V3"/>',
  shares: '<circle cx="18" cy="5" r="3"/><circle cx="6" cy="12" r="3"/><circle cx="18" cy="19" r="3"/><path d="M8.6 13.5l6.8 4M15.4 6.5l-6.8 4"/>',
  data: '<ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M21 12c0 1.66-4 3-9 3s-9-1.34-9-3M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5"/>',
  insights: '<path d="M3 3v18h18"/><path d="M7 15l4-4 3 3 5-6"/>',
  visitors: '<path d="M2 12s4-8 10-8 10 8 10 8-4 8-10 8-10-8-10-8z"/><circle cx="12" cy="12" r="3"/>',
  noteviews: '<rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="12" cy="12" r="3"/><path d="M3 12s3-5 9-5 9 5 9 5-3 5-9 5-9-5-9-5z"/>',
};
const ic = (k) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${ICON[k]}</svg>`;
const PAGES = [
  ["dashboard", "Dashboard"], ["insights", "Insights"], ["users", "Users"], ["opens", "App opens"], ["activity", "Activity"], ["shares", "Shares"], ["map", "Location map"],
  ["routine", "Routine"], ["exams", "Exam routine"], ["notes", "Class notes"], ["notices", "Notices"], ["downloads", "App download"], ["releases", "Releases"], ["chats", "Chat & features"], ["noteviews", "Note views"], ["visitors", "Website visitors"], ["data", "Data editor"],
];
$("#menu").innerHTML = PAGES.map(([k, t]) => `<a href="#/${k}" data-p="${k}">${ic(k)}<span>${t}</span></a>`).join("");

const avatar = (r) => r.photo
  ? `<img class="av" src="${esc(r.photo)}" referrerpolicy="no-referrer" alt="">`
  : `<span class="av">${esc((r.name || r.email || "?").trim()[0] || "?").toUpperCase()}</span>`;
const who = (r) => `<div class="who">${avatar(r)}<div><b>${esc(r.name || "(no name)")}</b><div class="muted">${esc(r.email || "")}</div></div></div>`;
const stat = (l, v, s) => `<div class="stat"><div class="lbl">${l}</div><div class="val">${v}</div><div class="sub">${s}</div></div>`;

const GROUP_EN = { "11-science": "Class 11 \u00b7 Science", "11-humanities": "Class 11 \u00b7 Humanities", "11-business": "Class 11 \u00b7 Business Studies",
  "12-science": "Class 12 \u00b7 Science", "12-humanities": "Class 12 \u00b7 Humanities", "12-business": "Class 12 \u00b7 Business Studies" };
const classPill = (k) => k && GROUP_EN[k]
  ? `<span class="pill">${GROUP_EN[k]}</span><div class="muted" style="font-size:12px">${esc(GROUPS[k] || "")}</div>`
  : '<span class="muted">Not chosen</span>';
const VIA = { "com.whatsapp": "WhatsApp", "com.whatsapp.w4b": "WhatsApp Business", "org.telegram.messenger": "Telegram",
  "com.facebook.orca": "Messenger", "com.facebook.katana": "Facebook", "com.google.android.gm": "Gmail",
  "com.google.android.apps.messaging": "Messages (SMS)", "com.android.mms": "Messages (SMS)",
  "com.instagram.android": "Instagram", "com.imo.android.imoim": "imo", "com.snapchat.android": "Snapchat" };
const viaName = (v) => (!v ? "Unknown" : VIA[v] || v);
const DOT_COLORS = ["#e6194b", "#3cb44b", "#4363d8", "#f58231", "#911eb4", "#008080", "#f032e6", "#9a6324", "#800000", "#808000", "#000075", "#d4a000"];
const uidColor = (id) => { let h = 0; for (const c of String(id)) h = (h * 31 + c.charCodeAt(0)) >>> 0; return DOT_COLORS[h % DOT_COLORS.length]; };

const toPlain = (v) => v instanceof Timestamp ? { __ts: v.toDate().toISOString() }
  : Array.isArray(v) ? v.map(toPlain)
  : v && typeof v === "object" ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, toPlain(x)])) : v;
const fromPlain = (v) => Array.isArray(v) ? v.map(fromPlain)
  : v && typeof v === "object" ? (v.__ts ? Timestamp.fromDate(new Date(v.__ts)) : Object.fromEntries(Object.entries(v).map(([k, x]) => [k, fromPlain(x)]))) : v;

function openDlg(html) { dlg.innerHTML = `<div class="dlg-body">${html}</div>`; if (!dlg.open) dlg.showModal(); }
dlg.addEventListener("click", (e) => { if (e.target === dlg) dlg.close(); });

let map = null, chart = null, charts = [];
function addBase(m) {
  const sat = L.layerGroup([
    L.tileLayer("https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}",
      { maxNativeZoom: 18, maxZoom: 20, attribution: "Imagery &copy; Esri, Maxar, Earthstar Geographics" }),
    L.tileLayer("https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}",
      { maxNativeZoom: 18, maxZoom: 20 }),
  ]);
  const street = L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", { maxZoom: 19, attribution: "&copy; OpenStreetMap contributors" });
  (localStorage.getItem("mapBase") === "Street" ? street : sat).addTo(m);
  L.control.layers({ "Satellite": sat, "Street": street }, null, { position: "topright" }).addTo(m);
  m.on("baselayerchange", (e) => localStorage.setItem("mapBase", e.name));
}
function showMap(el, points, path) {
  if (map) { map.remove(); map = null; }
  map = L.map(el).setView([23.7, 90.4], 6);
  addBase(map);
  const pts = points.filter((p) => p.lat != null && p.lng != null);
  pts.forEach((p) => L.circleMarker([p.lat, p.lng], { radius: 9, color: "#fff", weight: 3, fillColor: "#6366f1", fillOpacity: .95 }).bindPopup(p.label).addTo(map));
  if (path && pts.length > 1) L.polyline(pts.map((p) => [p.lat, p.lng]), { color: "#4f46e5", weight: 2, opacity: .5 }).addTo(map);
  if (pts.length) map.fitBounds(L.latLngBounds(pts.map((p) => [p.lat, p.lng])).pad(.2), { maxZoom: 15 });
  setTimeout(() => map && map.invalidateSize(), 150);
}

async function render(fn) {
  try { await fn(); }
  catch (e) {
    console.error(e);
    view.innerHTML = `<div class="card"><b class="err">Error: ${esc(e.code || e.message)}</b><p class="muted">${e.code === "permission-denied"
      ? "Publish the new firestore.rules and check that ADMIN_EMAIL in config.js matches the rules." : ""}</p></div>`;
  }
}

/* ---------- auth + shell ---------- */
$("#loginBtn").onclick = async () => {
  $("#loginMsg").textContent = "";
  try { await signInWithPopup(auth, new GoogleAuthProvider()); }
  catch (e) { $("#loginMsg").textContent = "Sign-in failed: " + e.code; }
};
$("#logout").onclick = () => signOut(auth);
$("#burger").onclick = () => $("#side").classList.toggle("open");
$("#theme").onclick = () => {
  const t = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
  document.documentElement.dataset.theme = t; localStorage.setItem("theme", t);
};
onAuthStateChanged(auth, (u) => {
  const ok = !!u && u.email === ADMIN_EMAIL;
  $("#login").hidden = ok; $("#shell").hidden = !ok;
  if (u && !ok) { $("#loginMsg").textContent = "This account is not the admin."; signOut(auth); return; }
  if (ok) { $("#who").textContent = u.displayName || u.email; $("#avatar").src = u.photoURL || ""; nav(); }
});
window.addEventListener("hashchange", () => { if (!$("#shell").hidden) nav(); });

function nav() {
  const raw = location.hash.replace(/^#\/?/, "") || "dashboard";
  const [name, ...rest] = raw.split("/");
  const arg = decodeURIComponent(rest.join("/"));
  const page = routes[name] ? name : "dashboard";
  const menuKey = page === "user" ? "users" : page;
  document.querySelectorAll("#menu a").forEach((a) => a.classList.toggle("on", a.dataset.p === menuKey));
  $("#title").textContent = (PAGES.find((p) => p[0] === menuKey) || [0, "Dashboard"])[1];
  $("#side").classList.remove("open");
  if (map) { map.remove(); map = null; }
  if (chart) { chart.destroy(); chart = null; }
  charts.forEach((c) => c.destroy()); charts = [];
  view.onclick = null;
  view.innerHTML = '<div class="loading">Loading...</div>';
  render(() => routes[page](arg));
}

/* ---------- dashboard ---------- */
async function dashboard() {
  const start = new Date(); start.setHours(0, 0, 0, 0);
  const week = new Date(start); week.setDate(week.getDate() - 6);
  const ts = (d) => Timestamp.fromDate(d);
  const [st, uc, tc, wk, top, recent, sc, ad] = await Promise.all([
    getDoc(doc(db, "stats", "app")),
    getCountFromServer(collection(db, "users")),
    getCountFromServer(query(collection(db, "app_opens"), where("time", ">=", ts(start)))),
    getDocs(query(collection(db, "app_opens"), where("time", ">=", ts(week)), limit(5000))),
    getDocs(query(collection(db, "users"), orderBy("openCount", "desc"), limit(5))),
    getDocs(query(collection(db, "app_opens"), orderBy("time", "desc"), limit(10))),
    getCountFromServer(collection(db, "shares")).catch(() => null),
    getDoc(doc(db, "analytics_daily", ymd(new Date()))).catch(() => null),
  ]);
  const days = [], counts = {};
  for (let i = 0; i < 7; i++) { const d = new Date(week); d.setDate(week.getDate() + i); days.push(d); counts[d.toDateString()] = 0; }
  const todayUsers = new Set();
  wk.docs.forEach((x) => {
    const r = x.data(), d = toDate(r.time); if (!d) return;
    const k = d.toDateString(); if (k in counts) counts[k]++;
    if (d >= start) todayUsers.add(r.userId);
  });
  const total = st.exists() ? (st.data().totalOpens || 0) : 0;
  const topRows = top.docs.map((d) => ({ id: d.id, ...d.data() }));
  view.innerHTML = `
    <div class="grid4">
      ${stat("Total app opens", total, "all time")}
      ${stat("Opens today", tc.data().count, "since midnight")}
      ${stat("Active users today", todayUsers.size, "unique people")}
      ${stat("Registered users", uc.data().count, "signed in at least once")}
      ${stat("Taps today", ad && ad.exists() ? sumEvt(ad.data().counts) : 0, "logged inside the app")}
      ${stat("Total shares", sc ? sc.data().count : "n/a", sc ? "app shared with friends" : "publish the latest firestore.rules")}
    </div>
    <div class="grid2">
      <div class="card"><h3>Opens in the last 7 days</h3><div class="chartbox"><canvas id="chart"></canvas></div></div>
      <div class="card"><h3>Most active users</h3>
        ${topRows.length ? `<table><tbody>${topRows.map((r) => `<tr data-id="${r.id}"><td>${who(r)}</td><td><span class="pill">${r.openCount || 0} opens</span></td></tr>`).join("")}</tbody></table>` : '<p class="muted">No data yet.</p>'}
      </div>
    </div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Latest opens</h3>
      <table><thead><tr><th>User</th><th>Time</th><th>Location</th></tr></thead><tbody>
      ${recent.docs.map((d) => d.data()).map((r) => `<tr><td>${who(r)}</td><td>${fmt(r.time)}</td><td>${r.lat != null ? `<a target="_blank" rel="noopener" href="${gmap(r.lat, r.lng)}">View map</a>` : '<span class="muted">not shared</span>'}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">No opens yet.</td></tr>'}
      </tbody></table></div>`;
  view.onclick = (e) => { const tr = e.target.closest("tr[data-id]"); if (tr) location.hash = "#/user/" + tr.dataset.id; };
  const css = getComputedStyle(document.documentElement);
  Chart.defaults.color = css.getPropertyValue("--muted").trim();
  chart = new Chart($("#chart"), {
    type: "bar",
    data: { labels: days.map((d) => d.toLocaleDateString(undefined, { weekday: "short", day: "numeric" })),
      datasets: [{ label: "Opens", data: days.map((d) => counts[d.toDateString()]), backgroundColor: "#6366f1", borderRadius: 6 }] },
    options: { maintainAspectRatio: false, plugins: { legend: { display: false } }, scales: { y: { beginAtZero: true, ticks: { precision: 0 } } } },
  });
}

/* ---------- users ---------- */
async function users() {
  const [snap, cfg] = await Promise.all([getDocs(collection(db, "users")), getDoc(doc(db, "app_config", "download")).catch(() => null)]);
  LATEST = cfg && cfg.exists() ? cfg.data().versionCode || 0 : 0;
  const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a, b) => (b.openCount || 0) - (a.openCount || 0));
  view.innerHTML = `<div class="bar"><input id="q" placeholder="Search name, email or class"><span class="muted">${rows.length} users</span></div>
    <div class="card tbl-wrap"><table><thead><tr><th>User</th><th>Class / group</th><th>Opens</th><th>Shares</th><th>App version</th><th>Last seen</th><th>Last location</th></tr></thead><tbody id="rows"></tbody></table></div>`;
  const draw = () => {
    const q = $("#q").value.toLowerCase();
    $("#rows").innerHTML = rows.filter((r) => `${r.name} ${r.email} ${GROUP_EN[r.group] || ""}`.toLowerCase().includes(q)).map((r) =>
      `<tr data-id="${r.id}"><td>${who(r)}</td><td>${classPill(r.group)}</td><td><span class="pill">${r.openCount || 0}</span></td>
       <td>${r.shareCount || 0} / 2</td><td>${verPill(r)}</td><td>${fmt(r.lastSeen)}</td>
       <td>${r.lat != null ? `<a target="_blank" rel="noopener" href="${gmap(r.lat, r.lng)}">${Number(r.lat).toFixed(3)}, ${Number(r.lng).toFixed(3)}</a>` : '<span class="muted">-</span>'}</td></tr>`).join("")
      || '<tr><td colspan="7" class="muted">No users found.</td></tr>';
  };
  $("#q").oninput = draw; draw();
  view.onclick = (e) => { const tr = e.target.closest("tr[data-id]"); if (tr && !e.target.closest("a")) location.hash = "#/user/" + tr.dataset.id; };
}

async function user(uid) {
  const [u, op, rd, sh, act] = await Promise.all([
    getDoc(doc(db, "users", uid)),
    getDocs(query(collection(db, "app_opens"), where("userId", "==", uid))),
    getDocs(query(collection(db, "notice_reads"), where("userId", "==", uid))),
    getDocs(query(collection(db, "shares"), where("userId", "==", uid))),
    getDocs(query(collection(db, "event_logs"), where(documentId(), ">=", uid + "_"), where(documentId(), "<", uid + "_\uf8ff"), limit(20))).catch(() => null),
  ]);
  const p = { id: uid, ...(u.exists() ? u.data() : {}) };
  const opens = op.docs.map((d) => d.data()).sort(byTimeDesc);
  const reads = rd.docs.map((d) => d.data()).sort(byTimeDesc);
  const shares = sh.docs.map((d) => d.data()).sort(byTimeDesc);
  const first = opens.length ? opens[opens.length - 1].time : null;
  view.innerHTML = `
    <p><a href="#/users">&larr; All users</a></p>
    <div class="card">
      <div class="profile">${avatar(p)}<div><h2 style="margin:0">${esc(p.name || "(no name)")}</h2><div class="muted">${esc(p.email || "")}</div><div class="muted" style="font-size:12px">UID ${esc(uid)}</div></div></div>
      <div class="kv">
        <div><b>Class / group</b>${classPill(p.group)}</div>
        <div><b>Total opens</b>${p.openCount || opens.length}</div>
        <div><b>First open</b>${fmt(first)}</div>
        <div><b>Last open</b>${fmt(p.lastSeen || opens[0]?.time)}</div>
        <div><b>Shares</b>${shares.length} / 2</div>
        <div><b>App version</b>${p.appBuild != null ? esc("v" + (p.appVersion || "?") + " (" + p.appBuild + ")") : "not reported yet"}${p.appUpdatedAt ? "<div class=\"muted\" style=\"font-size:12px\">updated " + esc(fmt(p.appUpdatedAt)) + "</div>" : ""}</div>
        <div><b>Notices seen</b>${reads.length}</div>
      </div>
      <div class="row"><button class="ghost" id="rawedit">Edit raw profile data</button></div>
    </div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Shared the app with (${shares.length})</h3>
      <table><thead><tr><th>Friend</th><th>Via</th><th>Time</th></tr></thead><tbody>
      ${shares.map((x) => `<tr><td><b>${esc(x.friend)}</b></td><td>${esc(viaName(x.via))}</td><td>${fmt(x.time)}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">No shares yet.</td></tr>'}
      </tbody></table></div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Recent activity in the app</h3>
      <table><thead><tr><th>Time</th><th>Action</th><th>Details</th></tr></thead><tbody>
      ${flatEvents(act ? act.docs.map((d) => d.data()) : []).slice(0, 60).map((e) => `<tr><td>${esc(new Date(e.t).toLocaleString())}</td><td>${esc(evLabel(e.e))}</td><td class="muted">${esc(evDetail(e.d))}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">No activity logged yet.</td></tr>'}
      </tbody></table></div>
    <div class="card"><h3>Location history (${opens.filter((o) => o.lat != null).length} points)</h3><div id="map"></div></div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">App open history (${opens.length})</h3>
      <table><thead><tr><th>Time</th><th>Location</th></tr></thead><tbody>
      ${opens.slice(0, 300).map((o) => `<tr><td>${fmt(o.time)}</td><td>${o.lat != null ? `<a target="_blank" rel="noopener" href="${gmap(o.lat, o.lng)}">${Number(o.lat).toFixed(4)}, ${Number(o.lng).toFixed(4)}</a>` : '<span class="muted">not shared</span>'}</td></tr>`).join("") || '<tr><td colspan="2" class="muted">No opens logged.</td></tr>'}
      </tbody></table></div>`;
  showMap($("#map"), [...opens].reverse().map((o) => ({ lat: o.lat, lng: o.lng, label: esc(fmt(o.time)) })), true);
  $("#rawedit").onclick = () => editDoc("users", uid, u.exists() ? u.data() : {}, () => render(() => user(uid)));
}

/* ---------- opens + map ---------- */
function rangeBar(extra = "") {
  const to = new Date(), from = new Date(); from.setDate(to.getDate() - 6);
  return `<div class="bar"><label>From <input type="date" id="from" value="${ymd(from)}"></label>
    <label>To <input type="date" id="to" value="${ymd(to)}"></label>
    <input id="q" placeholder="Filter by name or email">${extra}<button id="go">Load</button></div>`;
}
async function loadRange() {
  const from = new Date($("#from").value + "T00:00:00"), to = new Date($("#to").value + "T23:59:59.999");
  const q = $("#q").value.toLowerCase();
  const s = await getDocs(query(collection(db, "app_opens"),
    where("time", ">=", Timestamp.fromDate(from)), where("time", "<=", Timestamp.fromDate(to)),
    orderBy("time", "desc"), limit(3000)));
  return s.docs.map((d) => ({ id: d.id, ...d.data() })).filter((r) => !q || `${r.name} ${r.email}`.toLowerCase().includes(q));
}
function csvExport(rows) {
  const lines = [["time", "user_id", "name", "email", "lat", "lng"]].concat(rows.map((r) =>
    [toDate(r.time)?.toISOString() || "", r.userId, r.name || "", r.email || "", r.lat ?? "", r.lng ?? ""]));
  const csv = lines.map((l) => l.map((v) => `"${String(v).replace(/"/g, '""')}"`).join(",")).join("\n");
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" })); a.download = "app_opens.csv"; a.click();
}

async function opens() {
  view.innerHTML = rangeBar('<button class="ghost" id="csv">Export CSV</button>') + '<div id="out"></div>';
  let rows = [];
  const load = async () => {
    $("#out").innerHTML = '<div class="loading">Loading...</div>';
    rows = await loadRange();
    const per = {};
    rows.forEach((r) => { const k = r.userId; per[k] = per[k] || { ...r, n: 0 }; per[k].n++; });
    const list = Object.values(per).sort((a, b) => b.n - a.n);
    const max = list[0]?.n || 1;
    $("#out").innerHTML = `
      <div class="grid4">${stat("Opens in range", rows.length, "max 3000 shown")}${stat("Unique users", list.length, "opened the app")}
        ${stat("With location", rows.filter((r) => r.lat != null).length, "opens that shared location")}
        ${stat("Passive", rows.filter((r) => r.locSource === "passive").length, "saved fix, 2 hours or newer")}
        ${stat("Active (old app)", rows.filter((r) => r.locSource === "active").length, "older versions asked the phone")}
        ${stat("Stale / none", rows.filter((r) => r.locSource === "stale" || r.locSource === "none").length, "old fix or no fix")}</div>
      <div class="grid2">
        <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Opens per user</h3><table><tbody>
          ${list.map((r) => `<tr data-id="${r.userId}"><td>${who(r)}</td><td style="width:35%"><div class="meter"><i style="width:${(r.n / max) * 100}%"></i></div></td><td><b>${r.n}</b></td></tr>`).join("") || '<tr><td class="muted">No opens in this range.</td></tr>'}
        </tbody></table></div>
        <div class="card tbl-wrap" style="max-height:520px;overflow:auto"><h3 style="padding:8px 10px 0">Open log</h3><table><tbody>
          ${rows.slice(0, 500).map((r) => `<tr><td>${esc(r.name || r.email || "")}<div class="muted">${fmt(r.time)}</div></td><td>${r.lat != null ? `<a target="_blank" rel="noopener" href="${gmap(r.lat, r.lng)}">map</a>` : ""} ${locBadge(r.locSource)}</td></tr>`).join("")}
        </tbody></table></div>
      </div>`;
  };
  $("#go").onclick = () => render(load);
  $("#csv").onclick = () => csvExport(rows);
  view.onclick = (e) => { const tr = e.target.closest("tr[data-id]"); if (tr) location.hash = "#/user/" + tr.dataset.id; };
  await load();
}

async function mapPage() {
  const to = new Date(), from = new Date(); from.setDate(to.getDate() - 6);
  view.innerHTML = `<div class="bar">
      <select id="mode"><option value="latest">Latest location of every user</option><option value="range">All opens in a date range</option></select>
      <span id="rng" hidden style="display:contents"><label>From <input type="date" id="from" value="${ymd(from)}"></label><label>To <input type="date" id="to" value="${ymd(to)}"></label></span>
      <input id="q" placeholder="Filter by name or email">
      <label><input type="checkbox" id="names" checked> Show names</label>
      <button id="go">Load</button><span class="muted" id="mapinfo"></span></div>
    <div class="mapwrap"><div id="map"></div><div class="card legend" id="legend"></div></div>`;
  let pts = [];
  const draw = () => {
    if (map) { map.remove(); map = null; }
    map = L.map("map").setView([23.7, 90.4], 6);
    addBase(map);
    const latest = $("#mode").value === "latest", names = $("#names").checked;
    const mk = {}, agg = {}, grp = {};
    pts.forEach((p) => { if (p.lat != null) (grp[p.lat.toFixed(4) + "," + p.lng.toFixed(4)] ||= []).push(p); });
    pts.forEach((p) => {
      const a = (agg[p.key] = agg[p.key] || { name: p.name, color: p.color, n: 0, loc: 0 });
      a.n++; if (p.lat != null) a.loc++;
      if (p.lat == null) return;
      const m = L.circleMarker([p.lat, p.lng], { radius: 10, color: "#fff", weight: 3, fillColor: p.color, fillOpacity: 1 }).addTo(map);
      m.bindPopup(p.popup);
      if (names) {
        const g = grp[p.lat.toFixed(4) + "," + p.lng.toFixed(4)], dy = (g.indexOf(p) - (g.length - 1) / 2) * 26;
        m.bindTooltip(esc(p.name), { permanent: latest, direction: "right", offset: [14, dy], className: "dot-label" });
      }
      (mk[p.key] = mk[p.key] || []).push(m);
    });
    const all = Object.values(mk).flat();
    if (all.length) map.fitBounds(L.featureGroup(all).getBounds().pad(.25), { maxZoom: 15 });
    setTimeout(() => map && map.invalidateSize(), 150);
    const list = Object.entries(agg).sort((x, y) => x[1].name.localeCompare(y[1].name));
    $("#legend").innerHTML = `<h3>${list.length} users</h3>` + (list.map(([k, a]) =>
      `<div class="li" data-k="${esc(k)}"><span class="dot" style="background:${a.color}"></span><span style="flex:1">${esc(a.name)}</span>
       <span class="muted">${latest ? (a.loc ? "" : "no location") : a.loc + " opens"}</span></div>`).join("") || '<p class="muted">No data.</p>');
    $("#legend").onclick = (e) => {
      const li = e.target.closest(".li"); if (!li) return;
      const m = (mk[li.dataset.k] || [])[0];
      if (m) { map.flyTo(m.getLatLng(), 15); m.openPopup(); }
    };
    $("#mapinfo").textContent = `${all.length} dots on the map`;
  };
  const load = async () => {
    const latest = $("#mode").value === "latest";
    $("#rng").hidden = latest;
    const q = $("#q").value.toLowerCase();
    if (latest) {
      const s2 = await getDocs(collection(db, "users"));
      pts = s2.docs.map((d) => ({ id: d.id, ...d.data() })).filter((r) => !q || `${r.name} ${r.email}`.toLowerCase().includes(q)).map((r) => ({
        key: r.id, name: r.name || r.email || "User", lat: r.lat, lng: r.lng, color: uidColor(r.id),
        popup: `<b>${esc(r.name || "")}</b><br>${esc(r.email || "")}<br>${esc(GROUP_EN[r.group] || "Class not chosen")}<br>Last seen: ${esc(fmt(r.lastSeen))}<br>Opens: ${r.openCount || 0}<br>Location: ${esc(r.locSource || "unknown")}${r.locAccuracy != null ? " &plusmn;" + Math.round(r.locAccuracy) + " m" : ""}`,
      }));
    } else {
      const rows = await loadRange();
      pts = rows.map((r) => ({ key: r.userId, name: r.name || r.email || "User", lat: r.lat, lng: r.lng, color: uidColor(r.userId),
        popup: `<b>${esc(r.name || r.email || "")}</b><br>${esc(fmt(r.time))}<br>Location: ${esc(r.locSource || "unknown")}${r.locAccuracy != null ? " &plusmn;" + Math.round(r.locAccuracy) + " m" : ""}` }));
    }
    draw();
  };
  $("#go").onclick = () => render(load);
  $("#mode").onchange = () => render(load);
  $("#names").onchange = () => draw();
  await load();
}

/* ---------- routine ---------- */
const GROUPS = { "11-science": "একাদশ বিজ্ঞান", "11-humanities": "একাদশ মানবিক", "11-business": "একাদশ ব্যবসায় শিক্ষা",
  "12-science": "দ্বাদশ বিজ্ঞান", "12-humanities": "দ্বাদশ মানবিক", "12-business": "দ্বাদশ ব্যবসায় শিক্ষা" };
const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday"];

async function routine(arg) {
  const group = GROUPS[arg] ? arg : "12-science";
  const snap = await getDocs(query(collection(db, "routine"), where("group", "==", group)));
  const items = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  view.innerHTML = `<div class="bar"><select id="g">${Object.entries(GROUPS).map(([k, v]) => `<option value="${k}" ${k === group ? "selected" : ""}>${v}</option>`).join("")}</select>
    <button id="new">+ Add class</button><span class="muted">${items.length} classes</span></div>
    ${DAYS.map((d) => {
      const list = items.filter((r) => r.day === d).sort((a, b) => classMin(a.start) - classMin(b.start));
      return `<div class="card tbl-wrap"><div class="day" style="padding:6px 10px 0">${d}</div><table><tbody>
        ${list.map((r) => `<tr><td style="width:130px"><b>${esc(r.start)}-${esc(r.end)}</b></td><td>${esc(r.subject)}</td><td class="muted">Room ${esc(r.room || "-")}</td><td class="muted">${esc(r.teacher || "")}</td>
          <td style="text-align:right;white-space:nowrap"><button class="ghost" data-edit="${r.id}">Edit</button> <button class="danger" data-del="${r.id}">Delete</button></td></tr>`).join("") || '<tr><td class="muted">No classes.</td></tr>'}
      </tbody></table></div>`;
    }).join("")}`;
  $("#g").onchange = (e) => { location.hash = "#/routine/" + e.target.value; };
  $("#new").onclick = () => classDialog(group, null);
  view.onclick = async (e) => {
    const ed = e.target.dataset.edit, del = e.target.dataset.del;
    if (ed) classDialog(group, items.find((x) => x.id === ed));
    if (del && confirm("Delete this class?")) { await deleteDoc(doc(db, "routine", del)); render(() => routine(group)); }
  };
}
function classDialog(group, r) {
  const v = r || { group, day: "Sunday" };
  openDlg(`<h3>${r ? "Edit class" : "Add class"}</h3>
    <select id="f-group">${Object.entries(GROUPS).map(([k, t]) => `<option value="${k}" ${k === v.group ? "selected" : ""}>${t}</option>`).join("")}</select>
    <select id="f-day">${DAYS.map((d) => `<option ${d === v.day ? "selected" : ""}>${d}</option>`).join("")}</select>
    <div class="form"><label>Start <input type="time" id="f-start" value="${esc(v.start || "")}"></label><label>End <input type="time" id="f-end" value="${esc(v.end || "")}"></label></div><br>
    <input id="f-subject" placeholder="Subject" value="${esc(v.subject || "")}">
    <input id="f-room" placeholder="Room (e.g. 401)" value="${esc(v.room || "")}">
    <input id="f-teacher" placeholder="Teacher name / code" value="${esc(v.teacher || "")}">
    <div id="emsg" class="err"></div>
    <div class="row"><button id="save">Save</button><button class="ghost" id="cancel">Cancel</button></div>`);
  $("#cancel").onclick = () => dlg.close();
  $("#save").onclick = async () => {
    const data = { group: $("#f-group").value, day: $("#f-day").value, start: $("#f-start").value, end: $("#f-end").value,
      subject: $("#f-subject").value.trim(), room: $("#f-room").value.trim(), teacher: $("#f-teacher").value.trim() };
    if (!data.start || !data.end || !data.subject) { $("#emsg").textContent = "Enter time and subject."; return; }
    try {
      if (r) await setDoc(doc(db, "routine", r.id), data); else await addDoc(collection(db, "routine"), data);
      dlg.close();
      if (location.hash === "#/routine/" + data.group) render(() => routine(data.group)); else location.hash = "#/routine/" + data.group;
    } catch (e) { $("#emsg").textContent = "Save failed: " + e.code; }
  };
}

/* ---------- shares ---------- */
async function shares() {
  const snap = await getDocs(query(collection(db, "shares"), orderBy("time", "desc"), limit(1000)));
  const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  const per = {};
  rows.forEach((r) => { per[r.userId] = per[r.userId] || { ...r, n: 0 }; per[r.userId].n++; });
  const list = Object.values(per).sort((a, b) => b.n - a.n);
  view.innerHTML = `
    <div class="grid4">${stat("Total shares", rows.length, "latest 1000 shown")}${stat("Users who shared", list.length, "unique people")}
      ${stat("Completed 2+ shares", list.filter((x) => x.n >= 2).length, "can use the app")}</div>
    <div class="grid2">
      <div class="card tbl-wrap" style="max-height:620px;overflow:auto"><h3 style="padding:8px 10px 0">Share log (who shared with whom)</h3>
        <table><thead><tr><th>Who shared</th><th>Shared with</th><th>Via</th><th>Time</th></tr></thead><tbody>
        ${rows.map((r) => `<tr data-id="${r.userId}"><td>${who(r)}</td><td><b>${esc(r.friend)}</b></td><td>${esc(viaName(r.via))}</td><td class="muted">${fmt(r.time)}</td></tr>`).join("") || '<tr><td colspan="4" class="muted">No shares yet.</td></tr>'}
        </tbody></table></div>
      <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Shares per user</h3><table><tbody>
        ${list.map((r) => `<tr data-id="${r.userId}"><td>${esc(r.name || r.email)}</td><td><span class="pill">${r.n}</span></td></tr>`).join("") || '<tr><td class="muted">No data.</td></tr>'}
      </tbody></table></div>
    </div>
    <p class="muted">"Shared with" is the friend name the user typed after sharing. Android does not tell the app who received it, so it cannot be verified.</p>`;
  view.onclick = (e) => { const tr = e.target.closest("tr[data-id]"); if (tr) location.hash = "#/user/" + tr.dataset.id; };
}

/* ---------- exam routine ---------- */
const BN_DAYS = ["রবিবার", "সোমবার", "মঙ্গলবার", "বুধবার", "বৃহস্পতিবার", "শুক্রবার", "শনিবার"];
const GROUP_OPTS = { all: "All classes (সব ক্লাস)", ...GROUPS };
const dayOf = (d) => (d ? BN_DAYS[new Date(d + "T00:00:00").getDay()] : "");
const dmy = (d) => String(d || "").split("-").reverse().join("/");
// keep stored times in 24-hour college hours: 12:xx AM -> 12:xx, 1-6 -> PM
const normTime = (t) => {
  const [h, m] = String(t || "").split(":");
  let hh = parseInt(h, 10);
  if (isNaN(hh)) return "";
  if (hh === 0) hh = 12; else if (hh >= 1 && hh <= 6) hh += 12;
  return String(hh).padStart(2, "0") + ":" + (m || "00");
};

async function exams() {
  const snap = await getDocs(collection(db, "exams"));
  const items = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  const today = ymd(new Date());
  view.innerHTML = `<div class="bar"><button id="new">+ Add exam</button>
    <label><input type="checkbox" id="past"> Show past exams</label><span class="muted" id="cnt"></span></div><div id="out"></div>
    <p class="muted">Students see an exam banner on the home screen only while an exam is today or coming. Past exams hide by themselves.</p>`;
  const key = (r) => `${r.title || "Exam"}|${r.group || "all"}`;
  const draw = () => {
    const rows = items.filter((r) => $("#past").checked || (r.date || "") >= today)
      .sort((a, b) => (a.date || "").localeCompare(b.date || "") || classMin(a.start) - classMin(b.start));
    $("#cnt").textContent = `${rows.length} entries`;
    $("#out").innerHTML = [...new Set(rows.map(key))].map((k) => {
      const [t, g] = k.split("|");
      const list = rows.filter((r) => key(r) === k);
      return `<div class="card tbl-wrap"><div style="padding:6px 10px 0;display:flex;gap:10px;align-items:center;flex-wrap:wrap"><h3 style="margin:0">${esc(t)}</h3><span class="pill">${esc(GROUP_OPTS[g] || g)}</span></div>
        <table><thead><tr><th>Date</th><th>Day</th><th>Time</th><th>Subject</th><th>Room</th><th></th></tr></thead><tbody>
        ${list.map((r) => `<tr style="${r.date < today ? "opacity:.55" : ""}"><td><b>${esc(dmy(r.date))}</b>${r.date === today ? ' <span class="pill">Today</span>' : ""}</td><td>${esc(dayOf(r.date))}</td>
          <td>${esc(r.start)}${r.end ? "-" + esc(r.end) : ""}</td><td>${esc(r.subject)}</td><td class="muted">${esc(r.room || "")}</td>
          <td style="text-align:right;white-space:nowrap"><button class="ghost" data-edit="${r.id}">Edit</button> <button class="danger" data-del="${r.id}">Delete</button></td></tr>`).join("")}
        </tbody></table></div>`;
    }).join("") || '<p class="muted">No exams to show.</p>';
  };
  $("#past").onchange = draw; draw();
  const refresh = () => render(exams);
  $("#new").onclick = () => examDialog(null, items, refresh);
  view.onclick = async (e) => {
    const ed = e.target.dataset.edit, del = e.target.dataset.del;
    if (ed) examDialog(items.find((x) => x.id === ed), items, refresh);
    if (del && confirm("Delete this exam entry?")) { await deleteDoc(doc(db, "exams", del)); refresh(); }
  };
}

function examDialog(r, items, done, preset) {
  const v = r || preset || { group: "all", date: ymd(new Date()) };
  const titles = [...new Set(items.map((x) => x.title).filter(Boolean))];
  openDlg(`<h3>${r ? "Edit exam" : "Add exam"}</h3>
    <input id="x-title" list="x-titles" placeholder="Exam name, e.g. Half-yearly Exam 2026" value="${esc(v.title || "")}">
    <datalist id="x-titles">${titles.map((t) => `<option value="${esc(t)}">`).join("")}</datalist>
    <select id="x-group">${Object.entries(GROUP_OPTS).map(([k, t]) => `<option value="${k}" ${k === v.group ? "selected" : ""}>${esc(t)}</option>`).join("")}</select>
    <div class="form"><label>Date <input type="date" id="x-date" value="${esc(v.date || "")}"></label>
      <label>Start <input type="time" id="x-start" value="${esc(v.start || "")}"></label>
      <label>End (optional) <input type="time" id="x-end" value="${esc(v.end || "")}"></label></div><br>
    <input id="x-subject" placeholder="Subject" value="${esc(v.subject || "")}">
    <input id="x-room" placeholder="Room / hall (optional)" value="${esc(v.room || "")}">
    <p class="muted" id="x-day"></p><div id="emsg" class="err"></div>
    <div class="row"><button id="save">Save</button>${r ? "" : '<button class="ghost" id="next">Save &amp; add next</button>'}<button class="ghost" id="cancel">Cancel</button></div>`);
  const showDay = () => { $("#x-day").textContent = $("#x-date").value ? "Day: " + dayOf($("#x-date").value) : ""; };
  $("#x-date").onchange = showDay; showDay();
  $("#cancel").onclick = () => dlg.close();
  const save = async (again) => {
    const data = { title: $("#x-title").value.trim(), group: $("#x-group").value, date: $("#x-date").value,
      start: normTime($("#x-start").value), end: $("#x-end").value ? normTime($("#x-end").value) : "",
      subject: $("#x-subject").value.trim(), room: $("#x-room").value.trim() };
    if (!data.title || !data.date || !data.start || !data.subject) { $("#emsg").textContent = "Enter exam name, date, start time and subject."; return; }
    try {
      if (r) await setDoc(doc(db, "exams", r.id), data); else await addDoc(collection(db, "exams"), data);
      if (again) {
        items.push({ ...data });
        const d = new Date(data.date + "T00:00:00");
        do { d.setDate(d.getDate() + 1); } while (d.getDay() === 5 || d.getDay() === 6); // skip Friday and Saturday
        done();
        examDialog(null, items, done, { ...data, date: ymd(d), subject: "" });
      } else { dlg.close(); done(); }
    } catch (e) { $("#emsg").textContent = "Save failed: " + e.code; }
  };
  $("#save").onclick = () => save(false);
  if (!r) $("#next").onclick = () => save(true);
}

/* ---------- class notes (pictures) ---------- */
async function shrink(file, maxSide, quality, maxChars) {
  const bmp = await createImageBitmap(file);
  let side = maxSide, q = quality, out = "";
  for (let i = 0; i < 8; i++) {
    const sc = Math.min(1, side / Math.max(bmp.width, bmp.height));
    const c = document.createElement("canvas");
    c.width = Math.max(1, Math.round(bmp.width * sc)); c.height = Math.max(1, Math.round(bmp.height * sc));
    const g = c.getContext("2d"); g.fillStyle = "#fff"; g.fillRect(0, 0, c.width, c.height); g.drawImage(bmp, 0, 0, c.width, c.height);
    out = c.toDataURL("image/jpeg", q);
    if (out.length <= maxChars) break;
    q = Math.max(.4, q - .08); side = Math.round(side * .85);
  }
  return out;
}

async function notes() {
  const snap = await getDocs(query(collection(db, "class_notes"), orderBy("createdAt", "desc"), limit(300)));
  const items = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  const rep = {};
  try {
    (await getDocs(query(collection(db, "note_reports"), limit(1000)))).docs.forEach((d) => { const n = d.data().noteId; rep[n] = (rep[n] || 0) + 1; });
  } catch (e) { /* rules not published yet */ }
  const opts = (sel) => Object.entries(GROUP_OPTS).map(([k, t]) => `<option value="${k}" ${k === sel ? "selected" : ""}>${esc(t)}</option>`).join("");
  view.innerHTML = `<div class="card"><h3>Send class notes (pictures)</h3>
      <div class="form"><select id="n-group">${opts("12-science")}</select><label>Date <input type="date" id="n-date" value="${ymd(new Date())}"></label></div><br>
      <input id="n-title" placeholder="Title, e.g. Physics - Chapter 3 (optional)" style="width:100%;margin-bottom:10px">
      <input type="file" id="n-files" accept="image/*" multiple>
      <div id="n-prev" class="thumbs" style="margin-top:10px"></div>
      <div class="row"><button id="n-up">Upload</button></div><p id="n-msg" class="muted"></p>
      <p class="muted">Pictures are compressed automatically. Students can open and download them in the app.</p></div>
    <div class="bar"><select id="n-filter"><option value="">All classes</option>${opts("")}</select><span class="muted" id="n-count"></span><button class="ghost" id="n-old">Delete old notes</button></div>
    <div id="n-list"></div>`;
  $("#n-files").onchange = () => {
    $("#n-prev").innerHTML = [...$("#n-files").files].map((f) => `<div class="thumb"><img src="${URL.createObjectURL(f)}" alt=""><div class="meta">${esc(f.name)}</div></div>`).join("");
  };
  const drawList = () => {
    const f = $("#n-filter").value;
    const rows = items.filter((n) => !f || n.group === f)
      .sort((a, b) => String(b.date || "").localeCompare(String(a.date || "")));
    $("#n-count").textContent = `${rows.length} pictures`;
    $("#n-list").innerHTML = `<div class="thumbs">${rows.map((n) => `<div class="thumb">
        <img data-open="${n.id}" src="${n.thumb || ""}" alt="">
        <div class="meta"><b>${esc(n.title || "(no title)")}</b><br>${esc(dmy(n.date))} &middot; ${esc(GROUP_OPTS[n.group] || n.group)}<br>by ${esc(n.uid ? (n.by || "student") : "Admin")} &middot; &#9829; ${n.likes || 0} &middot; &#128065; ${n.views || 0} ${rep[n.id] ? `<span class="pill" style="background:#fee2e2;color:#b91c1c">&#9873; ${rep[n.id]} reported</span>` : ""}<br>
        <button class="danger" style="padding:4px 10px;margin-top:6px" data-del="${n.id}">Delete</button></div></div>`).join("")}</div>`
      || "";
    if (!rows.length) $("#n-list").innerHTML = '<p class="muted">No pictures yet.</p>';
  };
  $("#n-filter").onchange = drawList; drawList();
  $("#n-old").onclick = async () => {
    const days = parseInt(prompt("Delete ALL notes older than how many days?", "30"), 10);
    if (!days || days < 1) return;
    const cutoff = ymd(new Date(Date.now() - days * 864e5));
    const old = items.filter((n) => (n.date || "") < cutoff);
    if (!old.length) { alert("Nothing older than " + days + " days."); return; }
    if (!confirm(`Delete ${old.length} pictures dated before ${dmy(cutoff)}? This cannot be undone.`)) return;
    for (let i = 0; i < old.length; i += 200) {
      const b = writeBatch(db);
      old.slice(i, i + 200).forEach((n) => { b.delete(doc(db, "class_notes", n.id)); b.delete(doc(db, "class_note_images", n.id)); });
      await b.commit();
    }
    render(notes);
  };
  $("#n-up").onclick = async () => {
    const files = [...$("#n-files").files];
    if (!files.length) { $("#n-msg").textContent = "Choose one or more pictures first."; return; }
    const group = $("#n-group").value, date = $("#n-date").value, title = $("#n-title").value.trim();
    if (!date) { $("#n-msg").textContent = "Choose a date."; return; }
    $("#n-up").disabled = true; let ok = 0;
    for (const f of files) {
      $("#n-msg").textContent = `Uploading ${ok + 1} of ${files.length}...`;
      try {
        const full = await shrink(f, 1600, .72, 880000);
        const thumb = await shrink(f, 360, .6, 60000);
        const ref = doc(collection(db, "class_notes"));
        const b = writeBatch(db);
        b.set(ref, { group, date, title, thumb, createdAt: serverTimestamp(), by: auth.currentUser.email });
        b.set(doc(db, "class_note_images", ref.id), { data: full });
        await b.commit(); ok++;
      } catch (e) { $("#n-msg").textContent = "Upload failed: " + (e.code || e.message); $("#n-up").disabled = false; return; }
    }
    render(notes);
  };
  view.onclick = async (e) => {
    const open = e.target.dataset.open, del = e.target.dataset.del;
    if (open) {
      const s2 = await getDoc(doc(db, "class_note_images", open));
      const src = s2.exists() ? s2.data().data : "";
      openDlg(`<img src="${src}" style="max-width:100%;border-radius:10px"><div class="row"><a class="ghost" style="padding:8px 14px;border:1px solid var(--line);border-radius:9px" download="class-note.jpg" href="${src}">Download</a><button class="ghost" id="cancel">Close</button></div>`);
      $("#cancel").onclick = () => dlg.close();
    }
    if (del && confirm("Delete this picture?")) {
      const b = writeBatch(db); b.delete(doc(db, "class_notes", del)); b.delete(doc(db, "class_note_images", del));
      await b.commit(); render(notes);
    }
  };
}

/* ---------- activity (what users tap inside the app) ---------- */
const EVENT_LABELS = {
  view_home: "Opened home screen", change_day: "Changed day", change_group: "Changed class", change_theme: "Changed theme",
  open_menu: "Opened side menu", view_about_app: "Read About the app", view_about_author: "Read About the author",
  view_privacy: "Read Privacy policy", logout: "Logged out", tap_sign_in: "Tapped Sign in", tap_allow_location: "Tapped Allow location",
  tap_share_app: "Tapped Share app", tap_invite_friends: "Tapped Invite friends", tap_class_notes: "Tapped Class notes",
  view_notes: "Opened Class notes", view_note_picture: "Opened a note picture", download_note: "Downloaded a note", post_note: "Posted a note",
  report_note: "Reported a note", delete_note: "Deleted own note", view_exams: "Opened Exam routine", tap_exam_banner: "Tapped exam banner",
  tap_notice: "Tapped a notice", dismiss_notice: "Dismissed a notice", open_link: "Opened a link", add_class: "Added own class",
  edit_class: "Edited own class", delete_class: "Deleted own class", tap_contact: "Tapped a contact", copy_contact: "Copied a contact",
  view_page: "Opened a page",
};
const evLabel = (k) => EVENT_LABELS[k] || String(k).replace(/_/g, " ");
const evDetail = (d) => Object.entries(d || {}).map(([k, v]) => `${k}: ${v}`).join(", ");
const sumEvt = (c) => Object.entries(c || {}).reduce((n, [k, v]) => n + (k.startsWith("evt_") ? v : 0), 0);
const flatEvents = (docs) => docs.flatMap((d) => (d.events || []).map((e) => ({ ...e, name: d.name || d.email || "" }))).sort((a, b) => b.t - a.t);
const PAL = ["#6366f1", "#f97316", "#10b981", "#ec4899", "#06b6d4", "#eab308", "#8b5cf6", "#ef4444", "#14b8a6", "#64748b", "#84cc16", "#f43f5e"];
const GROUP_BY_KEY = Object.fromEntries(Object.keys(GROUPS).map((g) => ["grp_" + g.replace(/-/g, "_"), g]));

/* ---------- where a location came from ---------- */
function locBadge(src) {
  const cfg = {
    passive: ["#dcfce7", "#15803d", "A location the phone had already saved (made by another app), at most 2 hours old. The app asked for nothing."],
    active: ["#dbeafe", "#1d4ed8", "Older app versions asked the phone for a fresh low-power fix. The newest version never does."],
    stale: ["#fef3c7", "#b45309", "A saved location older than 2 hours (up to 3 days). The age is shown in the Note views log."],
    none: ["#f3f4f6", "#6b7280", "No location: permission off, location off, or no fix."],
  };
  const c = cfg[src] || ["#f3f4f6", "#6b7280", "Older record: saved before the source was tracked."];
  const label = cfg[src] ? src : "unknown";
  return `<span class="pill" style="background:${c[0]};color:${c[1]};cursor:help" title="${c[2]}">${label}</span>`;
}

function mkChart(id, type, labels, data, horizontal) {
  const css = getComputedStyle(document.documentElement);
  Chart.defaults.color = css.getPropertyValue("--muted").trim();
  const round = type === "doughnut";
  const valueAxis = { beginAtZero: true, ticks: { precision: 0 } };
  charts.push(new Chart($(id), {
    type,
    data: { labels, datasets: [{ data,
      backgroundColor: round ? PAL : (type === "line" ? "rgba(99,102,241,.15)" : "#6366f1"),
      borderColor: type === "line" ? "#6366f1" : undefined, fill: type === "line", tension: .3, borderRadius: type === "bar" ? 6 : 0 }] },
    options: { maintainAspectRatio: false, indexAxis: horizontal ? "y" : "x", plugins: { legend: { display: round, position: "bottom" } },
      scales: round ? {} : (horizontal ? { x: valueAxis } : { y: valueAxis }) },
  }));
}

async function activity(arg) {
  const days = [7, 14, 30].includes(parseInt(arg, 10)) ? parseInt(arg, 10) : 14;
  const end = new Date(), start = new Date(); start.setDate(end.getDate() - (days - 1));
  const [snap, feed] = await Promise.all([
    getDocs(query(collection(db, "analytics_daily"), where(documentId(), ">=", ymd(start)), where(documentId(), "<=", ymd(end)))),
    getDocs(query(collection(db, "event_logs"), orderBy("time", "desc"), limit(40))),
  ]);
  const byDay = {};
  snap.docs.forEach((d) => { byDay[d.id] = d.data().counts || {}; });
  const tot = {}, perDay = [];
  for (let i = 0; i < days; i++) {
    const d = new Date(start); d.setDate(start.getDate() + i);
    const c = byDay[ymd(d)] || {};
    Object.entries(c).forEach(([k, v]) => { tot[k] = (tot[k] || 0) + v; });
    perDay.push([d.toLocaleDateString(undefined, { day: "numeric", month: "short" }), sumEvt(c)]);
  }
  const pick = (prefix) => Object.entries(tot).filter(([k]) => k.startsWith(prefix)).sort((a, b) => b[1] - a[1]);
  const actions = pick("evt_").slice(0, 14), groups = pick("grp_"), themes = pick("theme_");
  const dayTaps = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday"].map((d) => tot["day_" + d] || 0);
  const hours = Array.from({ length: 24 }, (_, h) => tot["hour_" + String(h).padStart(2, "0")] || 0);
  const total = perDay.reduce((n, x) => n + x[1], 0);
  const feedRows = flatEvents(feed.docs.map((d) => d.data())).slice(0, 80);
  view.innerHTML = `<div class="bar">${[7, 14, 30].map((n) => `<a class="pill" style="padding:6px 14px;${n === days ? "background:var(--accent);color:#fff" : ""}" href="#/activity/${n}">${n} days</a>`).join("")}
      <button class="ghost" id="purge">Delete old event logs</button></div>
    <div class="grid4">
      ${stat("Total taps", total, `last ${days} days`)}
      ${stat("Average per day", Math.round(total / days), "taps")}
      ${stat("Most used action", actions[0] ? esc(evLabel(actions[0][0].slice(4))) : "-", actions[0] ? actions[0][1] + " times" : "no data yet")}
      ${stat("Most popular class", groups[0] ? esc(GROUPS[GROUP_BY_KEY[groups[0][0]]] || groups[0][0]) : "-", groups[0] ? groups[0][1] + " selections" : "no data yet")}
    </div>
    ${total ? "" : '<p class="muted">No activity logged yet. Update the app, open it and tap around, then come back. Events are sent in batches, so they can take up to 10 minutes, or until the app goes to the background.</p>'}
    <div class="grid2">
      <div class="card"><h3>Taps per day</h3><div class="chartbox"><canvas id="c1"></canvas></div></div>
      <div class="card"><h3>Class selected</h3><div class="chartbox"><canvas id="c3"></canvas></div></div>
    </div>
    <div class="grid2">
      <div class="card"><h3>Most used actions</h3><div class="chartbox" style="height:360px"><canvas id="c2"></canvas></div></div>
      <div class="card"><h3>Day tabs tapped</h3><div class="chartbox"><canvas id="c4"></canvas></div></div>
    </div>
    <div class="grid2">
      <div class="card"><h3>Activity by hour of day</h3><div class="chartbox"><canvas id="c5"></canvas></div></div>
      <div class="card"><h3>Themes chosen</h3><div class="chartbox"><canvas id="c6"></canvas></div></div>
    </div>
    <div class="card tbl-wrap" style="max-height:520px;overflow:auto"><h3 style="padding:8px 10px 0">Latest activity (all users)</h3>
      <table><thead><tr><th>Time</th><th>User</th><th>Action</th><th>Details</th></tr></thead><tbody>
      ${feedRows.map((e) => `<tr><td>${esc(new Date(e.t).toLocaleString())}</td><td>${esc(e.name)}</td><td>${esc(evLabel(e.e))}</td><td class="muted">${esc(evDetail(e.d))}</td></tr>`).join("") || '<tr><td colspan="4" class="muted">Nothing yet.</td></tr>'}
      </tbody></table></div>`;
  mkChart("#c1", "line", perDay.map((x) => x[0]), perDay.map((x) => x[1]));
  mkChart("#c2", "bar", actions.map(([k]) => evLabel(k.slice(4))), actions.map(([, v]) => v), true);
  mkChart("#c3", "doughnut", groups.map(([k]) => GROUPS[GROUP_BY_KEY[k]] || k), groups.map(([, v]) => v));
  mkChart("#c4", "bar", ["Sun", "Mon", "Tue", "Wed", "Thu"], dayTaps);
  mkChart("#c5", "bar", hours.map((_, h) => String(h).padStart(2, "0")), hours);
  mkChart("#c6", "doughnut", themes.map(([k]) => k.slice(6)), themes.map(([, v]) => v));
  $("#purge").onclick = async () => {
    const n = parseInt(prompt("Delete raw event logs older than how many days? (The charts keep their totals.)", "14"), 10);
    if (!n || n < 1) return;
    if (!confirm(`Delete event logs older than ${n} days?`)) return;
    const cutoff = Timestamp.fromDate(new Date(Date.now() - n * 864e5));
    let removed = 0;
    for (;;) {
      const s2 = await getDocs(query(collection(db, "event_logs"), where("time", "<", cutoff), limit(400)));
      if (s2.empty) break;
      const b = writeBatch(db); s2.docs.forEach((d) => b.delete(d.ref)); await b.commit(); removed += s2.size;
    }
    alert(`Deleted ${removed} log entries.`); render(() => activity(days));
  };
}

/* ---------- releases: version history and who runs which version ---------- */
let LATEST = 0;
const verPill = (r) => r.appBuild == null
  ? '<span class="muted">-</span>'
  : `<span class="pill" style="${LATEST && r.appBuild < LATEST ? "background:#fee2e2;color:#b91c1c" : ""}">v${esc(r.appVersion || "?")} (${r.appBuild})</span>${LATEST && r.appBuild < LATEST ? ' <span class="muted" style="font-size:12px">outdated</span>' : ""}`;
const VIA_LABEL = { "in-app": "In-app update", manual: "Manual install or update", first_seen: "First report from this phone" };

async function releases() {
  const [rel, cfg, us, upd] = await Promise.all([
    getDocs(collection(db, "app_releases")),
    getDoc(doc(db, "app_config", "download")),
    getDocs(collection(db, "users")),
    getDocs(query(collection(db, "app_updates"), orderBy("time", "desc"), limit(150))).catch(() => null),
  ]);
  const latest = cfg.exists() ? cfg.data().versionCode || 0 : 0;
  const latestName = cfg.exists() ? cfg.data().version || "" : "";
  LATEST = latest;
  const list = rel.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a, b) => (b.versionCode || 0) - (a.versionCode || 0));
  const people = us.docs.map((d) => ({ id: d.id, ...d.data() }));
  const known = people.filter((p) => p.appBuild != null);
  const older = known.filter((p) => latest && p.appBuild < latest).sort((a, b) => (b.lastSeen?.seconds || 0) - (a.lastSeen?.seconds || 0));
  const onLatest = known.length - older.length;
  const byVer = {};
  known.forEach((p) => { const k = `v${p.appVersion || "?"} (${p.appBuild})`; byVer[k] = (byVer[k] || 0) + 1; });
  const verKeys = Object.keys(byVer).sort();
  const updRows = upd ? upd.docs.map((d) => d.data()) : [];
  const perDay = {};
  for (let i = 13; i >= 0; i--) { const d = new Date(); d.setDate(d.getDate() - i); perDay[ymd(d)] = 0; }
  updRows.forEach((u) => { const t = toDate(u.time); if (t && ymd(t) in perDay) perDay[ymd(t)]++; });
  const base = location.origin;
  view.innerHTML = `
    <div class="grid4">
      ${stat("Latest version", latest ? esc("v" + latestName) : "-", latest ? "version code " + latest : "set it in App download")}
      ${stat("On the latest version", onLatest, "users")}
      ${stat("On an older version", older.length, "users who should update")}
      ${stat("Not reported yet", people.length - known.length, "have not opened the new app")}
    </div>
    <div class="grid2">
      <div class="card"><h3>Versions in use</h3><div class="chartbox"><canvas id="rv1"></canvas></div></div>
      <div class="card"><h3>Updates per day (last 14 days)</h3><div class="chartbox"><canvas id="rv2"></canvas></div></div>
    </div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Using an older version (${older.length})</h3>
      <table><thead><tr><th>User</th><th>Version</th><th>Last opened</th></tr></thead><tbody>
      ${older.map((r) => `<tr data-id="${r.id}">${`<td>${who(r)}</td>`}<td>${verPill(r)}</td><td>${fmt(r.lastSeen)}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">Everyone who reported is on the latest version.</td></tr>'}
      </tbody></table></div>
    <div class="card tbl-wrap" style="max-height:480px;overflow:auto"><h3 style="padding:8px 10px 0">Update log (who updated, and when)</h3>
      <table><thead><tr><th>Time</th><th>User</th><th>From</th><th>To</th><th>How</th></tr></thead><tbody>
      ${updRows.map((u) => `<tr><td>${fmt(u.time)}</td><td>${esc(u.name || u.email || "")}</td><td>${u.fromBuild ? "code " + u.fromBuild : "-"}</td><td><b>v${esc(u.version || "")}</b> (${u.toBuild})</td><td>${esc(VIA_LABEL[u.via] || u.via || "")}</td></tr>`).join("") || '<tr><td colspan="5" class="muted">No updates logged yet.</td></tr>'}
      </tbody></table></div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Release history</h3>
      <p class="muted" style="padding:0 10px">Public page: <a href="${base}/versions.html" target="_blank" rel="noopener">${base}/versions.html</a>. New releases are added when you press Save on the App download page.</p>
      <table><thead><tr><th>Version</th><th>Code</th><th>Date</th><th>Size</th><th>Notes</th><th></th></tr></thead><tbody>
      ${list.map((r) => `<tr style="${r.hidden ? "opacity:.5" : ""}"><td><b>v${esc(r.version || "")}</b>${r.versionCode === latest ? ' <span class="pill">Latest</span>' : ""}${r.hidden ? ' <span class="muted">(hidden)</span>' : ""}</td>
        <td>${r.versionCode || ""}</td><td>${fmt(r.createdAt)}</td><td>${esc(r.size || "")}</td><td class="muted">${esc(String(r.notes || "").slice(0, 80))}</td>
        <td style="text-align:right;white-space:nowrap"><a href="${esc(r.url || "#")}" target="_blank" rel="noopener">APK</a>
        <button class="ghost" data-hide="${r.id}">${r.hidden ? "Show" : "Hide"}</button> <button class="danger" data-del="${r.id}">Delete</button></td></tr>`).join("") || '<tr><td colspan="6" class="muted">No releases yet. Fill in the Version code on the App download page and press Save.</td></tr>'}
      </tbody></table></div>`;
  mkChart("#rv1", "doughnut", verKeys, verKeys.map((k) => byVer[k]));
  mkChart("#rv2", "bar", Object.keys(perDay).map((d) => dmy(d).slice(0, 5)), Object.values(perDay));
  view.onclick = async (e) => {
    const tr = e.target.closest("tr[data-id]");
    const hide = e.target.dataset.hide, del = e.target.dataset.del;
    if (hide) { const r = list.find((x) => x.id === hide); await setDoc(doc(db, "app_releases", hide), { hidden: !r.hidden }, { merge: true }); render(releases); }
    else if (del) { if (confirm("Remove this version from the history list? (The APK file stays on the website until you delete it from the downloads folder.)")) { await deleteDoc(doc(db, "app_releases", del)); render(releases); } }
    else if (tr && !e.target.closest("a")) location.hash = "#/user/" + tr.dataset.id;
  };
}

/* ---------- chat moderation and feature switches ---------- */
async function chats() {
  const [snap, cfg] = await Promise.all([
    getDocs(query(collection(db, "chats"), orderBy("lastTime", "desc"), limit(100))),
    getDoc(doc(db, "app_config", "features")).catch(() => null),
  ]);
  const f = cfg && cfg.exists() ? cfg.data() : {};
  const list = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  const nameOf = (c) => (c.type === "group" ? c.name || "Group" : Object.values(c.names || {}).join(" & "));
  view.innerHTML = `<div class="card"><h3>Feature switches</h3>
    <p class="muted">Turn a feature off if the app gets close to the free Firebase daily limits (Firebase Console &gt; Usage). Phones pick the change up the next time the app starts.</p>
    <div><label><input type="checkbox" id="f-chat" ${f.chat !== false ? "checked" : ""}> Chat</label></div>
    <div><label><input type="checkbox" id="f-likes" ${f.likes !== false ? "checked" : ""}> Likes and views on class notes</label></div>
    <div><label><input type="checkbox" id="f-push" ${f.push === true ? "checked" : ""}> Queue push alerts for likes and mentions (turn on only after the push worker is set up)</label></div>
    <div class="row"><button id="f-save">Save switches</button></div><p id="f-msg" class="muted"></p></div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Chats (latest 100)</h3>
      <table><thead><tr><th>Chat</th><th>Type</th><th>Members</th><th>Last message</th><th>Last activity</th><th></th></tr></thead><tbody>
      ${list.map((c) => `<tr><td><b>${esc(nameOf(c))}</b></td><td>${esc(c.type)}</td><td>${(c.members || []).length}</td>
        <td class="muted">${esc(String(c.lastMessage || "").slice(0, 60))}</td><td>${fmt(c.lastTime)}</td>
        <td style="text-align:right;white-space:nowrap"><button class="ghost" data-open="${c.id}">Read</button> <button class="danger" data-del="${c.id}">Delete</button></td></tr>`).join("") || '<tr><td colspan="6" class="muted">No chats yet.</td></tr>'}
      </tbody></table></div>`;
  $("#f-save").onclick = async () => {
    await setDoc(doc(db, "app_config", "features"), { chat: $("#f-chat").checked, likes: $("#f-likes").checked, push: $("#f-push").checked, updatedAt: serverTimestamp() }, { merge: true });
    $("#f-msg").textContent = "Saved.";
  };
  view.onclick = async (e) => {
    const open = e.target.dataset.open, del = e.target.dataset.del;
    if (open) {
      const ms = await getDocs(query(collection(db, "chats", open, "messages"), orderBy("time", "desc"), limit(100)));
      openDlg(`<h3>Messages (latest ${ms.size})</h3><div style="max-height:60vh;overflow:auto">${ms.docs.map((d) => {
        const m = d.data();
        return `<div style="padding:6px 0;border-bottom:1px solid var(--line)"><b>${esc(m.fromName || m.from)}</b> <span class="muted" style="font-size:12px">${fmt(m.time)}</span><br>${esc(m.text)}<br><button class="danger" style="padding:2px 10px;margin-top:4px" data-msg="${d.id}">Delete message</button></div>`;
      }).join("") || '<p class="muted">No messages.</p>'}</div><div class="row"><button class="ghost" id="cancel">Close</button></div>`);
      $("#cancel").onclick = () => dlg.close();
      dlg.querySelectorAll("[data-msg]").forEach((b) => {
        b.onclick = async () => { await deleteDoc(doc(db, "chats", open, "messages", b.dataset.msg)); b.closest("div").remove(); };
      });
    }
    if (del && confirm("Delete this chat and all its messages?")) {
      for (;;) {
        const s2 = await getDocs(query(collection(db, "chats", del, "messages"), limit(400)));
        if (s2.empty) break;
        const b = writeBatch(db); s2.docs.forEach((d) => b.delete(d.ref)); await b.commit();
      }
      await deleteDoc(doc(db, "chats", del)); render(chats);
    }
  };
}

/* ---------- notices ---------- */
async function notices() {
  const [ns, rs] = await Promise.all([
    getDocs(query(collection(db, "notices"), orderBy("createdAt", "desc"))),
    getDocs(query(collection(db, "notice_reads"), limit(5000))),
  ]);
  const reads = rs.docs.map((d) => d.data());
  view.innerHTML = `<div class="card"><h3>Publish a notice (shows inside the app)</h3>
      <input id="nt" placeholder="Title, e.g. Surprise vacation" style="width:100%;margin-bottom:10px">
      <textarea id="nb" rows="3" placeholder="Message"></textarea>
      <input id="nl" placeholder="Optional link (https://...) - opens when the student taps the notice" style="width:100%;margin-top:10px">
      <div class="row"><button id="pub">Publish notice</button></div><p id="nmsg" class="err"></p>
      <p class="muted">For a push alert on closed phones, also send the same text from Firebase Console &gt; Messaging, topic <b>all</b>.</p></div>
    ${ns.docs.map((d) => {
      const n = d.data(), r = reads.filter((x) => x.noticeId === d.id);
      return `<div class="card"><div style="display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap"><div><b>${esc(n.title)}</b><div class="muted">${fmt(n.createdAt)}</div></div>
        <div><span class="pill">Seen by ${r.length}</span> <button class="danger" data-del="${d.id}">Delete</button></div></div>
        <p>${esc(n.body)}</p>
        ${/^https?:\/\//i.test(n.link || "") ? `<p><a href="${esc(n.link)}" target="_blank" rel="noopener">&#128279; ${esc(n.link)}</a></p>` : ""}
        ${r.length ? `<details><summary class="muted">Who saw it</summary>${r.map((x) => `<div class="muted">${esc(x.email)} - ${fmt(x.time)}${x.lat != null ? ` - <a target="_blank" rel="noopener" href="${gmap(x.lat, x.lng)}">map</a>` : ""}</div>`).join("")}</details>` : ""}</div>`;
    }).join("") || '<p class="muted">No notices yet.</p>'}`;
  $("#pub").onclick = async () => {
    const title = $("#nt").value.trim(), body = $("#nb").value.trim();
    if (!title || !body) { $("#nmsg").textContent = "Enter title and message."; return; }
    let link = $("#nl").value.trim();
    if (link && !/^https?:\/\//i.test(link)) link = "https://" + link;
    if (link) { try { new URL(link); } catch (e) { $("#nmsg").textContent = "That link is not valid."; return; } }
    await addDoc(collection(db, "notices"), { title, body, link, createdAt: serverTimestamp() });
    if (link) alert("Published.\n\nFor a phone push alert with the same link: Firebase Console > Messaging > Additional options > Custom data, key: url, value:\n" + link);
    render(notices);
  };
  view.onclick = async (e) => {
    const del = e.target.dataset.del;
    if (del && confirm("Delete this notice?")) { await deleteDoc(doc(db, "notices", del)); render(notices); }
  };
}

/* ---------- downloads ---------- */
async function downloads() {
  const s = await getDoc(doc(db, "app_config", "download"));
  const c = s.exists() ? s.data() : {};
  const site = location.origin + "/";
  view.innerHTML = `<div class="card"><h3>Download page settings</h3>
      <p class="muted">Public page: <a href="${site}" target="_blank" rel="noopener">${site}</a></p>
      <div class="form"><label style="display:block">Version<input id="dv" value="${esc(c.version || "1.0.0")}"></label>
      <label style="display:block">File size<input id="ds" placeholder="e.g. 24 MB" value="${esc(c.size || "")}"></label></div><br>
      <div class="form"><label style="display:block">Version code (a number that must go up every release)<input id="dc" type="number" min="0" value="${esc(c.versionCode ?? "")}"></label>
      <label style="display:block">Force update below this code (optional)<input id="dm" type="number" min="0" value="${esc(c.minVersionCode ?? "")}"></label></div><br>
      <label style="display:block">APK SHA-256 (optional, makes the in-app update check the file)<input id="dh" style="width:100%" placeholder="paste the output of sha256sum" value="${esc(c.sha256 || "")}"></label><br>
      <label style="display:block">GitHub releases repository (owner/name)<input id="dr" style="width:100%" value="${esc(c.repo || "bayazid-bit/rgc-routine-releases")}"></label><br>
      <label style="display:block">APK download link (release.sh prints it; each version keeps its own link, so older versions stay downloadable)<input id="du" style="width:100%" value="${esc(c.url || "")}"></label>
      <p class="muted" id="dhint" style="margin:6px 0 12px"></p>
      <label style="display:block">What's new<textarea id="dn" rows="4">${esc(c.notes || "")}</textarea></label>
      <div class="row"><button id="dsave">Save</button><a class="ghost" style="padding:8px 14px;border:1px solid var(--line);border-radius:9px" href="${site}" target="_blank" rel="noopener">Open public page</a></div>
      <p id="dmsg" class="muted"></p></div>
    <div class="card"><h3>How to publish a new version</h3>
      <pre class="code">flutter build apk --release --build-name 1.0.1 --build-number 2 --target-platform android-arm,android-arm64 --no-shrink
bash release.sh 1.0.1 2 "What is new in this version"</pre>
      <p class="muted">release.sh uploads the APK to GitHub and prints the download link and SHA-256. Paste them above and press Save. Use a higher build number every time, and type the same number as "Version code". When you save, phones with an older version are asked to update, and the version is added to the public history page. Last updated: ${fmt(c.updatedAt)}</p></div>`;
  const hint = () => {
    const v = $("#dv").value.trim() || "x.y.z", n = $("#dc").value.trim() || "N";
    const repo = $("#dr").value.trim() || "owner/repo";
    const u = `https://github.com/${repo}/releases/download/v${v}-${n}/rgc-routine-${v}-${n}.apk`;
    $("#dhint").innerHTML = `Link for this version: <b>${esc(u)}</b> <button class="ghost" id="duse" style="padding:3px 10px">Use this link</button>`;
    $("#duse").onclick = () => { $("#du").value = u; };
  };
  ["dv", "dc", "dr"].forEach((id) => { $("#" + id).oninput = hint; }); hint();
  $("#dsave").onclick = async () => {
    await setDoc(doc(db, "app_config", "download"), { version: $("#dv").value.trim(), size: $("#ds").value.trim(),
      url: $("#du").value.trim(), notes: $("#dn").value,
      versionCode: parseInt($("#dc").value, 10) || 0, minVersionCode: parseInt($("#dm").value, 10) || 0,
      sha256: $("#dh").value.trim().toLowerCase(), repo: $("#dr").value.trim(), updatedAt: serverTimestamp() }, { merge: true });
    const code = parseInt($("#dc").value, 10) || 0;
    if (code > 0) {
      const rr = doc(db, "app_releases", String(code));
      const ex = await getDoc(rr);
      await setDoc(rr, { versionCode: code, version: $("#dv").value.trim(), size: $("#ds").value.trim(), url: $("#du").value.trim(),
        notes: $("#dn").value, sha256: $("#dh").value.trim().toLowerCase(), ...(ex.exists() ? {} : { createdAt: serverTimestamp(), hidden: false }) }, { merge: true });
    }
    $("#dmsg").textContent = code > 0 ? "Saved, and added to the version history." : "Saved. (Add a version code to keep it in the version history.)";
  };
}

/* ---------- raw data editor ---------- */
const COLS = ["routine", "notices", "users", "app_opens", "shares", "exams", "class_notes", "note_reports", "analytics_daily", "event_logs", "app_releases", "app_updates", "chats", "profiles", "push_queue", "notice_reads", "stats", "app_config"];
async function data(arg) {
  const col = COLS.includes(arg) ? arg : "routine";
  const q = col === "app_opens" ? query(collection(db, col), orderBy("time", "desc"), limit(200)) : query(collection(db, col), limit(200));
  const snap = await getDocs(q);
  const docs = Object.fromEntries(snap.docs.map((d) => [d.id, d.data()]));
  view.innerHTML = `<div class="bar"><select id="c">${COLS.map((x) => `<option ${x === col ? "selected" : ""}>${x}</option>`).join("")}</select>
    <button id="add">+ New document</button><span class="muted">${snap.size} documents (max 200 shown)</span></div>
    <div class="card tbl-wrap"><table><thead><tr><th>Document ID</th><th>Data</th></tr></thead><tbody>
    ${snap.docs.map((d) => `<tr data-id="${esc(d.id)}"><td><code>${esc(d.id)}</code></td><td class="muted">${esc(JSON.stringify(toPlain(d.data())).slice(0, 160))}</td></tr>`).join("") || '<tr><td colspan="2" class="muted">Empty collection.</td></tr>'}
    </tbody></table></div>`;
  $("#c").onchange = (e) => { location.hash = "#/data/" + e.target.value; };
  const refresh = () => render(() => data(col));
  $("#add").onclick = () => editDoc(col, null, {}, refresh);
  view.onclick = (e) => { const tr = e.target.closest("tr[data-id]"); if (tr) editDoc(col, tr.dataset.id, docs[tr.dataset.id], refresh); };
}
function editDoc(col, id, obj, done) {
  openDlg(`<h3>${esc(col)} / ${esc(id || "(new document)")}</h3>
    ${id ? "" : '<input id="did" placeholder="Document ID (leave empty for automatic)">'}
    <textarea id="json" rows="16">${esc(JSON.stringify(toPlain(obj), null, 2))}</textarea>
    <p class="muted">Dates appear as {"__ts": "2026-01-01T00:00:00.000Z"} and are converted back when you save.</p>
    <div id="emsg" class="err"></div>
    <div class="row"><button id="save">Save</button>${id ? '<button class="danger" id="del">Delete</button>' : ""}<button class="ghost" id="cancel">Cancel</button></div>`);
  $("#cancel").onclick = () => dlg.close();
  $("#save").onclick = async () => {
    try {
      const parsed = fromPlain(JSON.parse($("#json").value));
      if (id) await setDoc(doc(db, col, id), parsed);
      else { const nid = $("#did").value.trim(); if (nid) await setDoc(doc(db, col, nid), parsed); else await addDoc(collection(db, col), parsed); }
      dlg.close(); done && done();
    } catch (e) { $("#emsg").textContent = "Could not save: " + (e.code || e.message); }
  };
  if (id) $("#del").onclick = async () => {
    if (!confirm("Delete this document permanently?")) return;
    await deleteDoc(doc(db, col, id)); dlg.close(); done && done();
  };
}


/* ---------- website visitors (written by the public website) ---------- */
function uaInfo(ua) {
  ua = ua || "";
  const os = /Android/i.test(ua) ? "Android" : /iPhone|iPad|iOS/i.test(ua) ? "iOS" : /Windows/i.test(ua) ? "Windows"
    : /Mac OS/i.test(ua) ? "macOS" : /Linux/i.test(ua) ? "Linux" : "Other";
  const br = /Edg\//i.test(ua) ? "Edge" : /OPR\/|Opera/i.test(ua) ? "Opera" : /SamsungBrowser/i.test(ua) ? "Samsung"
    : /Firefox/i.test(ua) ? "Firefox" : /Chrome/i.test(ua) ? "Chrome" : /Safari/i.test(ua) ? "Safari" : "Other";
  return { os, br };
}
const tally = (arr) => Object.entries(arr.reduce((m, k) => ((m[k] = (m[k] || 0) + 1), m), {})).sort((a, b) => b[1] - a[1]);

async function visitors() {
  const [totalSnap, snap] = await Promise.all([
    getCountFromServer(collection(db, "website_visits")),
    getDocs(query(collection(db, "website_visits"), orderBy("time", "desc"), limit(300))),
  ]);
  const total = totalSnap.data().count;
  const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  const startToday = new Date(); startToday.setHours(0, 0, 0, 0);
  const today = rows.filter((r) => (toDate(r.time) || 0) >= startToday).length;
  const ips = new Set(rows.map((r) => r.ip).filter((x) => x && x !== "unknown"));
  const mobile = rows.filter((r) => r.device === "mobile").length;
  const countries = tally(rows.map((r) => r.country || "Unknown")).slice(0, 8);
  const systems = tally(rows.map((r) => uaInfo(r.userAgent).os));
  const days = {};
  for (let i = 13; i >= 0; i--) { const d = new Date(); d.setDate(d.getDate() - i); days[ymd(d)] = 0; }
  rows.forEach((r) => { const d = toDate(r.time); if (d && days[ymd(d)] !== undefined) days[ymd(d)]++; });
  const codes = [...new Set(rows.map((r) => r.ref).filter(Boolean))].slice(0, 30);
  const names = {};
  await Promise.all(codes.map(async (c) => {
    try {
      const s2 = await getDocs(query(collection(db, "users"), where(documentId(), ">=", c), where(documentId(), "<", c + "\uf8ff"), limit(1)));
      if (!s2.empty) { const u = s2.docs[0].data(); names[c] = u.name || u.email || c; }
    } catch (e) {}
  }));
  const refStats = {};
  rows.forEach((r) => {
    if (!r.ref) return;
    const o = (refStats[r.ref] = refStats[r.ref] || { visits: 0, ips: new Set() });
    o.visits++; if (r.ip) o.ips.add(r.ip);
  });
  const refRows = Object.entries(refStats).sort((a, b) => b[1].visits - a[1].visits).slice(0, 12);
  const refName = (c) => (c ? esc(names[c] || "unknown user") + ' <span class="muted">(' + esc(c) + ")</span>" : "");
  const refs = tally(rows.map((r) => { try { return r.referrer && r.referrer !== "direct" ? new URL(r.referrer).hostname : "direct"; } catch { return "direct"; } })).slice(0, 6);

  view.innerHTML = `
    <div class="grid4">
      ${stat("Total visits", total, "every session ever recorded")}
      ${stat("Today", today, "in the latest " + rows.length + " records")}
      ${stat("Unique IPs", ips.size, "in the latest " + rows.length + " records")}
      ${stat("On a phone", rows.length ? Math.round((mobile / rows.length) * 100) + "%" : "-", "of the latest records")}
    </div>
    <div class="grid2">
      <div class="card"><h3>Visits per day (14 days)</h3><div class="chartbox"><canvas id="v1"></canvas></div></div>
      <div class="card"><h3>Operating system</h3><div class="chartbox"><canvas id="v2"></canvas></div></div>
    </div>
    <div class="grid2" style="margin-top:18px">
      <div class="card"><h3>Countries</h3><div class="chartbox"><canvas id="v3"></canvas></div></div>
      <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Where visitors came from</h3><table><tbody>
        ${refs.map(([k, n]) => `<tr><td>${esc(k)}</td><td style="width:60px"><b>${n}</b></td></tr>`).join("")}
      </tbody></table></div>
    </div>
    <div class="card tbl-wrap" style="margin-top:18px"><h3 style="padding:8px 10px 0">Referral links: who is bringing visitors</h3>
      <table><thead><tr><th>Shared by</th><th>Visits</th><th>Different devices</th></tr></thead><tbody>
      ${refRows.map(([c, o]) => `<tr><td>${refName(c)}</td><td><b>${o.visits}</b></td><td>${o.ips.size}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">No visit with a ?ref= code yet. Codes come from the share button inside the app.</td></tr>'}
      </tbody></table></div>
    <div class="card tbl-wrap" style="margin-top:18px">
      <div style="display:flex;gap:10px;align-items:center;padding:10px 12px 0;flex-wrap:wrap">
        <h3 style="flex:1;margin:0">Visitor log (latest ${rows.length})</h3>
        <button class="ghost" id="vcsv">Export all as CSV</button>
        <button class="ghost" id="vpurge">Delete old records</button>
      </div>
      <div style="overflow:auto;max-height:560px"><table>
        <thead><tr><th>Time</th><th>IP address</th><th>Place</th><th>Device</th><th>Came from</th><th>Page</th><th>Referred by</th></tr></thead>
        <tbody>${rows.map((r) => { const u = uaInfo(r.userAgent); return `<tr>
          <td style="white-space:nowrap">${esc(fmt(r.time))}</td>
          <td><code>${esc(r.ip || "-")}</code></td>
          <td>${esc([r.city, r.country].filter(Boolean).join(", ") || "-")}</td>
          <td title="${esc(r.userAgent || "")}">${esc(u.os)} &middot; ${esc(u.br)}<div class="muted">${esc(r.screen || "")} ${esc(r.language || "")}</div></td>
          <td style="max-width:180px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${esc(r.referrer || "")}">${esc(r.referrer || "direct")}</td>
          <td>${r.ref ? refName(r.ref) : ""}</td></tr>`; }).join("") || '<tr><td colspan="7" class="muted">No visits recorded yet. If the website is live and this stays empty, the Firestore rule for website_visits is missing.</td></tr>'}</tbody>
      </table></div>
    </div>`;
  mkChart("#v1", "line", Object.keys(days).map((k) => k.slice(5)), Object.values(days));
  mkChart("#v2", "doughnut", systems.map((x) => x[0]), systems.map((x) => x[1]));
  mkChart("#v3", "bar", countries.map((x) => x[0]), countries.map((x) => x[1]), true);

  $("#vcsv").onclick = async () => {
    const all = await getDocs(query(collection(db, "website_visits"), orderBy("time", "desc")));
    const hdr = ["time", "ip", "country", "city", "device", "referrer", "ref", "page", "language", "screen", "userAgent"];
    const q2 = (v) => '"' + String(v ?? "").replace(/"/g, '""') + '"';
    const csv = [hdr.join(","), ...all.docs.map((d) => { const v = d.data(); return hdr.map((k) => q2(k === "time" ? fmt(v.time) : v[k])).join(","); })].join("\n");
    const a = document.createElement("a");
    a.href = "data:text/csv;charset=utf-8," + encodeURIComponent(csv); a.download = "website_visitors.csv"; a.click();
  };
  $("#vpurge").onclick = async () => {
    const n = parseInt(prompt("Delete visitor records older than how many days?", "90"), 10);
    if (!n || n < 1 || !confirm("Delete all visitor records older than " + n + " days?")) return;
    const cutoff = Timestamp.fromDate(new Date(Date.now() - n * 864e5));
    let removed = 0;
    for (;;) {
      const s2 = await getDocs(query(collection(db, "website_visits"), where("time", "<", cutoff), limit(400)));
      if (s2.empty) break;
      const b = writeBatch(db); s2.docs.forEach((d) => b.delete(d.ref)); await b.commit(); removed += s2.size;
    }
    alert("Deleted " + removed + " records."); render(visitors);
  };
}

/* ---------- note views: who opened which note (with the picture) ---------- */
async function noteviews() {
  const [totalSnap, snap] = await Promise.all([
    getCountFromServer(collection(db, "note_views")),
    getDocs(query(collection(db, "note_views"), orderBy("time", "desc"), limit(150))),
  ]);
  const total = totalSnap.data().count;
  const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() }));
  // the small picture of each note is read once from the note itself
  const ids = [...new Set(rows.map((r) => r.noteId))].slice(0, 80);
  const thumbs = {};
  await Promise.all(ids.map(async (id) => {
    try { const s = await getDoc(doc(db, "class_notes", id)); if (s.exists()) thumbs[id] = s.data(); } catch (e) {}
  }));
  const bySrc = tally(rows.map((r) => r.locSource || "unknown"));
  const top = tally(rows.map((r) => r.noteId)).slice(0, 12);
  const people = tally(rows.map((r) => r.name || r.email || r.userId)).slice(0, 8);
  const tile = (id, big) => {
    const n = thumbs[id];
    const w = big ? 150 : 84, h = big ? 100 : 56;
    if (n && n.type === "pdf") return `<div style="width:${w}px;height:${h}px;border-radius:8px;background:#fee2e2;display:flex;align-items:center;justify-content:center;font-size:${big ? 34 : 22}px" data-note="${esc(id)}">PDF</div>`;
    if (n && n.thumb) return `<img src="${esc(n.thumb)}" data-note="${esc(id)}" style="width:${w}px;height:${h}px;object-fit:cover;border-radius:8px;cursor:pointer;display:block" alt="">`;
    return `<div style="width:${w}px;height:${h}px;border-radius:8px;background:var(--accent-soft)" title="note was deleted"></div>`;
  };

  view.innerHTML = `
    <div class="grid4">
      ${stat("Total note opens", total, "all time")}
      ${stat("Notes opened", ids.length, "in the latest " + rows.length + " opens")}
      ${stat("Students", new Set(rows.map((r) => r.userId)).size, "in the latest " + rows.length + " opens")}
      ${stat("Location source", bySrc.length ? bySrc.map(([k, n]) => k + " " + n).join(" / ") : "-", "passive = no battery used")}
    </div>
    <div class="card" style="margin-bottom:18px"><h3>Most opened notes</h3>
      <div style="display:flex;flex-wrap:wrap;gap:14px;padding:6px 4px">
        ${top.map(([id, n]) => { const t = thumbs[id] || {}; return `<div style="width:150px">${tile(id, true)}
          <div style="font-size:12px;font-weight:600;margin-top:4px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(t.title || "(no title)")}</div>
          <div class="muted" style="font-size:11px">${esc(GROUPS[t.group] || t.group || "")} &middot; ${n} opens</div></div>`; }).join("") || '<p class="muted">No note opens recorded yet.</p>'}
      </div></div>
    <div class="grid2">
      <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Students who opened the most</h3><table><tbody>
        ${people.map(([k, n]) => `<tr><td>${esc(k)}</td><td style="width:60px"><b>${n}</b></td></tr>`).join("")}</tbody></table></div>
      <div class="card"><h3>Tip</h3><p class="muted">Click any picture to see the full note. Opens by the same student are logged at most once every 30 minutes.</p></div>
    </div>
    <div class="card tbl-wrap" style="margin-top:18px">
      <div style="display:flex;gap:10px;align-items:center;padding:10px 12px 0"><h3 style="flex:1;margin:0">Open log (latest ${rows.length} of ${total})</h3><button class="ghost" id="nvcsv">Export all as CSV</button></div>
      <div style="overflow:auto;max-height:600px"><table>
        <thead><tr><th>Note</th><th>Title</th><th>Student</th><th>When</th><th>Location</th></tr></thead>
        <tbody>${rows.map((r) => `<tr>
          <td>${tile(r.noteId, false)}</td>
          <td style="max-width:200px">${esc(r.noteTitle || "-")}<div class="muted">${esc(GROUPS[r.noteGroup] || "")}</div></td>
          <td>${esc(r.name || r.email || r.userId || "-")}</td>
          <td style="white-space:nowrap">${esc(fmt(r.time))}</td>
          <td>${locBadge(r.locSource)}${r.lat != null ? ` <a target="_blank" rel="noopener" href="${gmap(r.lat, r.lng)}">map</a>` : ""}
            <div class="muted" style="font-size:11px">${r.locAccuracy != null ? "&plusmn;" + Math.round(r.locAccuracy) + " m" : ""}${r.locAgeMin ? " &middot; " + r.locAgeMin + " min old" : ""}</div></td></tr>`).join("")
          || '<tr><td colspan="5" class="muted">Nothing yet. After students update the app and open notes, they appear here. If it stays empty, the Firestore rule for note_views is missing.</td></tr>'}</tbody>
      </table></div></div>`;

  view.onclick = async (e) => {
    const id = e.target.dataset && e.target.dataset.note;
    if (!id) return;
    const s = await getDoc(doc(db, "class_note_images", id));
    const src = s.exists() ? s.data().data : "";
    if (!src) return;
    if (src.startsWith("data:application/pdf")) {
      openDlg(`<p>This is a PDF note.</p><div class="row"><a class="ghost" style="padding:8px 14px;border:1px solid var(--line);border-radius:9px" download="note.pdf" href="${esc(src)}">Download PDF</a><button class="ghost" id="cancel">Close</button></div>`);
    } else {
      openDlg(`<img src="${esc(src)}" style="max-width:100%;border-radius:10px"><div class="row"><a class="ghost" style="padding:8px 14px;border:1px solid var(--line);border-radius:9px" download="note.jpg" href="${esc(src)}">Download</a><button class="ghost" id="cancel">Close</button></div>`);
    }
    $("#cancel").onclick = () => dlg.close();
  };
  $("#nvcsv").onclick = async () => {
    const all = await getDocs(query(collection(db, "note_views"), orderBy("time", "desc")));
    const hdr = ["time", "noteTitle", "noteType", "noteGroup", "name", "email", "locSource", "locAccuracy", "locAgeMin", "lat", "lng"];
    const q2 = (v) => '"' + String(v ?? "").replace(/"/g, '""') + '"';
    const csv = [hdr.join(","), ...all.docs.map((d) => { const v = d.data(); return hdr.map((k) => q2(k === "time" ? fmt(v.time) : v[k])).join(","); })].join("\n");
    const a = document.createElement("a");
    a.href = "data:text/csv;charset=utf-8," + encodeURIComponent(csv); a.download = "note_views.csv"; a.click();
  };
}

/* ---------- Insights: who uses the app, how often, and what they use ---------- */
async function insights() {
  // Each source loads on its own, so one failing query cannot break the whole page. Errors are shown at the top.
  const warn = [];
  const safe = async (label, fn, fallback) => {
    try { return await fn(); } catch (e) { warn.push(label + ": " + (e.code || "") + " " + (e.message || e)); return fallback; }
  };
  const dayKeys = [];
  for (let i = 29; i >= 0; i--) { const d = new Date(); d.setDate(d.getDate() - i); dayKeys.push(ymd(d)); }
  const [uSnap, dayDocs, oSnap] = await Promise.all([
    safe("users", () => getDocs(collection(db, "users")), { docs: [], size: 0 }),
    safe("daily statistics", () => Promise.all(dayKeys.map((k) => getDoc(doc(db, "analytics_daily", k)))), []),
    safe("app opens", () => getDocs(query(collection(db, "app_opens"), orderBy("time", "desc"), limit(800))), { docs: [], size: 0 }),
  ]);
  const users = uSnap.docs.map((d) => ({ id: d.id, ...d.data() }));
  const days = dayDocs.map((s2, i) => ({ day: dayKeys[i], ...((s2.exists() && s2.data().counts) || {}) }));
  const now = Date.now(), DAY = 864e5;
  const seenAgo = (u) => { const t = toDate(u.lastSeen); return t ? (now - t.getTime()) / DAY : 9999; };
  const act = (n) => users.filter((u) => seenAgo(u) <= n).length;
  const dau = act(1), wau = act(7), mau = act(30);
  const pct = (a, b) => (b ? Math.round((a / b) * 100) + "%" : "-");
  const known = (k) => users.filter((u) => u[k] !== undefined);
  const notifKnown = known("notifOn").length, locKnown = known("locPerm").length;
  const notifOn = users.filter((u) => u.notifOn === true).length;
  const locOn = users.filter((u) => u.locPerm === "granted").length;
  const withToken = users.filter((u) => u.fcmToken).length;
  const shared = users.filter((u) => (u.shareCount || 0) > 0).length;
  const latest = Math.max(0, ...users.map((u) => u.appBuild || 0));
  const onLatest = latest ? users.filter((u) => (u.appBuild || 0) === latest).length : 0;
  const returning = users.filter((u) => (u.openCount || 0) >= 3);
  const returningActive = returning.filter((u) => seenAgo(u) <= 7).length;
  const buckets = [["1 open", 1, 1], ["2-4", 2, 4], ["5-9", 5, 9], ["10-24", 10, 24], ["25+", 25, 1e9]]
    .map(([l, a, b]) => [l, users.filter((u) => (u.openCount || 0) >= a && (u.openCount || 0) <= b).length]);
  const byGroup = tally(users.map((u) => GROUPS[u.group] || "Class not chosen")).slice(0, 10);
  const byVer = tally(users.map((u) => (u.appVersion ? u.appVersion + (u.appBuild ? "+" + u.appBuild : "") : "unknown")));
  const hours = Array(24).fill(0);
  oSnap.docs.forEach((d) => { const t = toDate(d.data().time); if (t) hours[t.getHours()]++; });
  const evTotals = {};
  days.slice(-14).forEach((d) => Object.entries(d).forEach(([k, v]) => {
    if (k !== "day" && k !== "dau" && k !== "new_installs" && typeof v === "number") evTotals[k] = (evTotals[k] || 0) + v;
  }));
  const topEv = Object.entries(evTotals).sort((a, b) => b[1] - a[1]).slice(0, 14);
  const sleeping = users.filter((u) => (u.openCount || 0) >= 5 && seenAgo(u) > 14)
    .sort((a, b) => (b.openCount || 0) - (a.openCount || 0)).slice(0, 10);
  const newWeek = days.slice(-7).reduce((a, d) => a + (d.new_installs || 0), 0);

  view.innerHTML = `
    ${warn.length ? '<div class="card" style="border-color:#f59e0b;margin-bottom:14px"><b>Some data could not be loaded:</b><br>' + warn.map((w) => esc(w)).join("<br>") + '<br><span class="muted">If a message contains a link that starts with https://console.firebase.google.com, open it once and click Create index.</span></div>' : ""}
    <div class="grid4">
      ${stat("Total users", users.length, "signed in at least once")}
      ${stat("Active today", dau, "seen in the last 24 hours")}
      ${stat("Active this week", wau, pct(wau, users.length) + " of all users")}
      ${stat("Active this month", mau, "stickiness (today / month): " + pct(dau, mau))}
    </div>
    <div class="grid4" style="margin-top:14px">
      ${stat("New installs (7 days)", newWeek, "counted since the update with Insights")}
      ${stat("Come back", pct(returningActive, returning.length), "of users with 3+ opens were seen this week")}
      ${stat("Notifications ON", pct(notifOn, notifKnown), notifKnown + " users reported; " + pct(withToken, users.length) + " have a push token")}
      ${stat("Location allowed", pct(locOn, locKnown), "passive, approximate only")}
    </div>
    <div class="grid4" style="margin-top:14px">
      ${stat("Shared the app", shared, pct(shared, users.length) + " of users")}
      ${stat("On the newest build", pct(onLatest, users.length), "build " + (latest || "-"))}
      ${stat("Avg opens per user", users.length ? (users.reduce((a, u) => a + (u.openCount || 0), 0) / users.length).toFixed(1) : "-", "all time")}
      ${stat("Busiest hour", hours.indexOf(Math.max(...hours)) + ":00", "from the latest " + oSnap.size + " opens")}
    </div>
    <div class="grid2" style="margin-top:18px">
      <div class="card"><h3>Active users per day (30 days)</h3><div class="chartbox"><canvas id="n1"></canvas></div></div>
      <div class="card"><h3>New installs per day</h3><div class="chartbox"><canvas id="n2"></canvas></div></div>
    </div>
    <div class="grid2" style="margin-top:18px">
      <div class="card"><h3>When people open the app (hour of day)</h3><div class="chartbox"><canvas id="n3"></canvas></div></div>
      <div class="card"><h3>How often people come back (opens per user)</h3><div class="chartbox"><canvas id="n4"></canvas></div></div>
    </div>
    <div class="grid2" style="margin-top:18px">
      <div class="card"><h3>What people use (last 14 days)</h3><div class="chartbox"><canvas id="n5"></canvas></div></div>
      <div class="card"><h3>Users per class</h3><div class="chartbox"><canvas id="n6"></canvas></div></div>
    </div>
    <div class="grid2" style="margin-top:18px">
      <div class="card"><h3>App versions in use</h3><div class="chartbox"><canvas id="n7"></canvas></div></div>
      <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Win back: used the app 5+ times, gone for 14+ days</h3>
        <table><thead><tr><th>Student</th><th>Opens</th><th>Last seen</th></tr></thead><tbody>
        ${sleeping.map((u) => `<tr><td>${esc(u.name || u.email || u.id)}</td><td>${u.openCount || 0}</td><td>${esc(fmt(u.lastSeen))}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">Nobody yet.</td></tr>'}
        </tbody></table></div>
    </div>
    <p class="muted" style="margin-top:14px">Charts fill from the day students install the newest version. Event counts come from the Activity data; active-user counts use each person's last-seen time.</p>`;

  mkChart("#n1", "line", days.map((d) => d.day.slice(5)), days.map((d) => d.dau || 0));
  mkChart("#n2", "bar", days.map((d) => d.day.slice(5)), days.map((d) => d.new_installs || 0));
  mkChart("#n3", "bar", hours.map((_, h) => String(h).padStart(2, "0")), hours);
  mkChart("#n4", "bar", buckets.map((b) => b[0]), buckets.map((b) => b[1]));
  mkChart("#n5", "bar", topEv.map((e) => e[0]), topEv.map((e) => e[1]), true);
  mkChart("#n6", "bar", byGroup.map((e) => e[0]), byGroup.map((e) => e[1]), true);
  mkChart("#n7", "doughnut", byVer.map((e) => e[0]), byVer.map((e) => e[1]));
}


const routes = { dashboard, users, user, opens, shares, map: mapPage, routine, exams, notes, notices, downloads, data, activity, releases, chats, visitors, noteviews, insights };
