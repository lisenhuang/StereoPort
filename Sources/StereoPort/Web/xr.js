// Source UVs are top-left based. A packed half frame has already been
// squeezed into a frame of the intended display aspect ratio.
export function eyeAspect(width, height, format) {
  const ratio = width / height
  if (format.half) return ratio
  return ratio * ({ mono: 1, sbs: 0.5, tb: 2 }[format.layout])
}

export function eyeCrop(format, eye) {
  const right = (eye === 'right') !== format.reversed
  if (format.layout === 'sbs') return [right ? 0.5 : 0, 0, 0.5, 1]
  if (format.layout === 'tb') return [0, right ? 0.5 : 0, 1, 0.5]
  return [0, 0, 1, 1]
}

export function fit(width, height, aspect) {
  const w = Math.min(width, height * aspect)
  const h = w / aspect
  return [(width - w) / 2, (height - h) / 2, w, h]
}

// Invert each headset eye's (usually asymmetric) projection at the vertices
// of a fullscreen triangle. Panoramas use direction only. Flat media sits on
// a fixed screen in the room, preserving translation and eye separation.
const vertex = `#version 300 es
uniform bool immersive;
uniform mat4 projection, pose;
uniform vec3 anchor;
uniform vec2 angles, span;
out vec2 screen;
out vec3 origin, ray, localRay;
void main() {
  vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
  vec2 ndc = p * 2.0 - 1.0;
  gl_Position = vec4(ndc, 0., 1.);
  screen = vec2(p.x, 1. - p.y);
  vec2 c = cos(angles), s = sin(angles);
  mat3 yaw = mat3(c.x,0.,-s.x, 0.,1.,0., s.x,0.,c.x);
  mat3 pitch = mat3(1.,0.,0., 0.,c.y,s.y, 0.,-s.y,c.y);
  if (immersive) {
    localRay = (inverse(projection) * vec4(ndc, -1., 1.)).xyz;
    origin = yaw * (pose[3].xyz - anchor);
    ray = yaw * mat3(pose) * localRay;
  } else {
    origin = vec3(0.);
    localRay = vec3(ndc * span, -1.);
    ray = yaw * pitch * localRay;
  }
}`

const fragment = `#version 300 es
precision highp float;
uniform sampler2D media, hint;
uniform bool immersive, showHint;
uniform int mode;
uniform vec4 crop;
uniform vec2 size;
in vec2 screen;
in vec3 origin, ray, localRay;
out vec4 color;
const float PI = 3.14159265359;
vec4 projectMedia() {
  vec2 uv = screen;
  vec4 backdrop = vec4(.014, .019, .028, 1.);
  if (mode == 0 && immersive) {
    if (ray.z >= 0. || origin.z <= -2.) return backdrop;
    vec2 hit = origin.xy - ray.xy * ((origin.z + 2.) / ray.z);
    uv = vec2(.5) + hit * vec2(1., -1.) / size;
    if (any(greaterThan(abs(uv - .5), vec2(.5)))) return backdrop;
  } else if (mode != 0) {
    if (mode == 1 && ray.z >= 0.) return backdrop;
    float longitude = atan(ray.x, -ray.z);
    float latitude = asin(clamp(normalize(ray).y, -1., 1.));
    uv = vec2(.5 + longitude / (mode == 1 ? PI : 2. * PI), .5 - latitude / PI);
  }
  vec2 inset = .5 / vec2(textureSize(media, 0));
  vec2 coord = crop.xy + clamp(uv * crop.zw, inset, crop.zw - inset);
  vec4 sampleColor = texture(media, coord);
  return vec4(sampleColor.rgb * sampleColor.a, 1.);
}
void main() {
  color = projectMedia();
  if (showHint) {
    vec2 direction = localRay.xy / -localRay.z;
    vec2 uv = vec2(.5) + (direction + vec2(0., .34)) * vec2(1., -8.);
    if (all(lessThan(abs(uv - .5), vec2(.5)))) {
      vec4 text = texture(hint, uv);
      color = mix(color, vec4(text.rgb, 1.), text.a);
    }
  }
}`

function shader(gl, type, source) {
  const result = gl.createShader(type)
  gl.shaderSource(result, source)
  gl.compileShader(result)
  if (!gl.getShaderParameter(result, gl.COMPILE_STATUS)) {
    const detail = gl.getShaderInfoLog(result)
    gl.deleteShader(result)
    throw new Error(detail)
  }
  return result
}

function texture(gl, slot) {
  const tex = gl.createTexture()
  gl.activeTexture(slot)
  gl.bindTexture(gl.TEXTURE_2D, tex)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
  return tex
}

function controlsHint(video) {
  const canvas = document.createElement('canvas')
  canvas.width = 1024
  canvas.height = 128
  const ctx = canvas.getContext('2d')
  ctx.fillStyle = 'rgba(12,16,24,.84)'
  ctx.beginPath()
  ctx.roundRect(0, 0, 1024, 128, 64)
  ctx.fill()
  ctx.fillStyle = 'white'
  ctx.textAlign = 'center'
  ctx.font = '500 36px system-ui'
  ctx.fillText(video ? 'Select to play or pause  ·  Select twice to return' : 'Select to return to the viewer', 512, 77)
  return canvas
}

