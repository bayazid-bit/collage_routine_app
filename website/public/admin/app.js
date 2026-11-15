import { initializeApp } from "https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js";
import { getAuth, GoogleAuthProvider, signInWithPopup, signOut, onAuthStateChanged }
  from "https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js";
import { getFirestore, collection, doc, getDoc, getDocs, setDoc, addDoc, deleteDoc,
  query, where, orderBy, limit, Timestamp, serverTimestamp, getCountFromServer }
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
  notices: '<path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9M13.73 21a2 2 0 0 1-3.46 0"/>',
  downloads: '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4M7 10l5 5 5-5M12 15V3"/>',
  shares: '<circle cx="18" cy="5" r="3"/><circle cx="6" cy="12" r="3"/><circle cx="18" cy="19" r="3"/><path d="M8.6 13.5l6.8 4M15.4 6.5l-6.8 4"/>',
  data: '<ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M21 12c0 1.66-4 3-9 3s-9-1.34-9-3M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5"/>',
};
const ic = (k) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${ICON[k]}</svg>`;
const PAGES = [
  ["dashboard", "Dashboard"], ["users", "Users"], ["opens", "App opens"], ["shares", "Shares"], ["map", "Location map"],
  ["routine", "Routine"], ["notices", "Notices"], ["downloads", "App download"], ["data", "Data editor"],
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

let map = null, chart = null;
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
  view.onclick = null;
  view.innerHTML = '<div class="loading">Loading...</div>';
  render(() => routes[page](arg));
}

/* ---------- dashboard ---------- */
async function dashboard() {
  const start = new Date(); start.setHours(0, 0, 0, 0);
  const week = new Date(start); week.setDate(week.getDate() - 6);
  const ts = (d) => Timestamp.fromDate(d);
  const [st, uc, tc, wk, top, recent, sc] = await Promise.all([
    getDoc(doc(db, "stats", "app")),
    getCountFromServer(collection(db, "users")),
    getCountFromServer(query(collection(db, "app_opens"), where("time", ">=", ts(start)))),
    getDocs(query(collection(db, "app_opens"), where("time", ">=", ts(week)), limit(5000))),
    getDocs(query(collection(db, "users"), orderBy("openCount", "desc"), limit(5))),
    getDocs(query(collection(db, "app_opens"), orderBy("time", "desc"), limit(10))),
    getCountFromServer(collection(db, "shares")).catch(() => null),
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
  const snap = await getDocs(collection(db, "users"));
  const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a, b) => (b.openCount || 0) - (a.openCount || 0));
  view.innerHTML = `<div class="bar"><input id="q" placeholder="Search name, email or class"><span class="muted">${rows.length} users</span></div>
    <div class="card tbl-wrap"><table><thead><tr><th>User</th><th>Class / group</th><th>Opens</th><th>Shares</th><th>Last seen</th><th>Last location</th></tr></thead><tbody id="rows"></tbody></table></div>`;
  const draw = () => {
    const q = $("#q").value.toLowerCase();
    $("#rows").innerHTML = rows.filter((r) => `${r.name} ${r.email} ${GROUP_EN[r.group] || ""}`.toLowerCase().includes(q)).map((r) =>
      `<tr data-id="${r.id}"><td>${who(r)}</td><td>${classPill(r.group)}</td><td><span class="pill">${r.openCount || 0}</span></td>
       <td>${r.shareCount || 0} / 2</td><td>${fmt(r.lastSeen)}</td>
       <td>${r.lat != null ? `<a target="_blank" rel="noopener" href="${gmap(r.lat, r.lng)}">${Number(r.lat).toFixed(3)}, ${Number(r.lng).toFixed(3)}</a>` : '<span class="muted">-</span>'}</td></tr>`).join("")
      || '<tr><td colspan="6" class="muted">No users found.</td></tr>';
  };
  $("#q").oninput = draw; draw();
  view.onclick = (e) => { const tr = e.target.closest("tr[data-id]"); if (tr && !e.target.closest("a")) location.hash = "#/user/" + tr.dataset.id; };
}

async function user(uid) {
  const [u, op, rd, sh] = await Promise.all([
    getDoc(doc(db, "users", uid)),
    getDocs(query(collection(db, "app_opens"), where("userId", "==", uid))),
    getDocs(query(collection(db, "notice_reads"), where("userId", "==", uid))),
    getDocs(query(collection(db, "shares"), where("userId", "==", uid))),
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
        <div><b>Notices seen</b>${reads.length}</div>
      </div>
      <div class="row"><button class="ghost" id="rawedit">Edit raw profile data</button></div>
    </div>
    <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Shared the app with (${shares.length})</h3>
      <table><thead><tr><th>Friend</th><th>Via</th><th>Time</th></tr></thead><tbody>
      ${shares.map((x) => `<tr><td><b>${esc(x.friend)}</b></td><td>${esc(viaName(x.via))}</td><td>${fmt(x.time)}</td></tr>`).join("") || '<tr><td colspan="3" class="muted">No shares yet.</td></tr>'}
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
        ${stat("With location", rows.filter((r) => r.lat != null).length, "opens that shared location")}</div>
      <div class="grid2">
        <div class="card tbl-wrap"><h3 style="padding:8px 10px 0">Opens per user</h3><table><tbody>
          ${list.map((r) => `<tr data-id="${r.userId}"><td>${who(r)}</td><td style="width:35%"><div class="meter"><i style="width:${(r.n / max) * 100}%"></i></div></td><td><b>${r.n}</b></td></tr>`).join("") || '<tr><td class="muted">No opens in this range.</td></tr>'}
        </tbody></table></div>
        <div class="card tbl-wrap" style="max-height:520px;overflow:auto"><h3 style="padding:8px 10px 0">Open log</h3><table><tbody>
          ${rows.slice(0, 500).map((r) => `<tr><td>${esc(r.name || r.email || "")}<div class="muted">${fmt(r.time)}</div></td><td>${r.lat != null ? `<a target="_blank" rel="noopener" href="${gmap(r.lat, r.lng)}">map</a>` : ""}</td></tr>`).join("")}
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
        popup: `<b>${esc(r.name || "")}</b><br>${esc(r.email || "")}<br>${esc(GROUP_EN[r.group] || "Class not chosen")}<br>Last seen: ${esc(fmt(r.lastSeen))}<br>Opens: ${r.openCount || 0}`,
      }));
    } else {
      const rows = await loadRange();
      pts = rows.map((r) => ({ key: r.userId, name: r.name || r.email || "User", lat: r.lat, lng: r.lng, color: uidColor(r.userId),
        popup: `<b>${esc(r.name || r.email || "")}</b><br>${esc(fmt(r.time))}` }));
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
      <div class="row"><button id="pub">Publish notice</button></div><p id="nmsg" class="err"></p>
      <p class="muted">For a push alert on closed phones, also send the same text from Firebase Console &gt; Messaging, topic <b>all</b>.</p></div>
    ${ns.docs.map((d) => {
      const n = d.data(), r = reads.filter((x) => x.noticeId === d.id);
      return `<div class="card"><div style="display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap"><div><b>${esc(n.title)}</b><div class="muted">${fmt(n.createdAt)}</div></div>
        <div><span class="pill">Seen by ${r.length}</span> <button class="danger" data-del="${d.id}">Delete</button></div></div>
        <p>${esc(n.body)}</p>
        ${r.length ? `<details><summary class="muted">Who saw it</summary>${r.map((x) => `<div class="muted">${esc(x.email)} - ${fmt(x.time)}${x.lat != null ? ` - <a target="_blank" rel="noopener" href="${gmap(x.lat, x.lng)}">map</a>` : ""}</div>`).join("")}</details>` : ""}</div>`;
    }).join("") || '<p class="muted">No notices yet.</p>'}`;
  $("#pub").onclick = async () => {
    const title = $("#nt").value.trim(), body = $("#nb").value.trim();
    if (!title || !body) { $("#nmsg").textContent = "Enter title and message."; return; }
    await addDoc(collection(db, "notices"), { title, body, createdAt: serverTimestamp() });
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
      <label style="display:block">APK link (default is the file hosted on this site)<input id="du" style="width:100%" value="${esc(c.url || "/downloads/college-routine.apk")}"></label><br>
      <label style="display:block">What's new<textarea id="dn" rows="4">${esc(c.notes || "")}</textarea></label>
      <div class="row"><button id="dsave">Save</button><a class="ghost" style="padding:8px 14px;border:1px solid var(--line);border-radius:9px" href="${site}" target="_blank" rel="noopener">Open public page</a></div>
      <p id="dmsg" class="muted"></p></div>
    <div class="card"><h3>How to publish a new APK</h3>
      <pre class="code">flutter build apk --release
cp build/app/outputs/flutter-apk/app-release.apk website/public/downloads/college-routine.apk
cd website &amp;&amp; firebase deploy --only hosting</pre>
      <p class="muted">Then update the version and notes above and press Save. Last updated: ${fmt(c.updatedAt)}</p></div>`;
  $("#dsave").onclick = async () => {
    await setDoc(doc(db, "app_config", "download"), { version: $("#dv").value.trim(), size: $("#ds").value.trim(),
      url: $("#du").value.trim(), notes: $("#dn").value, updatedAt: serverTimestamp() }, { merge: true });
    $("#dmsg").textContent = "Saved.";
  };
}

/* ---------- raw data editor ---------- */
const COLS = ["routine", "notices", "users", "app_opens", "shares", "notice_reads", "stats", "app_config"];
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

const routes = { dashboard, users, user, opens, shares, map: mapPage, routine, notices, downloads, data };