import { Renderer, eyeAspect, eyeCrop, fit } from './xr.js'
import { certificateHelp, httpsLink } from './handoff.js'

const icons = {
  back: '<path d="m14 5-7 7 7 7"/>',
  view: '<path d="M3 7h4m5 0h9M3 17h9m5 0h4"/><circle cx="9" cy="7" r="2.5"/><circle cx="15" cy="17" r="2.5"/>',
  full: '<path d="M4 9V4h5m6 0h5v5M4 15v5h5m6 0h5v-5"/>',
  shrink: '<path d="M9 4v5H4m16 0h-5V4M4 15h5v5m6 0v-5h5"/>',
  center: '<circle cx="12" cy="12" r="7"/><path d="M12 2v5m0 10v5M2 12h5m10 0h5"/>',
  vr: '<path d="M3 8q0-3 3-3h12q3 0 3 3l1 8q0 3-3 3h-3c-2 0-2-3-4-3s-2 3-4 3H5q-3 0-3-3Z"/><path d="M7 11h1m8 0h1"/>',
  pair: '<rect x="2" y="5" width="8.5" height="14" rx="2"/><rect x="13.5" y="5" width="8.5" height="14" rx="2"/>',
  play: '<path d="M6 4q0-2 2-1l13 8q1.5 1 0 2L8 21q-2 1-2-1Z" fill="currentColor" stroke="none"/>',
  pause: '<path d="M8 5v14m8-14v14" stroke-width="5"/>',
  sound: '<path d="M3 9h4l5-5v16l-5-5H3Zm13-1q4 4 0 8m3-11q6 7 0 14"/>',
  mute: '<path d="M3 9h4l5-5v16l-5-5H3Zm13 0 6 6m0-6-6 6"/>',
  close: '<path d="m6 6 12 12M18 6 6 18"/>'
}

function icon(key) {
  return `<svg width="23" height="23" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true">${icons[key]}</svg>`
}

function button(key, label, text = '') {
  return `<button type="button" data-action="${key}" title="${label}" aria-label="${label}">${icon(key)}${text && `<span>${text}</span>`}</button>`
}

function setAction(element, key, label) {
  element.innerHTML = icon(key)
  element.title = label
  element.setAttribute('aria-label', label)
}

function clock(seconds) {
  const time = Math.floor(Math.max(0, seconds))
  const mmss = [Math.floor(time / 60) % 60, time % 60].map(n => String(n).padStart(2, '0')).join(':')
  return (time >= 3600 ? Math.floor(time / 3600) + ':' : '') + mmss
}

function markup(video) {
  return `
    <div class="sp-stage">
      <div class="sp-frame">${video ? '<video playsinline preload="auto"></video>' : '<img alt="">'} </div>
      <canvas class="sp-gl" hidden></canvas>
      <canvas class="sp-pair" hidden></canvas>
    </div>
    <div class="sp-loading" role="status">Loading…</div>
    <div class="sp-bar sp-top">
      ${button('back', 'Back to library', 'Library')}
      <div class="sp-name"><h2></h2><small></small></div>
      ${button('view', 'View settings', 'View')}
      ${button('full', 'Full screen')}
    </div>
    <section class="sp-settings" aria-label="View settings" hidden>
      <div class="sp-heading"><h3>View settings</h3>${button('close', 'Close settings')}</div>
      <label>Projection
        <select name="projection">
          <option value="flat">Flat screen</option>
          <option value="vr180">VR180</option>
          <option value="vr360">360°</option>
        </select>
      </label>
      <label>3D layout
        <select name="layout">
          <option value="mono">2D</option>
          <option value="sbs">Side by side</option>
          <option value="tb">Top and bottom</option>
        </select>
      </label>
      <label>Swap eyes <input type="checkbox" name="reversed"></label>
      <label>Half resolution <input type="checkbox" name="half"></label>
      <label>Native video controls <input type="checkbox" name="native"></label>
      <button type="button" data-action="reset">Reset to detected format</button>
    </section>
    <section class="sp-help" aria-label="Headset playback" hidden>
      <div class="sp-heading"><h3>Headset playback</h3>${button('close', 'Close help')}</div>
      <p id="sp-vr-help"></p>
      <a class="https-link" aria-describedby="sp-vr-help" hidden>Open HTTPS</a>
      <small>Pair view shows both eyes side by side without head tracking.</small>
      <button type="button" data-action="fallback">${icon('pair')} Use Pair view</button>
    </section>
    <div class="sp-bottom">
      <div class="sp-notice" role="status" hidden></div>
      <div class="sp-bar sp-tools">
        ${video ? `<div class="sp-transport">
          ${button('play', 'Play')}
          <output>00:00</output>
          <input type="range" name="seek" aria-label="Playback position" min="0" max="1" value="0" step="0.1">
          <time>00:00</time>
          ${button('sound', 'Mute')}
        </div>` : ''}
        <div class="sp-views">
          ${button('center', 'Recenter panorama')}
          ${button('pair', 'Pair view', 'Pair')}
          ${button('vr', 'Enter VR', 'Enter VR')}
        </div>
      </div>
    </div>`
}

