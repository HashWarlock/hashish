'use strict';

// Keep the single-process key in this tab's memory only.
const pairingEnabled = /*@pairing*/false;
let key = location.hash.slice(1);
history.replaceState(null, '', '/');
// Reopening the launcher in a tab already at / can be a fragment-only
// navigation. Start a new page so it consumes the key and checks access.
window.addEventListener('hashchange',() => {
  if (/^#(?:vroom-pair\.)?[0-9a-f]{64}$/.test(location.hash)) location.reload();
  else history.replaceState(null, '', '/');
});
const $ = selector => document.querySelector(selector);
const filters = $('#filters'), dialog = $('dialog'), board = $('#board');
let data, product, selected, target, mode = 'canvas', pane = 'overview', busy = false;
let active = {}, signature = '', facets = {}, draft = new Map(), generation = 0;
let studio, panel = '', expanded = '';
const vrooms = new Vrooms();
const productPages = new ProductPages();
window.addEventListener('popstate',event => productPages.back(event.state));
const dashboardView = new NativeDashboard();
const allow = name => product.permissions.includes(name);
const productFor = id => data.products.find(p => p.id === id);
const label = value => value.replaceAll('-', ' ');
const short = digest => digest.replace(/^sha256:/, '').slice(0, 9);
const sameIntent = row => selected && row.topic !== 'unclassified' && row.fingerprint === selected.fingerprint;
const stamp = date => new Date(date).toLocaleString(data?.presentation?.formats || [], {month:'short',day:'numeric',hour:'numeric',minute:'2-digit'});

function node(tag, cls, ...children) {
  const el = document.createElement(tag);
  if (cls) el.className = cls;
  el.append(...children);
  return el;
}
function button(text, onClick, cls = '') {
  const el = node('button', cls, text);
  el.type = 'button';
  el.onclick = onClick;
  return el;
}
function icon(d) {
  const el = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  const path = document.createElementNS(el.namespaceURI, 'path');
  el.setAttribute('viewBox','0 0 24 24');
  el.setAttribute('aria-hidden','true');
  path.setAttribute('d', d);
  el.append(path);
  return el;
}
const box = 'M12 2 3 7v10l9 5 9-5V7ZM3 7l9 5 9-5M12 12v10M7.5 4.5l9 5';
const bullseye = 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M18 12a6 6 0 1 1-12 0 6 6 0 1 1 12 0M14 12a2 2 0 1 1-4 0 2 2 0 1 1 4 0';
const badge = status => node('span','badge ' + status,status);
const muted = text => node('p','muted',text);
const fact = (title, text) => node('div','fact',node('span','caption',title),text);
function tell(message = '', error = false, reportTool = '') {
  const notice = $('#notice');
  notice.className = error ? 'error' : '';
  notice.dataset.reportTool = reportTool;
  notice.textContent = message;
}
async function request(tool, args, productId = product?.id, signal, transcript = false) {
  const portfolio = ['map.view','map.layout','dashboard.read','dashboard.save','preferences.read','preferences.save'].includes(tool);
  if (tool === 'map.view') {
    const uiLanguages = Array.from(navigator.languages || []).slice(0,16)
      .filter(tag => typeof tag === 'string' && /^[a-zA-Z0-9-]{1,255}$/.test(tag));
    args = {...args,uiLanguages};
  }
  const payload = portfolio ? {tool,args} : {tool,args,product:productId};
  const headers = {'Content-Type':'application/json', 'X-Hashish-Map':key};
  if (transcript) headers['X-Hashish-Transcript'] = '1';
  const res = await fetch('/api', {method:'POST', credentials:'omit', cache:'no-store',signal,
    keepalive:tool === 'vroom.worker' && args.action === 'release',
    headers, body:JSON.stringify(payload)});
  const value = await res.json();
  if (!res.ok) throw Object.assign(new Error(value.error || 'Map request failed'), {status:res.status});
  return value;
}
function lock(value) {
  if (value) generation++;
  busy = value;
  $('main').inert = filters.inert = dialog.inert = value;
  $('#search-messages').disabled = $('#refresh').disabled = value;
}
function clearData() {
  productPages.clear();
  if (dialog.open) dialog.close();
  studio?.destroy();
  studio = null;
  dashboardView.destroy();
  panel = '';
  vrooms.clear();
  $('#search-messages').hidden = $('#rooms').hidden = true;
  if (mode === 'rooms' || mode === 'vroom' || mode === 'dashboard') mode = 'canvas';
  $('main').hidden = filters.hidden = true;
  for (const s of ['#summary','#inspector','#identity','#board','footer','#content','#heading','#problem','#count']) $(s).replaceChildren();
  for (const select of filters.querySelectorAll('select')) select.replaceChildren();
  filters.reset();
  $('#scope').textContent = 'Hashish · Product catalog';
  draft.clear();
  expanded = '';
  data = product = selected = target = null;
  applyPresentation();
  signature = '';
  facets = {};
  active = {};
}
// V resolves device languages, fallbacks and personal scope. The browser
// only assigns literal strings to known controls. Product content stays intact.
function webText(id,english) {
  return data?.presentation?.labels?.[id] ?? english;
}
function roomText(id,english) {
  return webText('vroom.' + id,english);
}
function applyPresentation() {
  globalThis.VroomFacets?.update(data);
  const ui = data?.presentation;
  const root = document.documentElement;
  root.lang = ui?.locale || 'en';
  root.dir = ui?.dir === 'rtl' ? 'rtl' : 'ltr';
  root.dataset.scheme = ui?.scheme || 'system';
  const captions = {
    canvas:roomText('map','My Map'),dashboard:roomText('dashboard','Dashboard'),
    decisions:roomText('decisions','Decisions'),index:roomText('index','Knowledge index'),
    overview:roomText('overview','Overview'),discussion:roomText('discussion','Discussion'),
    decision:roomText('decision','Decision'),clear:roomText('clear','Clear'),
    dismiss:webText('pi.chrome.close','Close'),
  };
  for (const [id,text] of Object.entries(captions)) {
    const button = $('#' + id);
    if (button.lastChild?.nodeType === Node.TEXT_NODE) button.lastChild.textContent = text;
  }
  document.title = 'Vroom · ' + captions.canvas + ' · Hashish';
  for (const [id,text] of Object.entries({
    refresh:roomText('refresh','Refresh'),'close-panel':roomText('closePanel','Close panel'),
    preferences:webText('pi.chrome.preferences','Preferences'),
  })) {
    const button = $('#' + id);
    button.setAttribute('aria-label',text);
    button.title = text;
  }
  $('#preferences').hidden = !ui?.settings;
  const search = $('#search-messages');
  const name = webText('pi.search.searchMessages','Search messages').replace(/…$/,'');
  search.querySelector('span').textContent = name;
  search.setAttribute('aria-label',name);
  search.title = name + ' (Ctrl / ⌘ K)';
  $('#dismiss').setAttribute('aria-label',ui && ui.locale !== 'en' ? captions.dismiss : 'Close dialog');
  filters.querySelector('button[type=submit]').textContent = roomText('search','Search');
}

async function browserLink(action, secret) {
  const header = action === 'redeem' ? 'X-Hashish-Pair' : 'X-Hashish-Map';
  const response = await fetch('/pair/' + action,{method:'POST',credentials:'omit',cache:'no-store',
    headers:{'Content-Type':'application/json',[header]:secret},body:'{}'});
  if (!response.ok) throw new Error('Browser link unavailable');
  return response.json();
}
async function redeemBrowserLink(token) {
  key = '';
  try {
    const result = await browserLink('redeem',token);
    if (!/^vroom-tab\.[0-9a-f]{64}$/.test(result.key)) throw new Error();
    key = result.key;
    await refresh();
  } catch {
    tell('Browser link unavailable. Open a new link from the original browser.',true);
  }
}
function pairingControls(view,live) {
  const field = node('input');
  field.id = 'pair-link';
  field.readOnly = true;
  field.autocomplete = 'off';
  field.spellcheck = false;
  field.setAttribute('aria-label','One-time browser link');
  field.onclick = () => field.select();
  const offer = node('div','stack',muted('Open once in another browser on this computer within 10 minutes. Anyone with this link gets your access. A new link replaces this one.'),field);
  function hideOffer() {
    field.value = '';
    offer.hidden = true;
  }
  hideOffer();
  dialog.addEventListener('close',hideOffer,{once:true});
  async function manage(action) {
    if (!live() || issue.disabled) return;
    issue.disabled = revoke.disabled = true;
    status.textContent = '';
    hideOffer();
    try {
      const result = await browserLink(action,key);
      if (!live()) return;
      if (action === 'revoke' && result.disconnected === true) {
        status.textContent = 'Paired browsers disconnected. Pending link canceled.';
      } else if (action === 'issue' && result.url?.startsWith(location.origin + '/#') &&
          /^vroom-pair\.[0-9a-f]{64}$/.test(result.url.slice(location.origin.length + 2))) {
        field.value = result.url;
        offer.hidden = false;
        field.focus();
        field.select();
      } else throw new Error();
    } catch {
      if (live()) status.textContent = 'Could not update browser access. Check your sign-in and try again.';
    } finally { issue.disabled = revoke.disabled = false; }
  }
  const issue = button('Pair browser',() => manage('issue'));
  issue.id = 'pair-browser';
  const revoke = button('Disconnect paired browsers',() => manage('revoke'),'link');
  revoke.id = 'disconnect-browsers';
  const status = muted('');
  status.setAttribute('role','status');
  view.append(node('section','stack pairing-controls',node('div','pairing-buttons',issue,revoke),offer,status));
}
function personalSettings(focus,problem='') {
  const settings = data?.presentation?.settings;
  if (!settings || busy) return;
  dashboardView.view?.stopVoice();
  const chrome = key => webText('pi.chrome.' + key,key);
  const user = product.user;
  const view = node('div','stack personal-settings');
  view.id = 'personal-settings';
  view.dataset.me = '';
  const live = () => dialog.open && view.isConnected && settings === data?.presentation?.settings;
  function row(name,heading,current,options) {
    const source = settings[name];
    const key = 'pi.chrome.' + name;
    const option = button(node('span','',chrome(name)),() => chooseValue(name,key,source,options),'personal-choice');
    option.dataset.preferenceChoice = key;
    option.append(node('span','',node('strong','',current),icon('m9 5 7 7-7 7')));
    view.append(node('section','',node('h3','',chrome(heading)),option));
    return option;
  }
  function chooseValue(name,key,source,options) {
    if (!live()) return;
    const back = button(chrome('back'),() => personalSettings(name),'link');
    const list = node('div','stack personal-settings',back);
    list.id = 'personal-settings';
    for (const {value,label} of options) {
      const item = button(label,async () => {
        if (busy || !list.isConnected || !dialog.open || data?.presentation?.settings !== settings) return;
        const next = value === '' ? null : value;
        if (next === source.value) return personalSettings(name);
        let issue = '';
        lock(true);
        $('#problem').textContent = roomText('saving','Saving…');
        try {
          await request('preferences.save',{key,value:next,version:source.version,revision:source.revision});
        } catch (error) {
          issue = error.message === 'Personal preference changed' ? 'changed' : 'failed';
        } finally { lock(false); }
        const reopen = dialog.open && list.isConnected;
        if (reopen) dialog.close();
        // A lost response can hide a successful commit. Re-read before
        // showing any value and never automatically retry a stale write.
        await refresh();
        if (!reopen || product?.user !== user || !data?.presentation?.settings || dialog.open) return;
        const latest = data.presentation.settings[name];
        if (!issue && latest.value !== next) issue = 'changed';
        personalSettings(name,issue ? roomText(issue,'Check the current settings.') : '');
      },'personal-choice');
      item.dataset.pickOption = value;
      const selected = name === 'language' ? settings.selected : source.value;
      item.setAttribute('aria-pressed',String(value === selected));
      if (value === selected) item.append(icon(paths.check));
      list.append(item);
    }
    modal(chrome(name),list);
    (list.querySelector('[aria-pressed=true]') || back).focus();
  }
  const identity = node('section','personal-session',node('h3','',chrome('thisBrowser')),muted(short(user)));
  identity.dataset.signInGroup = 'here';
  identity.dataset.thisBrowser = '';
  const signOut = button(chrome('signOut'),() => {
    if (!live() || busy) return;
    const confirm = node('div','stack personal-settings',muted(chrome('signOutHereWhat')));
    const current = () => !busy && dialog.open && confirm.isConnected &&
      data?.presentation?.settings === settings && product?.user === user;
    const cancel = button(webText('pi.home.cancel','Cancel'),() => {
      if (current()) personalSettings('sign-in');
    },'link');
    const leave = button(chrome('signOut'),() => {
      if (!current()) return;
      // This launch key belongs to one tab. Drop it before tearing down
      // the page. Keep other sessions and OS credentials intact.
      generation++;
      key = '';
      try { clearData(); } finally { location.replace('/'); }
    });
    leave.dataset.confirmSignOut = '';
    confirm.append(cancel,leave);
    modal(chrome('signOutHereAsk'),confirm);
    cancel.focus();
  },'link');
  signOut.dataset.signInOut = '';
  signOut.setAttribute('aria-label',chrome('signOutHere'));
  identity.append(signOut);
  const accounts = button(chrome('signIns'),() => { if (live()) signOut.focus(); },'link');
  accounts.dataset.meSection = 'sign-ins';
  view.append(accounts,identity);
  if (pairingEnabled && /^[0-9a-f]{64}$/.test(key)) pairingControls(view,live);
  if (key.startsWith('vroom-tab.')) identity.append(muted('Paired browser'));
  const unavailable = chrome('unavailable').replace('{tag}',settings.language.value || '');
  const languages = [{value:'',label:chrome('browserLanguage')},...settings.options];
  const current = settings.unavailable ? unavailable :
    languages.find(o=>o.value === settings.selected)?.label || chrome('browserLanguage');
  view.append(node('h3','',chrome('yourPreferences')));
  const language = row('language','languageAndRegion',current,languages);
  const theme = row('theme','appearance',chrome(settings.theme.value),
    ['system','light','dark'].map(value=>({value,label:chrome(value)})));
  modal(chrome('me'),view);
  $('#problem').textContent = problem;
  (focus === 'sign-in' ? signOut : focus === 'theme' ? theme : language).focus();
}
$('#preferences').onclick = () => personalSettings();
window.addEventListener('languagechange',() => { if (data) refresh(active,true); });

function updateFilters() {
  const lists = {product:'All products',topic:'All topics',status:'Any status',stage:'All stages',
    intent:'All intents',owner:'All owners',outcome:'All outcomes'};
  for (const [name, title] of Object.entries(lists)) {
    const select = filters.elements[name];
    const values = name === 'product' ? data.products.map(p => p.id) : name === 'status' ?
      ['open','decided','closed'] : data.index.items.map(c => c[name]).filter(Boolean);
    if (Object.keys(active).length === 0) facets[name] = [];
    facets[name] = [...new Set([...(facets[name] || []), ...values])].sort();
    select.replaceChildren(new Option(title,''));
    for (const value of facets[name]) {
      const text = name === 'product' ? productFor(value).name : ['topic','intent'].includes(name) ? label(value) : value;
      select.add(new Option(text,value));
    }
    select.value = active[name] || '';
  }
  const {matched,total,truncated} = data.index;
  $('#count').textContent = (truncated ? 'First 500 · ' : '') + matched + ' of ' + total + (total === 1 ? ' case' : ' cases');
}
function snapshotToken(result,next) {
  return JSON.stringify([next,result.index.root,result.layout,result.roomWorkers,result.personalDetail,result.presentation,...result.products.map(p =>
    [p.id,p.catalogDigest,p.discussionDigest,p.permissions,p.capabilities,p.user,p.vrooms,p.providers,p.plugins,p.pageComponents,p.tabsDisabled])]);
}
async function refresh(next = active, quiet = false, pick = null, openRoom = null) {
  if (busy || (dialog.open && !quiet)) return;
  // Background reads must never steal focus from a draft or win a race
  // against a newer filter or a write. Recheck access even inside a dialog.
  if (!quiet) lock(true);
  const ticket = ++generation;
  const seen = vrooms.reader.completed;
  try {
    const result = await request('map.view', next);
    if (ticket !== generation) return;
    // A receipt may have landed while map.view was in flight. Compare
    // the reconciled position before deciding to rebuild the dashboard.
    if (data && seen !== vrooms.reader.completed) vrooms.reader.reconcile(result.products,null);
    vrooms.purgeReviews(result.products);
    let token = snapshotToken(result,next);
    if (quiet && (token === signature || (mode === 'dashboard' && data && vrooms.reader.dashboardReads(result,token)))) {
      // A returning tab can have an unchanged transcript and no active lease.
      if (mode === 'vroom' && !vrooms.worker) vrooms.syncWorker();
      vrooms.reader.resume();
      return result.products;
    }
    // A dialog or drag can defer the dashboard redraw. Withdraw changed
    // component text immediately, including the in-memory copy used by tabs.
    for (const prior of data?.products || []) {
      if (!prior.pageComponents) continue;
      const nextCard = result.products.find(p => p.id === prior.id && p.user === prior.user);
      if (JSON.stringify(prior.pageComponents) !== JSON.stringify(nextCard?.pageComponents)) {
        const editor = $('#content .page-editor');
        if (editor?.dataset.product === prior.id &&
            !nextCard?.pageComponents?.some(c => c.form?.handle === editor.dataset.handle)) {
          editor.remove();
          dialog.close();
        }
        delete prior.pageComponents;
        signature = '';
        if (prior === product) document.querySelectorAll('.product-pages').forEach(el => el.remove());
      }
    }
    const prior = selected, previous = product?.id;
    let destination = openRoom || vrooms.current;
    const waiting = vrooms.waiting;
    if (waiting) {
      const owner = result.products.find(p => p.id === waiting.product);
      const step = vrooms.readRoute(owner,waiting,!destination && quiet);
      if (!step) vrooms.cancelRead();
      if (step === 2) destination = waiting;
    }
    const source = result.products.find(p => p.id === (destination?.product || previous));
    const current = vrooms.current;
    const lost = current && destination === current && !vrooms.files &&
      vrooms.readRoute(source,{user:product?.user,product:current.product,id:current.id},true) === 1;
    // A revoked capability takes precedence over an open modal or a gesture.
    const revoked = lost || (product && data.products.some(p => {
      const update = result.products.find(q => p.id === q.id);
      return !update || p.user !== update.user || p.permissions.some(t => !update.permissions.includes(t));
    }));
    const changingLanguage = quiet && !revoked && dialog.open && $('#personal-settings') &&
      JSON.stringify(data?.presentation) !== JSON.stringify(result.presentation);
    if (changingLanguage) dialog.close();
    let settingsChanged = false;
    if (quiet && !revoked && dialog.open) {
      // Invalidate stale proposals before a user can confirm them. A search
      // or context preview must not show results from a disabled product.
      const settings = $('#plugin-settings');
      const changed = data.products.some(p => {
        const update = result.products.find(q => q.id === p.id);
        if (settings?.dataset.product === p.id) {
          return JSON.stringify(p.plugins) !== JSON.stringify(update.plugins);
        }
        if ($('#message-search')) return canSearchMessages(p) !== canSearchMessages(update);
        return $('.context-preview') && p === product && !pluginEnabled(update,'pi.context');
      });
      if (changed) {
        settingsChanged = !!settings;
        dialog.close();
      }
    }
    if (quiet && !revoked && (dialog.open || studio?.gesture)) {
      if ($('#plugin-settings')) return;
      // Search may have seen a room created since the map opened. Give it
      // fresh summaries without redrawing the active view or losing focus.
      if (dialog.open && $('#message-search')) return result.products;
      // Message pages are pinned to the open revision. Later writes must
      // not move the reader, but loss of room access still closes the view.
      if (dialog.open && $('.message-browser') && canReadRooms(source) &&
          source.vrooms?.some(s => s.id === destination?.id && s.product === source.id)) return;
      const unchanged = source?.vrooms?.some(s => s.id === destination?.id && s.revision === destination.revision);
      // Handoffs can depend on other products, and inherited document
      // reviews on a parent room. Invalidate both when the source changes.
      if (!destination || (!$('.handoff, #reviewed-version') && unchanged && source.catalogDigest === product.catalogDigest &&
          JSON.stringify(source.providers) === JSON.stringify(product.providers))) return;
    }
    if (revoked) {
      // The dialog's close event is asynchronous. Drop all prior data
      // before awaiting another room read, including the map used by
      // navigation, so a slow response cannot expose the previous scope.
      const view = mode;
      clearData();
      if (!destination) mode = view;
      if (lost) vrooms.waitForRead(source.user,current.product,current.id);
    }
    if (destination) {
      const room = await vrooms.read(source,destination.id,!quiet);
      if (ticket !== generation) return;
      if (destination === waiting) {
        if (waiting !== vrooms.waiting) return;
        vrooms.cancelRead();
      }
      // The reader may have opened while this poll was awaiting the
      // transcript. Keep its revision only if the room is still readable.
      if (quiet && !revoked && room && dialog.open && $('.message-browser')) return;
      if (dialog.open) dialog.close();
      vrooms.current = room;
      mode = room ? 'vroom' : 'rooms';
      panel = '';
    }
    $('#rooms').hidden = !result.products.some(canReadRooms);
    if ($('#rooms').hidden && mode === 'rooms') mode = 'canvas';
    if (destination && data && seen !== vrooms.reader.completed) {
      // The transcript read can also overlap a receipt.
      vrooms.reader.reconcile(result.products,vrooms.current);
      token = snapshotToken(result,next);
    }
    data = result;
    applyPresentation();
    active = next;
    signature = token;
    const id = destination?.product || next.product || previous;
    product = productFor(id) || data.products[0];
    if (previous !== product.id) expanded = '';
    selected = data.index.items.find(row => row.product === product.id && row.id === (pick || (previous === product.id && prior?.id)));
    if (pick && selected) {
      pane = 'decision';
      if (mode === 'canvas') panel = 'details';
    }
    if (!selected && pane === 'decision' && !allow('case.get')) pane = 'discussion';
    target = product.nodes.find(n => previous === product.id && n.id === target?.id) || defaultTarget();
    $('main').hidden = filters.hidden = false;
    $('#scope').textContent = data.products.length === 1 ? roomText('catalog','Product catalog') + ' · ' + product.name :
      roomText('organization','Organization map') + ' · ' + data.products.length + ' ' + roomText('products','products');
    $('#identity').textContent = roomText('signedIn','Signed in') + ' · ' + short(product.user);
    updateFilters();
    paint();
    vrooms.reader.resume();
    if (changingLanguage && result.presentation?.settings) personalSettings('language',roomText('changed','Settings changed.'));
    tell(vrooms.waiting ? 'Vroom not available.' :
      settingsChanged ? 'Plugin settings changed. Reopen settings to review them.' : '');
    return result.products;
  } catch (err) {
    if (ticket !== generation) return;
    // On an authorization or transport failure, leave no previous scope on screen.
    clearData();
    tell(err.message + ' Use Refresh to reconnect.', true);
  } finally { if (!quiet) lock(false) }
}
function defaultTarget() {
  return product.nodes.find(n => n.id === 'product:' + product.id) || product.nodes[0];
}
function choose(p, row, tab, section = p.id === product.id ? expanded : '') {
  expanded = section;
  product = p;
  selected = row;
  target = product.nodes.find(n => row?.links.includes(n.id)) || defaultTarget();
  pane = tab;
  paint();
  $('aside').scrollTop = 0;
  if (mode !== 'canvas' && matchMedia('(max-width: 980px)').matches) $('aside').scrollIntoView({block:'start'});
}
function openProduct(id, kind, keyboard=false) {
  const p = productFor(id);
  if (kind === 'rooms') {
    if (!busy && canReadRooms(p)) {
      vrooms.search = {product:p.id};
      $('#rooms').click();
    }
    return;
  }
  panel = kind === 'coding' ? 'details' : kind;
  const tab = kind === 'cases' && p.permissions.includes('case.get') ? 'decision' : 'overview';
  choose(p, null, kind === 'thread' ? 'discussion' : tab,
    kind === 'coding' ? 'components' : p.id === product.id ? expanded : '');
  if (kind === 'coding') $('[data-section="components"] summary')?.focus();
  if (kind === 'thread') $('#message')?.focus({preventScroll:true});
  if (keyboard && kind === 'details') {
    ($('#inspector .new-vroom') || $('#overview')).focus();
  }
}
function closePanel() {
  if (!panel) return;
  panel = '';
  $('aside').hidden = true;
  studio.highlight(null);
}
$('#close-panel').onclick = () => {
  closePanel();
  studio.focusProduct(product.id);
};
async function applyLayout(args) {
  if (busy || !data.layout?.editable) return;
  lock(true);
  studio.status('Saving…');
  try {
    data.layout = await request('map.layout',args);
    signature = snapshotToken(data,active);
    studio.update(data, panel && product.id);
    tell();
  } catch (err) {
    // Restore the authorized snapshot even when the response to a committed write was lost.
    lock(false);
    await refresh();
    if (!data) return;
    if (err.status === 409) {
      // Never replay a gesture against a newer card or edge. A new gesture
      // must start from the authorized snapshot the user can now see.
      const what = args.action === 'move' ? 'card' : 'connection';
      const retry = data.layout?.editable ? ' Review it before trying again.' : '';
      tell('This ' + what + ' changed in another session. The latest map is shown.' + retry, true);
      if (args.id) studio?.focusProduct(args.id);
    } else {
      tell('Layout could not be confirmed. ' + err.message,true);
    }
    return;
  } finally { lock(false) }
  if (args.id && data) studio.focusProduct(args.id);
}
function paint() {
  productPages.bind(product);
  globalThis.VroomFacets?.detach();
  const inRooms = mode === 'rooms' || mode === 'vroom';
  const inDashboard = mode === 'dashboard';
  if (mode !== 'vroom') {
    vrooms.follow?.stop();
    vrooms.reader.stop();
    vrooms.scroll.stop();
    vrooms.detachWorker();
  }
  $('#search-messages').hidden = !data.products.some(canSearchMessages);
  if (!inDashboard) dashboardView.destroy();
  for (const id of ['canvas','rooms','dashboard','decisions','index','overview','discussion','decision']) {
    $('#' + id).setAttribute('aria-pressed',String(id === mode || id === pane || id === 'rooms' && inRooms));
  }
  const items = data.index.items;
  const visible = data.products.filter(p => !active.product || active.product === p.id);
  const free = mode === 'canvas', inline = free && panel === 'thread';
  $('main').classList.toggle('freeform',free);
  $('main').classList.toggle('in-rooms',inRooms);
  $('main').classList.toggle('in-dashboard',inDashboard);
  filters.hidden = $('footer').hidden = free || inRooms || inDashboard;
  if (inRooms || inDashboard) {
    $('aside').hidden = true;
    for (const selector of ['#summary','#inspector','footer']) $(selector).replaceChildren();
    if (inDashboard) dashboardView.render();
    else vrooms.render();
    return;
  }
  board.setAttribute('aria-label','Product map');
  $('aside').hidden = free && !panel;
  $('aside').classList.toggle('floating-thread',inline);
  $('#panes').hidden = inline;
  if (free) {
    studio ||= new Freeform(openProduct, closePanel, applyLayout);
    if (!studio.element.isConnected) {
      board.replaceChildren(studio.element);
      board.scrollTo(0,0);
    }
    studio.update(data, panel && product.id);
  } else {
    const position = board.scrollTop;
    board.replaceChildren(mode === 'decisions' ? decisionGraph(visible,items) : indexList(items));
    board.scrollTop = position;
  }
  if ($('aside').hidden) {
    $('#summary').replaceChildren();
    $('#inspector').replaceChildren();
    return;
  }
  $('#summary').replaceChildren(node('div','eyebrow',roomText('catalog','Product catalog')),node('h2','',product.name),
    muted('Owner · ' + (product.owner || 'Unassigned')),node('p','body',product.description));
  $('#decision').hidden = !allow('case.get');
  $('#discussion').textContent = 'Discussion · ' + product.comments.length;
  if (inline) {
    $('#summary').replaceChildren(node('div','eyebrow','Comments'),node('h2','',product.name),
      button('View product',() => openProduct(product.id,'details'),'link'));
  }
  const rows = items.filter(c => c.product === product.id);
  $('#decision').textContent = selected ? 'Decision' : 'Cases · ' + rows.length;
  const inspector = $('#inspector'), focus = document.activeElement;
  const range = focus.tagName === 'TEXTAREA' ? [focus.selectionStart,focus.selectionEnd] : null;
  if (pane === 'overview') {
    const restoreNew = focus.matches('#inspector .new-vroom') && focus.dataset.product === product.id;
    inspector.replaceChildren(productOverview(product, rows, {
      expanded, truncated:data.index.truncated,
      onExpand: key => {
        expanded = key;
        if (!key) return;
        const group = inspector.querySelector('details[open]');
        const aside = $('aside');
        if (!group || !free) return;
        const area = aside.getBoundingClientRect(), rect = group.getBoundingClientRect();
        // Keep the section title and the first records visible on short screens.
        if (rect.top < area.top || rect.bottom > area.bottom) {
          aside.scrollTop += Math.min(rect.top - area.top - 8, rect.bottom - area.bottom + 12);
        }
      },
      discuss: n => { target = n || defaultTarget(); showPane('discussion') },
      chooseCase: c => choose(product,c,'decision'),
    }));
    if (allow('vroom.read')) inspector.prepend(vrooms.preview(product));
    if (restoreNew) (inspector.querySelector('.new-vroom') || $('#overview')).focus({preventScroll:true});
  } else inspector.replaceChildren(pane === 'discussion' ? discussion(inline) : decision());
  if (free) studio.placePanel();
  if (range && focus.id === 'message' && $('#message')) {
    $('#message').focus({preventScroll:true});
    $('#message').setSelectionRange(...range);
  }
  $('footer').replaceChildren(document.createTextNode(selected ? 'Semantic fingerprint' : 'Catalog revision'),
    node('code','',selected?.fingerprint || short(product.catalogDigest)),
    node('span','','Index root · ' + short(data.index.root)));
  $('footer span').title = data.index.root;
}
// The overview navigates to the same revision-aware discussion and case
// views as the rest of the map. A capability is a label, never an action.
function productOverview(p, rows, {discuss, chooseCase, expanded, onExpand, truncated}) {
  const view = node('div','product-overview');
  const info = p.profile || {};
  const commentCounts = new Map();
  for (const c of p.comments) commentCounts.set(c.target,(commentCounts.get(c.target) || 0) + 1);
  const kinds = kind => p.nodes.filter(n => n.kind === kind);
  const join = parts => parts.filter(Boolean).join(' · ');
  const count = (n, noun) => n + ' ' + noun + (n === 1 ? '' : 's');
  const names = items => join([...new Set(items.map(n => n.provider || n.title))]);
  const sections = {
    profile: 'M4 5h16v14H4zM8 10h2m4 0h2M8 14h8',
    components: box,
    chats: paths.comment,
    design: 'm4 16 12-12 4 4L8 20H4ZM13 7l4 4M4 4l4 4m8 8 4 4',
    standards: 'M12 2 4 5v6q0 7 8 11 8-4 8-11V5ZM8 12l3 3 5-6',
    cases: paths.cases,
    agents: 'M12 3v4M5 7h14q2 0 2 2v9q0 2-2 2H5q-2 0-2-2V9q0-2 2-2M8 12v2m8-2v2M1 12h2m18 0h2',
  };
  function section(key, title, preview, total, body) {
    const text = node('span','section-label',node('strong','',title),node('small','',preview));
    const summary = node('summary','',icon(sections[key]),text);
    if (total != null) summary.append(node('span','section-count',String(total)));
    summary.append(icon('m6 9 6 6 6-6'));
    const group = node('details','product-section',summary,body);
    group.name = 'product-sections';
    group.dataset.section = key;
    group.open = key === expanded;
    group.ontoggle = () => {
      if (!group.isConnected) return;
      const next = view.querySelector('details[open]')?.dataset.section || '';
      if (next === expanded) return;
      expanded = next;
      onExpand(next);
    };
    view.append(group);
  }
  function record(n) {
    const meta = join([n.kind === 'api' && 'API', n.provider, n.componentKind, n.language, n.archived && 'Archived',
      {sad:'Solution architecture',tad:'Technical architecture',networkDiagram:'Network diagram'}[n.designRole]]);
    const standard = n.kind === 'trait' || n.kind === 'rule';
    const label = standard ? n.id.slice(n.kind.length + 1) : n.title;
    const item = node('div','record');
    const open = button(node('strong','',label),() => discuss(n),'record-open');
    open.setAttribute('aria-label','Discuss ' + label);
    const notes = commentCounts.get(n.id);
    open.append(node('span','record-chat',icon(paths.comment),notes ? String(notes) : 'Discuss'));
    item.append(open);
    if (meta) item.append(muted(meta));
    if (standard || n.description) item.append(node('p','',standard ? n.title : n.description));
    if (n.rules?.length) item.append(muted('Activates ' + n.rules.join(', ')));
    if (['chat','designSpace'].includes(n.kind) && n.url) {
      // Never navigate on selection, or embed or fetch private destinations.
      let url;
      try { url = new URL(n.url) } catch { return item }
      if (url.protocol === 'https:' && !url.username && !url.password && !url.search && !url.hash) {
        const link = node('a','space-link',url.host,icon('M14 4h6v6M20 4 9 15M10 5H4v15h15v-6'));
        link.href = url.href;
        link.target = '_blank';
        link.rel = 'noopener noreferrer';
        link.setAttribute('aria-label','Open ' + n.title + ' on ' + url.host + ' in a new tab');
        item.append(link);
      }
    }
    return item;
  }
  const profile = node('dl','profile-fields');
  const fields = {portfolio:'Portfolio',productFamily:'Product family',productTopic:'Topic',
    lifecycle:'Lifecycle',tier:'Tier',sourcing:'Sourcing',stack:'Stack',status:'Catalog status',
    technicalOwner:'Technical owner',supportTeam:'Support team',approver:'Approver'};
  for (const [key,title] of Object.entries(fields)) {
    if (info[key]) profile.append(node('dt','',title),node('dd','',info[key]));
  }
  const profileBody = node('div','section-content',profile,
    button('Discuss product',() => discuss(p.nodes.find(n => n.id === 'product:' + p.id)),'link'));
  section('profile','Product profile',join([info.portfolio,info.productFamily,info.lifecycle]) || p.id,null,profileBody);

  const spaces = [...kinds('designSpace'),...kinds('document').filter(n => n.designRole)];
  const integrations = kinds('integration');
  for (const [key,title,items,empty] of [
    ['components',roomText('components','Components') + (kinds('api').length ? ' · APIs' : ''),
      [...kinds('component'),...kinds('api')],'No components listed'],
    ['chats',integrations.length ? 'Chat connectors & integrations' : 'Chat connectors',
      [...kinds('chat'),...integrations],'No chats linked'],
    ['design','Design spaces',spaces,'No spaces or design documents linked'],
  ]) {
    const body = node('div','section-content',...items.map(record));
    if (!items.length) body.append(muted(empty + ' in this product’s catalog.'));
    section(key,title,names(items) || empty,items.length,body);
  }

  const traits = kinds('trait'), rules = kinds('rule');
  const standards = node('div','section-content');
  if (traits.length) standards.append(node('h3','eyebrow','Traits'),...traits.map(record));
  if (rules.length) standards.append(node('h3','eyebrow','Active rules'),...rules.map(record));
  if (!standards.childElementCount) standards.append(muted('No rules or traits listed.'));
  section('standards','Standards & traits',join([count(rules.length,'active rule'),count(traits.length,'trait')]),null,standards);

  if (p.permissions.includes('case.get')) {
    const cases = node('div','section-content');
    const totals = ['open','decided','closed'].map(s => {
      const n = rows.filter(c => c.status === s).length;
      return n ? n + ' ' + s : '';
    });
    for (const c of rows) {
      const entry = button(c.title,() => chooseCase(c),'case-link');
      entry.append(badge(c.status));
      cases.append(entry);
    }
    if (truncated) cases.append(muted('Only the first 500 matches are shown. Narrow the search in Decisions.'));
    else if (!rows.length) cases.append(muted('No matching cases for this product.'));
    section('cases','Cases',join(totals) || (truncated ? 'Partial results' : 'No matching cases'),rows.length,cases);
  }

  const agents = p.capabilities?.agents || [];
  const skills = agents.flatMap(a => a.skills);
  const tools = new Set(skills.flatMap(s => s.tools));
  const grants = node('div','section-content');
  for (const agent of agents) {
    grants.append(node('h3','agent-name',node('span','eyebrow','Agent'),agent.name));
    const matrix = node('dl','skill-matrix',node('dt','caption','Skill'),node('dd','caption','Tools'));
    for (const skill of agent.skills) {
      matrix.append(node('dt','',skill.name),node('dd','',skill.tools.join(' → ') || 'No tools'));
    }
    grants.append(matrix);
  }
  if (!agents.length) grants.append(muted('No agent details available.'));
  section('agents','Agents, skills & tools',join([count(agents.length,'agent'),count(skills.length,'skill'),count(tools.size,'tool')]),null,grants);
  if (mode === 'canvas') view.append(mapShortcutControls(p));
  return view;
}

function mapShortcutControls(p) {
  const status = node('small','');
  status.setAttribute('role','status');
  const group = node('details','map-shortcuts',node('summary','',roomText('shortcuts','Map shortcuts')),status);
  group.hidden = true;
  for (const [name,title] of [['vroom.components',webText('pi.home.coding','Coding')],['vroom.rooms','Vrooms']]) {
    globalThis.VroomFacets?.mount(name,p,group,(_active,set) => {
      group.hidden = false;
      const input = node('input');
      input.type = 'checkbox';
      input.dataset.shortcut = name;
      input.onchange = () => {
        status.textContent = set(input.checked) ? '' : roomText('temporary','Saved for this page only');
      };
      status.before(node('label','',input,title));
      return visible => { input.checked = visible; };
    });
  }
  return group;
}

function card(title, detail, action, cls, symbol) {
  const el = button(node('strong','',title), action, 'card ' + cls);
  if (symbol) el.prepend(symbol);
  if (detail) el.append(detail);
  return el;
}
function noCases() {
  const empty = node('div','empty',data.index.total ? 'No matching cases' : 'No cases to show');
  if (allow('case.open')) empty.append(button('Open case', newCase, 'primary'));
  return empty;
}
function decisionGraph(products, rows) {
  const headings = node('div','headings',...['Products','Cases','Outcomes'].map(t => node('span','',t)));
  const [left,mid,right] = [1,2,3].map(() => node('div','lane'));
  const wires = document.createElementNS('http://www.w3.org/2000/svg','svg');
  wires.setAttribute('class','wires');
  wires.setAttribute('aria-hidden','true');
  const start = new Map(), end = new Map(), edges = [];
  for (const p of products) {
    const cases = rows.filter(c => c.product === p.id);
    const count = cases.length + (cases.length === 1 ? ' case' : ' cases');
    const detail = p.permissions.includes('case.get') ? [count] : [];
    detail.push(p.comments.length + (p.comments.length === 1 ? ' comment' : ' comments'));
    const item = card(p.name,node('small','',detail.join(' · ')),() => choose(p,null,'overview'),
      p === product ? 'selected' : '',node('span','tile',icon(box)));
    start.set(p.id,item);
    left.append(item);
    for (const row of cases) {
      const entry = card(row.title,badge(row.status),() => choose(p,row,'decision'),
        'case' + (selected === row ? ' selected' : ''));
      mid.append(entry);
      if (row.outcome && !end.has(row.outcome)) {
        const group = rows.filter(r => r.outcome === row.outcome);
        const el = card(row.outcome,node('small','',group.length + (group.length === 1 ? ' case' : ' cases')),
          () => {
            $('#advanced').hidden = false;
            $('#more').setAttribute('aria-expanded','true');
            filters.elements.outcome.value = row.outcome;
            applyFilters();
          },
          selected?.outcome === row.outcome ? 'selected' : '',icon(bullseye));
        end.set(row.outcome,el);
        right.append(el);
      }
      const cls = row === selected ? 'active' : sameIntent(row) ? 'related' : '';
      edges.push([item,entry,cls]);
      if (row.outcome) edges.push([entry,end.get(row.outcome),cls]);
    }
  }
  if (!rows.length) mid.append(noCases());
  if (!end.size) right.append(node('div','empty','No outcome linked'));
  const lanes = node('div','lanes',wires,left,mid,right);
  const observer = new ResizeObserver(() => {
    if (!lanes.isConnected) { observer.disconnect(); return }
    const origin = lanes.getBoundingClientRect();
    wires.replaceChildren();
    for (const [from,to,cls] of edges) {
      const a = from.getBoundingClientRect(), b = to.getBoundingClientRect();
      const x = a.right-origin.left, y = a.top+a.height/2-origin.top;
      const u = b.left-origin.left, v = b.top+b.height/2-origin.top, k = (x+u)/2;
      const path = document.createElementNS(wires.namespaceURI,'path');
      path.setAttribute('d',['M',x,y,'C',k,y,k,v,u,v].join(' '));
      path.setAttribute('class',cls);
      wires.append(path);
    }
  });
  observer.observe(lanes);
  return node('div','canvas',headings,lanes);
}
function indexList(rows) {
  const list = node('div','list',node('h3','','Decision paths'),muted('Stage / Topic / Intent / Product / Case'));
  if (!rows.length) list.append(noCases());
  for (const row of rows) {
    const el = card(row.title,node('code','',row.path),() => choose(productFor(row.product),row,'decision'),
      selected === row ? 'selected' : '',badge(row.status));
    el.append(node('small','',productFor(row.product).name + ' · Revision ' + short(row.revision)));
    list.append(el);
  }
  return list;
}
function modal(title, content) {
  $('#problem').textContent = '';
  $('#heading').textContent = title;
  $('#content').replaceChildren(content);
  if (!dialog.open) dialog.showModal();
  dialog.scrollTop = 0;
}
async function save(tool, args, onSuccess) {
  if (busy) return;
  lock(true);
  try {
    await request(tool,args);
  } catch (err) {
    if (dialog.open) $('#problem').textContent = err.message;
    else tell(err.message,true);
    queueMicrotask(() => refresh(active,true));
    return;
  } finally { lock(false) }
  if (dialog.open) dialog.close();
  if (onSuccess) onSuccess();
  const pick = tool === 'case.open' ? args.id : null;
  if (pick) {
    filters.reset();
    for (const s of filters.querySelectorAll('select')) s.value = '';
  }
  await refresh(pick ? {} : active,false,pick);
}
function byline(actor, at) {
  const [role,user] = actor.split('@');
  const who = user === product.user ? 'You · ' + role : role + (user ? ' · ' + short(user) : '');
  const line = node('div','byline',node('strong','',who),stamp(at));
  line.title = actor + ' · ' + at;
  return line;
}
function formDialog(title, fields, submit, action, lead) {
  const form = node('form','form');
  if (lead) form.append(lead);
  for (const [name,caption,type,placeholder] of fields) {
    const el = node(type === 'text' ? 'textarea' : 'input');
    el.name = name;
    el.required = true;
    el.maxLength = type === 'slug' ? 64 : type === 'id' ? 128 : 4096;
    el.placeholder = placeholder || '';
    if (type === 'id') el.pattern = '[a-zA-Z0-9_.\\-]+';
    if (type === 'slug') {
      el.pattern = '[a-z0-9]([a-z0-9\\-]*[a-z0-9])?';
      el.title = 'Use lowercase letters, digits and internal hyphens';
    }
    form.append(node('label','',caption,el));
  }
  form.append(node('button','primary',submit));
  form.onsubmit = e => {
    e.preventDefault();
    const values = Object.fromEntries(new FormData(form));
    for (const k of Object.keys(values)) values[k] = values[k].trim();
    action(values);
  };
  modal(title,form);
}
function newCase() {
  const link = target.id;
  formDialog('Open a case',[
    ['id','Case ID','id','delivery-31'],['description','Decision question','text','Who should receive failed deliveries?'],
    ['stage','Lifecycle stage','slug','operations'],['topic','Topic','slug','ownership'],
    ['intent','Intent','slug','route-exceptions'],['outcome','Business outcome','','Reach the right owner'],
    ['alternative','Alternative','text'],['check','How will you check the result?','text']
  ],'Open case',args => save('case.open',{...args,links:[link]}),muted(product.name + ' · Linked to ' + link));
}
async function inspect(tool, args) {
  lock(true);
  try {
    const result = await request(tool,args);
    const content = node('div','stack');
    if (tool === 'context.get') {
      content.append(muted(result.id + ' · ' + short(result.hash)),node('pre','',result.chunk));
      if (result.nextOffset > 0 && result.nextOffset < result.totalBytes) {
        content.append(button('Next page', () => {
          dialog.close();
          inspect(tool,{id:result.hash,offset:result.nextOffset});
        }));
      }
    } else {
      content.append(muted(result.evidence.length + ' evidence records · ' + result.omitted +
        ' omitted · ' + result.rules.length + ' rules included'));
      for (const record of result.evidence) {
        const title = record.kind === 'comment' ? 'Reviewed comment · untrusted' : record.title;
        content.append(fact(title,record.data?.message || record.snippet || record.id));
      }
      const raw = node('pre','',JSON.stringify(result,null,2));
      const details = node('details','',node('summary','','Full context packet'),raw);
      content.append(details);
    }
    modal(tool === 'context.get' ? 'Catalog evidence' : 'Product context',content);
  } catch (err) { tell(err.message,true) }
  finally { lock(false) }
}
function comment(row) {
  const line = byline(row.actor,row.at);
  line.append(badge(row.status));
  if (row.stale) line.append(badge('stale'));
  const block = node('article',row.replyTo ? 'entry reply' : 'entry',line,node('p','body',row.message));
  if (row.reviewer) block.append(node('div','byline','Reviewed by',byline(row.reviewer,row.reviewedAt)));
  if (row.stale) {
    block.append(muted('Earlier catalog revision · ' + short(row.hash)));
    return block;
  }
  const actions = node('div','actions');
  if (allow('map.comment') && !row.replyTo) {
    actions.append(button('Reply',() => {
      const id = crypto.randomUUID();
      formDialog('Reply to comment',[['message','Reply','text']],'Post reply',args =>
        save('map.comment',{...args,id,target:row.target,hash:row.hash,replyTo:row.id}),muted(row.message));
    },'link'));
  }
  if (allow('map.review') && row.status === 'pending' && !row.actor.endsWith('@' + product.user)) {
    for (const verdict of ['accept','reject']) {
      const title = verdict === 'accept' ? 'Accept for context' : 'Reject';
      actions.append(button(title,() => {
        const body = node('div','stack',byline(row.actor,row.at),node('p','body',row.message),
          muted('The review is final for this comment. Replies are reviewed separately.'),
          button('Confirm ' + verdict,() => save('map.review',{id:row.id,verdict}),'primary'));
        modal(title,body);
      }));
    }
  }
  if (actions.childElementCount) block.append(actions);
  return block;
}
function discussion(inline = false) {
  const select = node('select');
  const counts = new Map();
  for (const c of product.comments) counts.set(c.target,(counts.get(c.target) || 0) + 1);
  for (const n of product.nodes) {
    select.add(new Option(n.kind + ' · ' + n.title + (counts.has(n.id) ? ' (' + counts.get(n.id) + ')' : ''),n.id));
  }
  select.value = target.id;
  select.onchange = () => { target = product.nodes.find(n => n.id === select.value); paint() };
  const details = muted(target.id + ' · ' + short(target.hash));
  details.title = target.source + ' · ' + target.hash;
  const actions = node('div','actions');
  if (allow('context.get')) actions.append(button('View record',() => inspect('context.get',{id:target.hash})));
  if (allow('context.build')) actions.append(button('Build context',() =>
    inspect('context.build',{query:target.hash,depth:1,budgetBytes:32768,limit:50}),'primary'));
  if (allow('case.open')) actions.append(button('Open case',newCase));
  const view = node('div','stack');
  if (!inline) view.append(node('label','','Catalog record',select),details,actions);
  if (allow('map.comment')) {
    const input = node('textarea');
    input.id = 'message';
    input.required = true;
    input.maxLength = 4096;
    input.placeholder = 'Share evidence or ask a question…';
    const draftKey = JSON.stringify([product.id,target.id,target.hash]);
    const prior = draft.get(draftKey);
    input.value = prior?.message || '';
    input.oninput = () => draft.set(draftKey,{id:crypto.randomUUID(),message:input.value});
    const form = node('form','stack',node('label','',inline ? 'Comment on ' + product.name : 'Comment on this revision',input),
      node('div','row',muted('4,096 bytes max'),node('button','primary','Post comment')));
    form.onsubmit = e => {
      e.preventDefault();
      const message = input.value.trim();
      if (!message || new TextEncoder().encode(message).length > 4096) {
        tell('Enter a comment of 1 to 4,096 bytes.',true);
        return;
      }
      save('map.comment',{target:target.id,hash:target.hash,message,id:draft.get(draftKey)?.id || crypto.randomUUID()},
        () => draft.delete(draftKey));
    };
    view.append(form);
  }
  const rows = product.comments.filter(c => c.target === target.id);
  view.append(muted('Only comments accepted by another person on this revision can enter context.'));
  const replies = new Map();
  for (const row of rows) {
    if (!replies.has(row.replyTo)) replies.set(row.replyTo,[]);
    replies.get(row.replyTo).push(row);
  }
  for (const row of (replies.get('') || []).reverse()) {
    view.append(node('div','thread',comment(row),...(replies.get(row.id) || []).map(comment)));
  }
  if (!rows.length) view.append(node('div','empty','No comments on this record yet.'));
  const currentIds = new Set(product.nodes.map(n => n.id));
  const missing = product.comments.filter(c => !currentIds.has(c.target));
  if (!inline && missing.length) {
    const archive = node('details','',node('summary','','Removed records · ' + missing.length));
    for (const row of missing) archive.append(muted(row.target),comment(row));
    view.append(archive);
  }
  return view;
}
function decision() {
  const view = node('div','stack');
  const row = selected;
  if (!row) {
    if (allow('case.open')) view.append(button('Open case',newCase,'primary'));
    const rows = data.index.items.filter(c => c.product === product.id);
    if (!rows.length) view.append(muted('No matching cases for this product.'));
    for (const c of rows) view.append(card(c.title,badge(c.status),() => choose(product,c,'decision'),'case'));
    return view;
  }
  view.append(button('All cases',() => choose(product,null,'decision'),'link'));
  view.append(node('div','byline',badge(row.status),row.id,' · ',short(row.revision)),node('h3','',row.title));
  for (const [key,heading] of Object.entries({outcome:'Business outcome',alternative:'Alternative',
    decision:'Decision',reason:'Reason',why:'Business rationale',check:'Verification plan'})) {
    if (row[key]) view.append(fact(heading,row[key]));
  }
  for (const id of row.links) {
    const n = product.nodes.find(n => n.id === id);
    if (n) view.append(button('Discuss · ' + n.title,() => { target = n; pane = 'discussion'; paint() }));
    else view.append(muted('Reference · ' + id));
  }
  const controls = node('div','actions');
  function action(tool,title,fields,primary = false) {
    if (!allow(tool)) return;
    controls.append(button(title,() => formDialog(title,fields,title,
      values => save(tool,tool === 'memory.record' ? {...values,stage:row.stage,links:['case:' + row.id]} :
        {...values,id:row.id}),muted(row.title)),primary ? 'primary' : ''));
  }
  if (row.status !== 'closed') action('case.message','Add case note',[['message','Case log entry','text']]);
  if (row.status === 'open') action('case.decide','Decide',[['message','Decision','text'],['reason','Reason','text'],['why','Business rationale','text']],true);
  if (row.status === 'decided') action('case.close','Close case',[['message','Closing note','text']]);
  action('memory.record','Record result',[['id','Observation ID','id'],['description','Observed result','text'],['evidence','Evidence','text']]);
  view.append(controls,node('div','eyebrow','Observations'));
  if (!row.observations.length) view.append(muted('No result recorded.'));
  for (const item of row.observations) view.append(fact(item.description,item.evidence),byline(item.actor,item.at));
  const related = data.index.items.filter(c => c !== row && sameIntent(c));
  if (related.length) view.append(node('div','eyebrow','Same intent · ' + related.length));
  for (const c of related) {
    view.append(button(productFor(c.product).name + ' · ' + c.id,() => choose(productFor(c.product),c,'decision')));
  }
  view.append(node('div','eyebrow','Case log'));
  for (const item of row.messageLog) view.append(node('div','entry',byline(item.actor,item.at),fact(item.event,item.message)));
  return view;
}
function applyFilters() {
  const next = Object.fromEntries([...new FormData(filters)].filter(([,v]) => v.trim()));
  refresh(next);
}
filters.onsubmit = event => { event.preventDefault(); applyFilters() };
filters.onchange = event => { if (event.target.tagName === 'SELECT') applyFilters() };
$('#clear').onclick = () => { filters.reset(); refresh({}) };
$('#more').onclick = () => {
  $('#advanced').hidden = !$('#advanced').hidden;
  $('#more').setAttribute('aria-expanded',String(!$('#advanced').hidden));
};
$('#refresh').onclick = () => refresh();
$('#search-messages').onclick = searchMessages;
document.addEventListener('keydown',e => {
  if (!(e.ctrlKey || e.metaKey) || e.key.toLowerCase() !== 'k' || e.altKey || e.shiftKey ||
      !acceptsRoomKey(e) || busy || studio?.gesture || $('#search-messages').hidden) return;
  // Dashboard commands and dialogs live inside a shadow root.
  if (mode === 'dashboard' && dashboardView.view?.mobile) return;
  if (e.target.id === 'dashboard-host' && e.composedPath().some(el =>
      el.matches?.('dialog,input,textarea,select,[contenteditable]'))) return;
  if (dialog.open && !$('#message-search')) return;
  e.preventDefault();
  if (dialog.open) $('#message-search').focus();
  else searchMessages();
});
// A pending save owns its confirmation. Programmatic closure on
// sign-out remains unconditional.
dialog.addEventListener('cancel',e => {
  if (VroomSheets.dismiss('escape',dialog.open,false,false,busy) === 'ignored') e.preventDefault();
});
$('#dismiss').onclick = () => {
  if (VroomSheets.dismiss('cancel',dialog.open,false,false,busy) === 'closed') dialog.close();
};
dialog.onclose = () => { if (!dialog.open) $('#content').replaceChildren() };
for (const [target,event] of [[window,'focus'],[window,'online'],[dialog,'close']]) {
  target.addEventListener(event,() => {
    if (event === 'online') vrooms.reader.failed = null;
    requestAnimationFrame(() => vrooms.reader.check());
  });
}
for (const id of ['canvas','rooms','dashboard','decisions','index']) $('#' + id).onclick = () => {
  if (!data || busy || id === mode) return;
  if (dashboardView.view?.saving) return dashboardView.view.alert('Wait for your layout to save, then try again.');
  generation++;
  studio?.cancel();
  vrooms.detachWorker();
  vrooms.current = null;
  vrooms.files = null;
  panel = '';
  mode = id;
  if (['canvas','rooms','dashboard'].includes(id) && Object.keys(active).length) {
    filters.reset();
    refresh({});
  } else paint();
};
function showPane(id) {
  pane = id;
  paint();
  $('aside').scrollTop = 0;
}
for (const id of ['overview','discussion','decision']) $('#' + id).onclick = () => showPane(id);
if (/^[0-9a-f]{64}$/.test(key)) refresh();
else if (pairingEnabled && /^vroom-pair\.[0-9a-f]{64}$/.test(key)) redeemBrowserLink(key);
else tell('Open the full private link from your hashish vroom or hashish map command.',true);
setInterval(() => { if (data && !document.hidden) refresh(active,true) },20000);
function roomVisibility() {
  if (document.hidden || vrooms.pageHidden) {
    vrooms.reader.suspended = true;
    return vrooms.detachWorker();
  }
  if (data) refresh(active,true);
}
let stopRoomVisibility = vrooms.reader.listen(roomVisibility);
window.addEventListener('pagehide',() => {
  vrooms.pageHidden = true;
  stopRoomVisibility();
  roomVisibility();
});
window.addEventListener('pageshow',() => {
  if (!vrooms.pageHidden) return;
  vrooms.pageHidden = false;
  stopRoomVisibility = vrooms.reader.listen(roomVisibility);
  roomVisibility();
});
