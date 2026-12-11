/* global msal */
const cfg = window.APP_CONFIG;
const scopes = [`api://${cfg.clientId}/access_as_user`];
const $ = (id) => document.getElementById(id);

// ---------- Google Analytics 4 ----------
window.dataLayer = window.dataLayer || [];
function gtag() { window.dataLayer.push(arguments); }
if (cfg.gaMeasurementId) {
  const s = document.createElement('script');
  s.async = true;
  s.src = `https://www.googletagmanager.com/gtag/js?id=${encodeURIComponent(cfg.gaMeasurementId)}`;
  document.head.appendChild(s);
  gtag('js', new Date());
  gtag('config', cfg.gaMeasurementId);
}
const track = (name, params = {}) => gtag('event', name, params);

// ---------- DOM helper (no innerHTML: all user content is inserted as text) ----------
function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (v !== false && v != null) el.setAttribute(k, v);
  }
  for (const c of children.flat()) if (c != null) el.append(c);
  return el;
}

// ---------- Auth (Microsoft Entra ID via MSAL) ----------
const msalApp = new msal.PublicClientApplication({
  auth: {
    clientId: cfg.clientId,
    authority: `https://login.microsoftonline.com/${cfg.tenantId}`,
    redirectUri: window.location.origin,
  },
  cache: { cacheLocation: 'sessionStorage' },
});

async function getToken() {
  const account = msalApp.getAllAccounts()[0];
  try {
    return (await msalApp.acquireTokenSilent({ scopes, account })).accessToken;
  } catch {
    await msalApp.acquireTokenRedirect({ scopes, account });
  }
}

async function api(path, { method = 'GET', body } = {}) {
  const res = await fetch(cfg.apiUrl + path, {
    method,
    headers: { authorization: `Bearer ${await getToken()}`, ...(body ? { 'content-type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error ?? `HTTP ${res.status}`);
  return res.status === 204 ? null : res.json();
}

// ---------- State & rendering ----------
let hives = [];
let activeHive = null;
let pollTimer = null;

const say = (msg, isError = false) => {
  $('status').textContent = msg;
  $('status').className = isError ? 'error' : '';
};

async function loadHives() {
  hives = await api('/api/hives');
  const list = $('hives');
  list.replaceChildren(
    ...hives.map((hv) =>
      h('li', { class: hv.id === activeHive?.id ? 'active' : '', onclick: () => selectHive(hv) },
        h('span', {}, hv.name, h('small', {}, hv.location || 'no location')),
        h('button', {
          class: 'danger', title: 'Delete hive',
          onclick: async (e) => {
            e.stopPropagation();
            if (!confirm(`Delete "${hv.name}" and all its inspections?`)) return;
            await api(`/api/hives/${hv.id}`, { method: 'DELETE' });
            if (activeHive?.id === hv.id) { activeHive = null; $('detail').hidden = true; }
            loadHives();
          },
        }, '✕')),
    ),
  );
}

async function selectHive(hive) {
  activeHive = hive;
  $('detail').hidden = false;
  $('hive-title').textContent = hive.name;
  $('inspection-form').date.valueAsDate = new Date();
  await Promise.all([loadHives(), loadInspections()]);
}

async function loadInspections() {
  clearTimeout(pollTimer);
  const items = await api(`/api/hives/${activeHive.id}/inspections`);
  $('inspections').replaceChildren(
    ...items.map((i) =>
      h('article', { class: 'inspection' },
        h('h3', {}, i.date, i.queenSeen ? ' · 👑 queen seen' : ''),
        h('div', { class: 'meta' }, `${i.broodFrames} brood frames · temperament ${i.temperament}/5`),
        i.notes ? h('p', {}, i.notes) : null,
        i.photos.length
          ? h('div', { class: 'photos' },
              i.photos.map((p) =>
                p.status === 'ready'
                  ? h('img', { src: p.url, alt: `${p.width ?? '?'}×${p.height ?? '?'} photo`, title: `${p.width}×${p.height}, ${Math.round(p.size / 1024)} KB` })
                  : h('div', { class: 'ph' }, p.status === 'rejected' ? `rejected: ${p.reason ?? ''}` : 'processing…')))
          : null),
    ),
  );
  // Photos are processed asynchronously by the AWS Lambda; poll until none are pending.
  if (items.some((i) => i.photos.some((p) => p.status === 'pending'))) pollTimer = setTimeout(loadInspections, 3000);
}

async function uploadPhoto(inspectionId, file) {
  const { uploadUrl } = await api(`/api/inspections/${inspectionId}/photos`, {
    method: 'POST', body: { contentType: file.type, size: file.size },
  });
  const put = await fetch(uploadUrl, { method: 'PUT', headers: { 'content-type': file.type }, body: file });
  if (!put.ok) throw new Error(`upload failed (${put.status})`);
  track('upload_photo', { hive_id: activeHive.id, size_kb: Math.round(file.size / 1024) });
}

// ---------- Wiring ----------
$('hive-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const f = e.target;
  await api('/api/hives', { method: 'POST', body: { name: f.name.value, location: f.location.value } });
  track('create_hive');
  f.reset();
  loadHives();
});

$('inspection-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const f = e.target;
  try {
    say('Saving…');
    const inspection = await api(`/api/hives/${activeHive.id}/inspections`, {
      method: 'POST',
      body: {
        date: f.date.value,
        broodFrames: Number(f.broodFrames.value),
        temperament: Number(f.temperament.value),
        queenSeen: f.queenSeen.checked,
        notes: f.notes.value,
      },
    });
    track('log_inspection', { queen_seen: f.queenSeen.checked });
    for (const file of f.photos.files) {
      say(`Uploading ${file.name}…`);
      await uploadPhoto(inspection.id, file);
    }
    f.notes.value = '';
    f.photos.value = '';
    say('Saved.');
    await loadInspections();
  } catch (err) {
    say(err.message, true);
  }
});

async function init() {
  await msalApp.initialize();
  const result = await msalApp.handleRedirectPromise();
  if (result?.account) msalApp.setActiveAccount(result.account);
  const account = msalApp.getAllAccounts()[0];

  $('login').addEventListener('click', () => msalApp.loginRedirect({ scopes }));
  if (!account) {
    $('signed-out').hidden = false;
    return;
  }
  if (result) track('login', { method: 'entra_id' });
  $('auth').replaceChildren(
    h('span', { class: 'meta' }, account.name ?? account.username, ' '),
    h('button', { onclick: () => msalApp.logoutRedirect({ account }) }, 'Sign out'),
  );
  $('app').hidden = false;
  await loadHives();
}

init().catch((e) => { document.body.prepend(h('p', { class: 'error' }, e.message)); });
