import { openPlayer } from './player.js'
import { certificateHelp, httpsLink, readHandoff } from './handoff.js'

const $ = selector => document.querySelector(selector)
const icons = {
  grid: '<rect x="3" y="3" width="7" height="7" rx="2"/><rect x="14" y="3" width="7" height="7" rx="2"/><rect x="3" y="14" width="7" height="7" rx="2"/><rect x="14" y="14" width="7" height="7" rx="2"/>',
  heart: '<path d="M20.5 5.7a5.57 5.57 0 0 0-7.9 0l-.6.7-.6-.7a5.58 5.58 0 0 0-7.9 7.9l8.5 8 8.5-8a5.58 5.58 0 0 0 0-7.9Z"/>',
  search: '<circle cx="10.5" cy="10.5" r="7.6"/><path d="m16 16 5 5"/>',
  filters: '<path d="M3 7h4m5 0h9M3 17h9m5 0h4"/><circle cx="9" cy="7" r="2.5"/><circle cx="15" cy="17" r="2.5"/>',
  x: '<path d="m5 5 14 14M5 19 19 5"/>',
  play: '<path d="M5 4a1.3 1.3 0 0 1 2-1l13 8a1.2 1.2 0 0 1 0 2L7 21a1.3 1.3 0 0 1-2-1Z" fill="currentColor" stroke="none"/>',
  image: '<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="1.6"/><path d="m6 20 8.6-9 6.4 6"/>',
  vr: '<path d="M2 9c.4-4 4-4 10-4s9.6 0 10 4v5c0 5-5 7-8 3q-2-2-4 0c-3 4-8 2-8-3Z"/>',
  left: '<path d="m15 5-7 7 7 7"/>',
  right: '<path d="m9 5 7 7-7 7"/>'
}

function icon(key) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
  for (const [name, value] of Object.entries({
    viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': '1.8',
    'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true'
  })) svg.setAttribute(name, value)
  svg.innerHTML = icons[key]
  return svg
}
document.querySelectorAll('[data-icon]').forEach(el => el.append(icon(el.dataset.icon)))

const upgrade = httpsLink(location.href)
if (upgrade) {
  $('#vr-instructions').textContent = certificateHelp
  $('#vr-offer a').href = upgrade
  $('#vr-offer').hidden = false
}
let handoff = readHandoff(location.href)

function el(tag, cls, text) {
  const node = document.createElement(tag)
  node.className = cls
  if (text) node.textContent = text
  return node
}
function clock(s) {
  const n = Math.floor(s)
  const part = t => String(t).padStart(2, '0')
  return (n >= 3600 ? Math.floor(n / 3600) + ':' : '') + part(Math.floor(n / 60) % 60) + ':' + part(n % 60)
}
function label({ layout, projection }) {
  const depth = layout === 'mono' ? '2D' : '3D'
  return ({ flat: '', vr180: 'VR180 · ', vr360: '360° · ' })[projection] + depth
}

