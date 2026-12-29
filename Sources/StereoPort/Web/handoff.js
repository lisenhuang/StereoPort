// HTTP and HTTPS have separate storage. Transfer just a catalog ID and time
// in the fragment, which never becomes part of an HTTP request.
export const certificateHelp = 'If you see a certificate warning, compare the IP address and certificate fingerprint with StereoPort on your Mac. Choose “Proceed anyway” only if it’s offered and both match. If WebXR stays blocked, use the trusted profile in Connection settings on your Mac.'

export function httpsLink(href, id, seconds = 0) {
  const url = new URL(href)
  if (url.protocol !== 'http:') return null
  url.protocol = 'https:'
  url.port = ''
  url.username = url.password = url.search = url.hash = ''
  if (id) {
    const at = Number.isFinite(seconds) && seconds > 0 ? seconds : 0
    url.hash = new URLSearchParams({ media: id, at: String(at) }).toString()
  }
  return url.href
}

export function readHandoff(href) {
  const url = new URL(href)
  if (url.protocol !== 'https:' || url.hash.length > 256) return null
  const fields = new URLSearchParams(url.hash.slice(1))
  const id = fields.get('media')
  if (!id || !/^[a-zA-Z0-9_-]{1,128}$/.test(id)) return null
  const time = Number(fields.get('at'))
  return { id, seconds: Number.isFinite(time) && time > 0 ? time : 0 }
}