export class Renderer {
  constructor(canvas, media) {
    this.canvas = canvas
    this.media = media
    this.video = media.tagName === 'VIDEO'
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false })
    if (!gl) throw new Error('WebGL 2 is unavailable')
    this.gl = gl
    this.setup()
  }

  setup() {
    const gl = this.gl
    this.program = gl.createProgram()
    for (const [type, code] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const stage = shader(gl, type, code)
      gl.attachShader(this.program, stage)
      gl.deleteShader(stage)
    }
    gl.linkProgram(this.program)
    if (!gl.getProgramParameter(this.program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(this.program))
    gl.useProgram(this.program)
    this.u = {}
    for (const key of ['projection', 'pose', 'anchor', 'span', 'angles', 'immersive', 'crop', 'size', 'mode', 'showHint', 'hint', 'media']) {
      this.u[key] = gl.getUniformLocation(this.program, key)
    }
    this.maxSize = gl.getParameter(gl.MAX_TEXTURE_SIZE)
    this.hint = texture(gl, gl.TEXTURE1)
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, controlsHint(this.video))
    gl.uniform1i(this.u.hint, 1)
    this.source = texture(gl, gl.TEXTURE0)
    gl.uniform1i(this.u.media, 0)
    this.lastFrame = null
  }

  upload() {
    const { gl, media } = this
    const number = this.video ? (media.getVideoPlaybackQuality?.().totalVideoFrames || media.currentTime) : 1
    if (this.lastFrame === number || (this.video && media.readyState < 2)) return
    const width = this.video ? media.videoWidth : media.naturalWidth
    const height = this.video ? media.videoHeight : media.naturalHeight
    if (Math.max(width, height) > this.maxSize) throw new Error('Media exceeds the GPU texture limit')
    // Upload once per decoded frame, even when the two eyes render at 90 Hz.
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, media)
    if (this.lastFrame === null && gl.getError() !== gl.NO_ERROR) throw new Error('Texture upload failed')
    this.lastFrame = number
  }

  draw(format, aspect, eye, rect, angles, zoom, view, anchor, showHint = false) {
    const {gl, u} = this
    gl.viewport(...rect.map(Math.round))
    gl.uniform1i(u.immersive, Boolean(view))
    gl.uniform1i(u.showHint, showHint)
    gl.uniform2fv(u.angles, angles)
    gl.uniform4fv(u.crop, eyeCrop(format, eye))
    gl.uniform1i(u.mode, {flat: 0, vr180: 1, vr360: 2}[format.projection])
    if (view) {
      gl.uniformMatrix4fv(u.projection, false, view.projectionMatrix)
      gl.uniformMatrix4fv(u.pose, false, view.transform.matrix)
      gl.uniform3fv(u.anchor, anchor)
      // Fit a 2.8 m by 1.8 m screen at two metres without stretching.
      gl.uniform2f(u.size, Math.min(2.8, 1.8 * aspect), Math.min(1.8, 2.8 / aspect))
    } else {
      const scale = Math.min(.76, 1.35 * rect[3] / rect[2]) / zoom
      gl.uniform2f(u.span, scale * rect[2] / rect[3], scale)
    }
    gl.drawArrays(gl.TRIANGLES, 0, 3)
  }

  inline(format, aspect, pair, angles, zoom) {
    const {gl, canvas} = this
    gl.bindFramebuffer(gl.FRAMEBUFFER, null)
    gl.clear(gl.COLOR_BUFFER_BIT)
    this.upload()
    const w = canvas.width / (pair ? 2 : 1), h = canvas.height
    const rect = format.projection === 'flat' ? fit(w, h, aspect) : [0, 0, w, h]
    this.draw(format, aspect, 'left', rect, angles, zoom)
    if (pair) this.draw(format, aspect, 'right', [rect[0] + w, ...rect.slice(1)], angles, zoom)
  }

  async enter(session, format, aspect, onFailure) {
    const { gl, media } = this
    await gl.makeXRCompatible()
    // A GPU switch during makeXRCompatible can invalidate all GL resources.
    if (!gl.isProgram(this.program)) this.setup()
    const layer = new XRWebGLLayer(session, gl, { alpha: false, depth: false, antialias: false })
    session.updateRenderState({ baseLayer: layer })
    const space = await session.requestReferenceSpace('local')
    let anchor, angles, start, selection = -Infinity
    const recenter = () => { anchor = null }
    space.addEventListener('reset', recenter)
    session.addEventListener('squeeze', recenter)
    session.addEventListener('select', () => {
      const now = performance.now()
      if (!this.video || now - selection < 420) {
        session.end().catch(() => {})
        return
      }
      selection = now
      if (media.paused) media.play().catch(onFailure)
      else media.pause()
    })
    const paint = (time, frame) => {
      try {
        const pose = frame.getViewerPose(space)
        if (pose) {
          if (!anchor) {
            const m = pose.transform.matrix
            anchor = [m[12], m[13], m[14]]
            angles = [-Math.atan2(m[8], m[10]), 0]
            start = time
          }
          gl.bindFramebuffer(gl.FRAMEBUFFER, layer.framebuffer)
          gl.clear(gl.COLOR_BUFFER_BIT)
          this.upload()
          const showHint = time - start < 4500 || (this.video && media.paused)
          for (const view of pose.views) {
            const vp = layer.getViewport(view)
            this.draw(format, aspect, view.eye, [vp.x, vp.y, vp.width, vp.height], angles, 1, view, anchor, showHint)
          }
        }
        session.requestAnimationFrame(paint)
      } catch (error) {
        onFailure(error)
      }
    }
    session.requestAnimationFrame(paint)
  }

  dispose() {
    this.gl.deleteTexture(this.source)
    this.gl.deleteTexture(this.hint)
    this.gl.deleteProgram(this.program)
    this.gl.getExtension('WEBGL_lose_context')?.loseContext()
  }
}