export function openPlayer(item, { onClose, onProgress, fromHTTP = false } = {}) {
  const video = item.kind === 'video'
  const dialog = document.createElement('dialog')
  dialog.className = 'sp-player'
  dialog.setAttribute('aria-label', item.title)
  // Fullscreen API excludes <dialog> itself. Its content can enter fullscreen.
  const shell = document.createElement('div')
  shell.className = 'sp-shell'
  shell.tabIndex = -1
  shell.autofocus = true
  shell.innerHTML = markup(video)
  dialog.append(shell)
  document.body.append(dialog)
  const $ = selector => dialog.querySelector(selector)
  const action = key => $(`[data-action="${key}"]`)
  const field = key => $(`[name="${key}"]`)
  const stage = $('.sp-stage'), frame = $('.sp-frame'), media = frame.firstElementChild
  const settings = $('.sp-settings'), help = $('.sp-help'), tools = $('.sp-tools')
  const upgrade = $('.https-link')
  const canvas = $('.sp-gl'), pairs = $('.sp-pair'), notice = $('.sp-notice')
  const loading = $('.sp-loading'), seek = field('seek')
  let format = { ...item.format }
  let ready = false, failed = false, closed = false, pair = false, degraded = false
  let yaw = 0, pitch = 0, zoom = 1, aspect = 1, width = 0, height = 0
  let drag, autoHide, messageTimer, animation, frameRequest, renderer, session, entering = false
  let moved = false, waking = false
  let promptVR = fromHTTP
  const panoramic = () => format.projection !== 'flat' && !degraded
  const flatMono = () => format.projection === 'flat' && format.layout === 'mono'
  const nativeControls = () => video && flatMono() && !pair && field('native').checked
  const isPlaying = () => video && !media.paused && !media.ended
  const abort = new AbortController()
  const listen = (node, type, fn) => node.addEventListener(type, fn, { signal: abort.signal })

  $('h2').textContent = item.title
  if (!video) media.alt = item.title
  action('full').hidden = !document.fullscreenEnabled
  action('view').setAttribute('aria-expanded', 'false')
  dialog.showModal()

  function reveal() {
    clearTimeout(autoHide)
    dialog.classList.remove('sp-idle')
    if (!ready || failed || (video && !isPlaying()) || !settings.hidden || !help.hidden) return
    autoHide = setTimeout(() => {
      if (dialog.querySelector('.sp-bar:hover, .sp-bar :focus-visible')) return
      dialog.classList.add('sp-idle')
    }, 4200)
  }

  function message(text, delay = 5000) {
    clearTimeout(messageTimer)
    notice.textContent = text
    notice.hidden = false
    if (delay) messageTimer = setTimeout(() => { notice.hidden = true }, delay)
    reveal()
  }

  function panel(section) {
    help.hidden = section !== help
    settings.hidden = section !== settings
    action('view').setAttribute('aria-expanded', String(!settings.hidden))
    if (section) section.querySelector('button').focus({ preventScroll: true })
    reveal()
  }

  function updateView() {
    const { projection, layout } = format
    for (const name of ['projection', 'layout']) field(name).value = format[name]
    for (const name of ['reversed', 'half']) {
      field(name).checked = format[name]
      field(name).parentElement.hidden = layout === 'mono'
    }
    field('native').parentElement.hidden = !video || !flatMono() || pair
    if (video) {
      media.controls = nativeControls()
      $('.sp-transport').hidden = nativeControls()
    } else {
      media.toggleAttribute('controls', flatMono() && !pair)
    }
    dialog.classList.toggle('sp-native', nativeControls())
    const descriptor = [
      {flat: 'Flat', vr180: 'VR180', vr360: '360°'}[projection],
      {mono: '2D', sbs: '3D SBS', tb: '3D top/bottom'}[layout],
      width && height ? `${width} × ${height}` : ''
    ].filter(Boolean)
    $('small').textContent = descriptor.join('  ·  ')
    action('center').hidden = !panoramic()
    action('pair').setAttribute('aria-pressed', String(pair))
    action('pair').disabled = action('vr').disabled = !ready || failed || entering
    stage.classList.toggle('sp-pan', panoramic())
    if (!ready) return
    aspect = eyeAspect(width, height, format)
    frame.classList.toggle('sp-source', pair || panoramic())
    canvas.hidden = !panoramic()
    pairs.hidden = !pair || panoramic()
    resize()
  }

  function resize() {
    if (!ready || closed || session) return
    const w = stage.clientWidth, h = stage.clientHeight
    if (!w || !h) return
    if (!pair && !panoramic()) {
      const [x, y, cw, ch] = eyeCrop(format, 'left')
      const [left, top, dw, dh] = fit(w, h, aspect)
      Object.assign(frame.style, {left: left + 'px', top: top + 'px', width: dw + 'px', height: dh + 'px'})
      Object.assign(media.style, {
        width: (100 / cw) + '%', height: (100 / ch) + '%',
        left: (-x * 100 / cw) + '%', top: (-y * 100 / ch) + '%'
      })
    } else {
      const target = pair && !panoramic() ? pairs : canvas
      const density = Math.min(devicePixelRatio, 2, 4096 / Math.max(w, h))
      target.width = 2 * Math.round(w * density / 2)
      target.height = Math.round(h * density)
      schedule()
    }
  }

  function schedule() {
    if (!closed && !session && !animation && ready && (pair || panoramic())) animation = requestAnimationFrame(draw)
  }

  function draw() {
    animation = null
    if (closed || session || !ready || failed) return
    if (panoramic()) {
      try {
        renderer ??= new Renderer(canvas, media)
        renderer.inline(format, aspect, pair, [yaw, pitch], zoom)
      } catch (error) {
        console.warn(error)
        degraded = true
        updateView()
        message('This device cannot render the panorama. Showing the unwrapped media.', 0)
      }
    } else if (pair && (!video || media.readyState >= 2)) {
      const ctx = pairs.getContext('2d', {alpha: false})
      const half = pairs.width / 2
      const [x, y, w, h] = fit(half, pairs.height, aspect)
      ctx.clearRect(0, 0, pairs.width, pairs.height)
      for (const eye of ['left', 'right']) {
        const [u, v, cw, ch] = eyeCrop(format, eye)
        ctx.drawImage(media, u * width, v * height, cw * width, ch * height, x + (eye === 'left' ? 0 : half), y, w, h)
      }
    }
    if (isPlaying() && !media.requestVideoFrameCallback) schedule()
  }

  function recenter() {
    yaw = pitch = 0
    zoom = 1
    schedule()
  }

  function togglePair() {
    pair = !pair
    panel()
    updateView()
    if (pair && format.layout === 'mono') message('Both eyes show the same view. Choose a 3D layout in View for stereo files.')
  }

  function xrHelp(text) {
    help.querySelector('p').textContent = text
    panel(help)
  }

  function updateUpgradeLink() {
    upgrade.href = httpsLink(location.href, item.id, video ? media.currentTime : 0)
  }

  async function enterVR() {
    if (entering || session || failed || !ready) return
    if (location.protocol === 'http:') {
      updateUpgradeLink()
      upgrade.hidden = false
      xrHelp('Immersive VR needs HTTPS. ' + certificateHelp)
      return
    }
    if (promptVR) notice.hidden = true
    if (!window.isSecureContext) {
      xrHelp('The browser does not trust this connection for WebXR. Use the trusted profile in StereoPort’s Connection settings on your Mac, then reopen the HTTPS page.')
      return
    }
    if (!navigator.xr || !window.XRWebGLLayer) {
      xrHelp('Use a headset browser with immersive WebXR enabled. If you saw a certificate warning, use the trusted profile in StereoPort’s Connection settings on your Mac.')
      return
    }
    panel()
    const startVideo = promptVR && video && media.paused
    try {
      entering = true
      action('vr').disabled = true
      renderer ??= new Renderer(canvas, media)
      const request = navigator.xr.requestSession('immersive-vr')
      if (startVideo) media.play().catch(() => {}) // Select inside VR if autoplay is restricted.
      const active = await request
      if (closed) return void active.end().catch(() => {})
      session = active
      active.addEventListener('end', () => {
        session = null
        if (closed) return
        updateView()
        reveal()
      }, {once: true})
      await renderer.enter(active, format, aspect, error => {
        console.warn(error)
        active.end().catch(() => {})
        if (!closed) message('VR playback stopped. Check the file format and headset support.')
      })
      promptVR = false
    } catch (error) {
      console.warn(error)
      if (startVideo) media.pause()
      session?.end().catch(() => {})
      if (!closed) xrHelp('Check headset support, WebXR permission and WebGL 2. If you saw a certificate warning, use the trusted profile in StereoPort’s Connection settings on your Mac.')
    } finally {
      entering = false
      action('vr').disabled = !ready || failed
    }
  }

  function report() {
    if (ready && video && Number.isFinite(media.duration)) onProgress?.(media.currentTime, media.duration)
  }

  function close() {
    if (closed) return
    closed = true
    report()
    abort.abort()
    clearTimeout(autoHide)
    clearTimeout(messageTimer)
    cancelAnimationFrame(animation)
    if (frameRequest != null) media.cancelVideoFrameCallback(frameRequest)
    observer.disconnect()
    session?.end().catch(() => {})
    renderer?.dispose()
    if (video) media.pause()
    media.removeAttribute('src')
    if (video) media.load()
    if (document.fullscreenElement === shell) document.exitFullscreen().catch(() => {})
    dialog.close()
    dialog.remove()
    onClose?.()
  }

  function loaded() {
    width = video ? media.videoWidth : media.naturalWidth
    height = video ? media.videoHeight : media.naturalHeight
    if (!width || !height || closed) return
    ready = true
    loading.hidden = true
    updateView()
    reveal()
    if (promptVR) message('Tap Enter VR to start immersive viewing.', 0)
    else if (panoramic()) message('Drag to look around. Use Recenter to reset your view.')
  }

  function togglePlay() {
    if (!video || failed) return
    if (media.paused) media.play().catch(() => { if (!failed && !closed) message('Use Play to start playback.') })
    else media.pause()
  }

  async function fullscreen() {
    if (!document.fullscreenEnabled) return
    try {
      if (document.fullscreenElement === shell) await document.exitFullscreen()
      else await shell.requestFullscreen()
    } catch {
      message('Full screen is unavailable in this window.')
    }
  }

  function elapsed() {
    if (!Number.isFinite(media.duration) || !media.duration) return
    seek.max = media.duration
    seek.value = media.currentTime
    seek.style.setProperty('--played', (100 * media.currentTime / media.duration) + '%')
    $('output').textContent = clock(media.currentTime)
    $('time').textContent = clock(media.duration)
    seek.setAttribute('aria-valuetext', clock(media.currentTime) + ' of ' + clock(media.duration))
    report()
  }

  const observer = new ResizeObserver(resize)
  observer.observe(stage)
  if (location.protocol === 'http:') listen(upgrade, 'click', updateUpgradeLink)
  listen(dialog, 'cancel', event => {
    event.preventDefault()
    if (settings.hidden && help.hidden) close()
    else panel()
  })
  listen(dialog, 'close', close)
  listen(dialog, 'pointermove', reveal)
  listen(dialog, 'focusin', reveal)
  listen(document, 'fullscreenchange', () => {
    const active = document.fullscreenElement === shell
    setAction(action('full'), active ? 'shrink' : 'full', active ? 'Exit full screen' : 'Full screen')
  })
  listen(dialog, 'keydown', event => {
    reveal()
    if (event.target.matches('input, select') || event.altKey || event.metaKey || event.ctrlKey) return
    if (event.key === ' ' && !event.target.matches('button:focus-visible')) togglePlay()
    else if (video && event.key === 'ArrowLeft') media.currentTime = Math.max(0, media.currentTime - 10)
    else if (video && event.key === 'ArrowRight') media.currentTime += 10
    else if (event.key.toLowerCase() === 'f') fullscreen()
    else return
    event.preventDefault()
  })
  listen(settings, 'change', () => {
    format = {
      projection: field('projection').value, layout: field('layout').value,
      reversed: field('reversed').checked, half: field('half').checked
    }
    recenter()
    updateView()
  })
  listen(dialog, 'click', event => {
    switch (event.target.closest('button')?.dataset.action) {
      case 'back': close(); break
      case 'close': panel(); break
      case 'view': panel(settings.hidden ? settings : null); break
      case 'full': fullscreen(); break
      case 'play': togglePlay(); break
      case 'sound': media.muted = !media.muted; break
      case 'center': recenter(); break
      case 'vr': enterVR(); break
      case 'fallback':
        if (pair) { panel(); break }
        togglePair()
        break
      case 'pair': togglePair(); break
      case 'reset':
        format = { ...item.format }
        field('native').checked = false
        recenter()
        updateView()
        break
    }
  })

  listen(stage, 'pointerdown', event => {
    if (!event.isPrimary || event.button !== 0) return
    moved = false
    waking = dialog.classList.contains('sp-idle')
    if (!panoramic()) return
    stage.setPointerCapture(event.pointerId)
    drag = { x: event.clientX, y: event.clientY, yaw, pitch }
  })
  listen(stage, 'pointermove', event => {
    if (!event.isPrimary || !drag || !panoramic()) return
    if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) > 5) moved = true
    const speed = 1.6 / (zoom * stage.clientHeight)
    const limit = format.projection === 'vr180' ? Math.PI / 2 : Infinity
    yaw = Math.max(-limit, Math.min(limit, drag.yaw + (event.clientX - drag.x) * speed))
    pitch = Math.max(-1.55, Math.min(1.55, drag.pitch + (event.clientY - drag.y) * speed))
    schedule()
  })
  listen(stage, 'lostpointercapture', () => { drag = null })
  listen(stage, 'wheel', event => {
    if (!panoramic() || event.ctrlKey) return
    event.preventDefault()
    zoom = Math.min(3, Math.max(.7, zoom * Math.exp(-event.deltaY / 600)))
    schedule()
  })
  listen(stage, 'click', () => {
    if (!settings.hidden || !help.hidden) panel()
    else if (waking || moved || dialog.classList.contains('sp-idle')) reveal()
    else if (ready && !failed && (!video || isPlaying())) dialog.classList.add('sp-idle')
  })

  listen(media, 'error', () => {
    failed = true
    session?.end().catch(() => {})
    loading.hidden = true
    updateView()
    if (video) tools.hidden = true
    message('Unable to open this file. Check that sharing is still on and your browser supports this format.', 0)
  })
  if (video) {
    listen(media, 'loadedmetadata', () => {
      if (item.resume > 0 && item.resume < media.duration) media.currentTime = item.resume
      elapsed()
    })
    listen(media, 'loadeddata', loaded)
    listen(media, 'waiting', () => { loading.hidden = false })
    listen(media, 'canplay', () => { loading.hidden = true })
    listen(media, 'timeupdate', elapsed)
    listen(media, 'seeked', () => {
      if (renderer) renderer.lastFrame = null
      schedule()
    })
    listen(media, 'volumechange', () => setAction(action('sound'), media.muted ? 'mute' : 'sound', media.muted ? 'Unmute' : 'Mute'))
    for (const event of ['play', 'pause', 'ended']) {
      listen(media, event, () => {
        setAction(action('play'), isPlaying() ? 'pause' : 'play', isPlaying() ? 'Pause' : 'Play')
        reveal()
        schedule()
      })
    }
    listen(seek, 'input', () => {
      media.currentTime = Number(seek.value)
      elapsed()
    })
    if (media.requestVideoFrameCallback) {
      const next = () => {
        if (closed) return
        schedule()
        frameRequest = media.requestVideoFrameCallback(next)
      }
      next()
    }
  } else listen(media, 'load', loaded)
  updateView()
  media.src = item.url
  if (video && !fromHTTP) togglePlay()
  return close
}