const state = { items: [], favorites: false, kind: 'all', feature: 0, limit: 60, playing: false }
const prefKey = 'StereoPort.library.v1'
let prefs = {}
try { prefs = JSON.parse(localStorage.getItem(prefKey)) || {} } catch {}
function save() {
  try { localStorage.setItem(prefKey, JSON.stringify(prefs)) } catch {}
}
function pref(item) {
  return prefs[item.id] ??= { like: false, resume: 0, time: 0 }
}
function heart(button, item) {
  const liked = pref(item).like
  button.setAttribute('aria-pressed', liked)
  button.setAttribute('aria-label', (liked ? 'Remove from favorites, ' : 'Add to favorites, ') + item.title)
  button.onclick = () => {
    pref(item).like = !liked
    save()
    if (state.favorites) return render()
    heart(button, item)
    const other = button.id === 'like' ? document.getElementById('like-' + item.id) :
      $('#like').dataset.id === item.id && $('#like')
    if (other) heart(other, item)
  }
}
function open(item, transfer) {
  const p = pref(item)
  const trigger = document.activeElement
  state.playing = true
  let lastSave = 0
  openPlayer({ ...item, resume: transfer?.seconds ?? p.resume }, {
    fromHTTP: Boolean(transfer),
    onProgress(seconds, duration) {
      p.resume = seconds > 2 && seconds < duration - 2 ? seconds : 0
      p.time = Date.now()
      if (p.time - lastSave > 3000) {
        lastSave = p.time
        save()
      }
    },
    onClose() {
      save()
      state.playing = false
      state.feature = 0
      render()
      document.getElementById(trigger?.id)?.focus({ preventScroll: true })
    }
  })
}
function feature() {
  const list = state.items
  const recent = list.filter(item => pref(item).resume > 0).sort((a, b) => pref(b).time - pref(a).time)
  const highlights = [...new Set([...recent, ...list.filter(item => item.preview), ...list])].slice(0, 5)
  $('#feature').hidden = state.favorites || !$('#search').hidden || !highlights.length
  if ($('#feature').hidden) return
  state.feature %= highlights.length
  const item = highlights[state.feature]
  const video = item.kind === 'video'
  const position = pref(item).resume
  $('#cover').hidden = !item.preview
  if (item.preview && $('#cover').getAttribute('src') !== item.preview) $('#cover').src = item.preview
  $('#eyebrow').textContent = position ? 'Continue watching' : 'Recently added'
  $('.story h1').textContent = item.title
  const info = el('span', '', label(item.format))
  info.prepend(icon(item.format.projection === 'flat' ? video ? 'play' : 'image' : 'vr'))
  $('.meta').replaceChildren(info)
  if (video && item.duration) $('.meta').append(el('span', '', (position ? clock(position) + ' / ' : '') + clock(item.duration)))
  $('.meta').append(el('span', '', item.folder))
  $('#play').replaceChildren(icon(video ? 'play' : 'image'), position ? 'Resume' : video ? 'Play video' : 'View photo')
  $('#play').onclick = () => open(item)
  $('#like').dataset.id = item.id
  heart($('#like'), item)
  $('.carousel').hidden = highlights.length <= 1
  $('#steps').replaceChildren(...highlights.map((_, i) => el('i', i === state.feature ? 'current' : '')))
  function shift(by) {
    state.feature = (state.feature + highlights.length + by) % highlights.length
    feature()
  }
  $('#prev').onclick = () => shift(-1)
  $('#next').onclick = () => shift(1)
}

function tile(item) {
  const node = el('article', 'tile')
  const button = el('button', 'tile-open')
  button.id = 'show-' + item.id
  const poster = el('div', 'poster')
  if (item.preview) {
    const image = new Image()
    image.alt = ''
    image.loading = 'lazy'
    image.src = item.preview
    image.onerror = () => image.remove()
    poster.append(image)
  }
  const video = item.kind === 'video'
  const runtime = el('div', 'runtime', video && item.duration ? clock(item.duration) : '')
  runtime.prepend(icon(video ? 'play' : 'image'))
  poster.append(el('div', 'badge', label(item.format)), runtime)
  if (video && pref(item).resume && item.duration) {
    const bar = el('span', 'done')
    bar.style.width = Math.min(100, 100 * pref(item).resume / item.duration) + '%'
    poster.append(bar)
  }
  button.append(poster, el('span', 'name', item.title))
  button.setAttribute('aria-label', (video ? 'Play ' : 'View ') + item.title + ', ' + label(item.format))
  button.onclick = () => open(item)
  const like = el('button', 'circle heart')
  like.id = 'like-' + item.id
  like.append(icon('heart'))
  heart(like, item)
  node.append(button, like)
  return node
}

