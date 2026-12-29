// Run with node --test Tests/Web/*.test.mjs (Node.js 22.7+).
import test from 'node:test'
import assert from 'node:assert/strict'
import { eyeAspect, eyeCrop, fit, Renderer } from '../../Sources/StereoPort/Web/xr.js'

const sbs = {projection: 'flat', layout: 'sbs', reversed: false, half: false}
const tb = {...sbs, layout: 'tb'}

test('packed full and half frames have the intended eye aspect', () => {
  assert.equal(eyeAspect(3840, 1080, sbs), 16 / 9)
  assert.equal(eyeAspect(1920, 2160, tb), 16 / 9)
  assert.equal(eyeAspect(1920, 1080, {...sbs, half: true}), 16 / 9)
  assert.equal(eyeAspect(1920, 1080, {...tb, half: true}), 16 / 9)
  assert.equal(eyeAspect(3024, 4032, {layout: 'mono'}), 3 / 4)
})

test('stereo crops isolate the two eyes, including reversed tracks', () => {
  assert.deepEqual(eyeCrop(sbs, 'left'), [0, 0, .5, 1])
  assert.deepEqual(eyeCrop(sbs, 'right'), [.5, 0, .5, 1])
  assert.deepEqual(eyeCrop(tb, 'left'), [0, 0, 1, .5])
  assert.deepEqual(eyeCrop(tb, 'right'), [0, .5, 1, .5])
  for (const format of [sbs, tb]) {
    assert.deepEqual(eyeCrop({...format, reversed: true}, 'right'), eyeCrop(format, 'left'))
    assert.deepEqual(eyeCrop({...format, reversed: true}, 'left'), eyeCrop(format, 'right'))
  }
  for (const eye of ['left', 'right']) assert.deepEqual(eyeCrop({layout: 'mono'}, eye), [0, 0, 1, 1])
})

test('flat media fits the viewport without distorting portrait or widescreen files', () => {
  assert.deepEqual(fit(1280, 800, 16 / 9), [0, 40, 1280, 720])
  assert.deepEqual(fit(1200, 800, 3 / 4), [300, 0, 600, 800])
})

test('a headset frame uploads once and uses each supplied eye and viewport, even out of order', async t => {
  const calls = []
  const renderer = Object.assign(Object.create(Renderer.prototype), {
    gl: { makeXRCompatible() {}, isProgram: () => true, bindFramebuffer() {}, clear() {} },
    upload: () => calls.push('upload'),
    draw: (_format, _aspect, eye, rect, _angles, _zoom, view) => calls.push([eye, rect, view.projectionMatrix])
  })
  const session = Object.assign(new EventTarget(), {
    updateRenderState() {},
    requestReferenceSpace: async () => new EventTarget(),
    requestAnimationFrame: fn => { session.paint = fn }
  })
  const previous = globalThis.XRWebGLLayer
  t.after(() => {
    if (previous) globalThis.XRWebGLLayer = previous
    else delete globalThis.XRWebGLLayer
  })
  globalThis.XRWebGLLayer = class {
    getViewport(view) { return view.viewport }
  }
  const pose = {
    transform: { matrix: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] },
    views: [
      {eye: 'right', viewport: {x: 1000, y: 4, width: 990, height: 1050}, projectionMatrix: 'R'},
      {eye: 'left', viewport: {x: 0, y: 0, width: 1000, height: 1056}, projectionMatrix: 'L'}
    ]
  }
  await renderer.enter(session, {...sbs, projection: 'vr180'}, 1, assert.fail)
  session.paint(10, {getViewerPose: () => pose})
  assert.deepEqual(calls, ['upload', ['right', [1000, 4, 990, 1050], 'R'], ['left', [0, 0, 1000, 1056], 'L']])
})
