import test from 'node:test'
import assert from 'node:assert/strict'
import { httpsLink, readHandoff } from '../../Sources/StereoPort/Web/handoff.js'

const session = '192.168.25.77/9a345016ca54632da65eef/'
const id = 'ab'.repeat(32)

test('the HTTPS offer retains the Mac and session path, using the default TLS port', () => {
  for (const port of ['', ':80', ':8787']) {
    const url = 'http://192.168.25.77' + port + '/9a345016ca54632da65eef/?next=ignored#ignored'
    assert.equal(httpsLink(url), 'https://' + session)
  }
  assert.equal(httpsLink('http://[fd12::77]:80/folder%20name/'), 'https://[fd12::77]/folder%20name/')
})

test('HTTPS pages never offer a self-link, even if the certificate is untrusted', () => {
  assert.equal(httpsLink('https://' + session, id, 0), null)
  assert.equal(httpsLink('file:///index.html'), null)
})

test('a video handoff transfers the exact position only in the fragment', () => {
  const link = httpsLink('http://' + session, id, 19.875)
  assert.equal(link.split('#')[0], 'https://' + session)
  assert.deepEqual(readHandoff(link), { id, seconds: 19.875 })
  assert.equal(readHandoff(link.replace('https:', 'http:')), null)
})

test('photo and zero-time handoffs override any previous HTTPS resume position', () => {
  assert.deepEqual(readHandoff(httpsLink('http://' + session, id)), { id, seconds: 0 })
  assert.deepEqual(readHandoff(httpsLink('http://' + session, id, 0)), { id, seconds: 0 })
})

test('handoff fields cannot specify a media URL or invalid seek offset', () => {
  const base = 'https://' + session
  for (const hash of ['', '#media=', '#media=../item', '#media=https%3A%2F%2Fexample.com', '#media=' + 'a'.repeat(500)]) {
    assert.equal(readHandoff(base + hash), null)
  }
  for (const at of ['-1', 'NaN', 'Infinity', '1e309', '']) {
    assert.deepEqual(readHandoff(base + '#media=' + id + '&at=' + at), { id, seconds: 0 })
  }
})