function render(resetLimit = false) {
  if (resetLimit) state.limit = 60
  const type = $('#type').value
  const folder = $('#folder').value
  const search = $('#query').value.trim().toLocaleLowerCase()
  const items = state.items.filter(item =>
    (!state.favorites || pref(item).like) &&
    (state.kind === 'all' || item.kind === state.kind) &&
    (folder === 'all' || item.folderID === folder) &&
    (type === 'all' || item.format.projection === type ||
      (item.format.layout === 'mono' ? type === 'mono' : type === 'stereo')) &&
    (!search || (item.title + ' ' + item.folder).toLocaleLowerCase().includes(search))
  )
  switch ($('#order').value) {
    case 'title': items.sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true })); break
    case 'duration': items.sort((a, b) => b.duration - a.duration); break
    case 'old': items.reverse(); break
  }
  feature()
  $('.browse').hidden = false
  $('#home').setAttribute('aria-pressed', !state.favorites)
  $('#saved').setAttribute('aria-pressed', state.favorites)
  $('.browse h2').textContent = search ? 'Results' : state.favorites ? 'Favorites' : 'All media'
  $('#count').textContent = items.length
  $('#filters').classList.toggle('active', type !== 'all' || folder !== 'all' || $('#order').value !== 'new')
  for (const tab of $('#tabs').children) tab.setAttribute('aria-pressed', tab.dataset.kind === state.kind)
  $('#grid').replaceChildren(...items.slice(0, state.limit).map(tile))
  $('#more').hidden = items.length <= state.limit
  $('#notice').hidden = !!items.length
  $('#notice').textContent = !state.items.length ? 'Add a folder on the Mac and rescan the library.' :
    state.favorites && !state.items.some(i => pref(i).like) ? 'Select a heart to keep a favorite here.' :
    'No matches. Try another search or reset your filters.'
}

function resetFilters() {
  state.kind = 'all'
  $('#type').value = $('#folder').value = 'all'
  $('#order').value = 'new'
  $('#query').value = ''
  render(true)
}
function search(show) {
  $('#search').hidden = !show
  $('#find').setAttribute('aria-expanded', show)
  if (show) $('#query').focus()
  else $('#query').value = ''
  render(true)
}
$('#find').onclick = () => search($('#search').hidden)
$('#close').onclick = () => search(false)
$('#query').oninput = () => render(true)
$('#query').onkeydown = event => { if (event.key === 'Escape') search(false) }
$('#filters').onclick = () => {
  $('#options').hidden = !$('#options').hidden
  $('#filters').setAttribute('aria-expanded', !$('#options').hidden)
}
$('#reset').onclick = resetFilters
for (const menu of document.querySelectorAll('#options select')) menu.onchange = () => render(true)
for (const tab of $('#tabs').children) tab.onclick = () => { state.kind = tab.dataset.kind; render(true) }
$('#home').onclick = () => { state.favorites = false; search(false); resetFilters() }
$('#saved').onclick = () => { state.favorites = true; search(false); resetFilters() }
$('#more').onclick = () => { state.limit += 60; render() }

let previous = ''
let busy = false
async function refresh(force = false) {
  if (busy || state.playing || document.hidden) return
  busy = true
  try {
    const response = await fetch('catalog', { cache: 'no-store', signal: AbortSignal.timeout(10000) })
    if (!response.ok) throw new Error('Offline')
    const json = await response.text()
    if (state.playing) return
    if (force || previous !== json) {
      state.items = JSON.parse(json)
      const folders = new Map(state.items.map(item => [item.folderID, item.folder]))
      const selection = $('#folder').value
      $('#folder').replaceChildren(new Option('All folders', 'all'))
      for (const [id, name] of folders) $('#folder').add(new Option(name, id))
      if (folders.has(selection)) $('#folder').value = selection
      render()
      previous = json
    }
    $('#status').classList.add('online')
    $('#status span').textContent = 'Mac connected'
    $('#status').title = 'Refresh from Mac'
    if (handoff) {
      const transfer = handoff
      handoff = null
      const url = new URL(location.href)
      url.hash = ''
      try { history.replaceState(history.state, '', url.href) } catch {}
      const item = state.items.find(candidate => candidate.id === transfer.id)
      if (item) open(item, transfer)
      else {
        $('#notice').hidden = false
        $('#notice').textContent = 'That file is no longer shared. Choose another from the library.'
      }
    }
  } catch {
    $('#status').classList.remove('online')
    $('#status span').textContent = 'Reconnect'
    $('#status').title = 'Reconnect or scan a new code on the Mac'
    $('#notice').hidden = false
    $('#notice').textContent = 'Connection lost. Check sharing on the Mac and scan the current code.'
    previous = ''
  } finally { busy = false }
}
$('#status').onclick = () => refresh(true)
document.addEventListener('visibilitychange', () => refresh())
setInterval(() => refresh(), 30000)
refresh()
