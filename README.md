# StereoPort

Watch videos and explore photos stored on your Mac from a headset on the same Wi-Fi. StereoPort is a native SwiftUI app with a built-in web player. Choose folders, start sharing, then open the private session link in the headset browser. No account, cloud upload or headset app is required.

![StereoPort web library with a recent video, format filters and photo and video thumbnails](Documentation/library.jpg)

## Build and open

Use macOS 15 or later and a recent Xcode with Swift 6.2 or newer. Development and release builds were tested with Swift 6.4.4 and Xcode 27.3.

```sh
git clone https://github.com/lisenhuang/StereoPort.git
cd StereoPort
./Scripts/build-app.sh
open dist/StereoPort.app
```

This builds an ad hoc signed app for your Mac. You can also open `Package.swift` in Xcode or run `swift run StereoPort` during development. The app has no third-party package dependencies.

## Connect your headset

1. Connect the Mac and headset to the same private network. Allow local network access and incoming connections for StereoPort if macOS asks.
2. Select **Add folder** or drop folders into the window. The app scans subfolders and generates thumbnails. Select a thumbnail to correct its format or swap eyes.
3. For head-tracked, per-eye playback, [enable HTTPS](#immersive-3d-on-apple-vision-pro) first. For regular browsing and previews, you can start with HTTP on a trusted network.
4. Select **Start sharing**. Scan the QR code with a compatible device, or use **Copy link** or the share button to open the full link in Safari on Apple Vision Pro. The QR code expands when you click it.
5. Keep the window open. **Stop sharing** ends the session. Starting again creates a new link.

![The Mac app showing folder counts, a session QR code, sharing controls and detected media formats](Documentation/mac.png)

The sidebar and search field filter what you see on the Mac. **All listed folders are shared**, including their subfolders. Control-click a folder to remove it from the library. Adding or removing a folder stops sharing. Rescan with **⌘R** to pick up file changes. While sharing, a rescan updates the live catalog. The headset refreshes it every 30 seconds while browsing, or when you select the connection indicator.

## Watching in the browser

Search titles and folders, filter by media type or format, and use the heart to save a favorite. The player remembers where you stopped. Favorites and playback positions stay in the browser for that Mac address, port and protocol.

![Flat side-by-side video displayed as one eye, with playback, Pair and Enter VR controls](Documentation/player.jpg)

| Control | What it does |
| --- | --- |
| **View** | Change projection, packing, eye order or half-resolution settings for this viewing session. |
| **Pair** | Preview both eyes side by side in the browser window. There is no head tracking in this mode. |
| **Enter VR** | Start an immersive WebXR session. Each eye receives its corresponding view. Flat media appears on a virtual screen, while VR180 and 360° media surround you. |
| **Drag / Recenter** | Look around a panorama in the browser and reset its direction. Use the scroll wheel to zoom. |
| **Select in VR** | Select once to play or pause, twice to return from video, or once to return from a photo. A controller squeeze recenters the view where supported. |

## Immersive 3D on Apple Vision Pro

Safari on visionOS 2 and later supports [immersive WebXR](https://webkit.org/blog/15443/news-from-wwdc24-webkit-in-safari-18-beta/#webxr). A headset connecting to another device needs a [secure context](https://developer.mozilla.org/en-US/docs/Web/API/WebXR_Device_API/Startup_and_shutdown), WebGL 2 and permission to enter VR. A plain HTTP link on your LAN supports the library, the normal player, panoramic previews and Pair view.

If you already have an HTTPS server identity for the selected **IP address** from an issuer your headset trusts, import its password-protected `.p12` or `.pfx` in **Connection settings**. RSA identities are recommended. For PEM files, use `Scripts/make-identity.sh certificate.pem key.pem output.p12 [chain.pem]`.

### Create a local identity

Use this optional path only on a headset you manage. Trusting a root certificate affects the whole device. StereoPort never installs profiles or changes trust settings for you.

1. Stop sharing, open **Connection settings**, select the Mac’s private address and choose **Create local identity**. Set a strong password and save the encrypted `.p12` on your Mac. **Keep that file and its password private.**
2. Choose **Share public profile** and transfer the generated `.mobileconfig` directly to your headset, for example via AirDrop. This profile contains a single public root certificate. Check that the certificate’s SHA-256 fingerprint matches the one shown on the Mac before trusting it.
3. Install the profile on Vision Pro. Follow [Apple’s certificate trust instructions](https://support.apple.com/en-us/102390) under **Settings › General › About › Certificate Trust Settings**. Only enable the verified StereoPort certificate.
4. Start sharing and open the new HTTPS link. Confirm that Safari accepts it without a certificate warning. Open your media and choose **Enter VR**.

The built-in issuer signs one 90-day server certificate and its private signing key is deleted. After quitting the app, import the saved `.p12` again to enable HTTPS. If the Mac’s address changes or the certificate expires, remove the old profile and create a new identity. Remove the profile when you no longer use it. Other headsets may have different trust requirements.

## Media detection

StereoPort examines Core Media projection and packing tags, [GPano photo metadata](https://developers.google.com/streetview/spherical-metadata), filenames, dimensions and a small sample of the image. It checks for matching left and right or top and bottom views and for the seam of a spherical panorama. Ambiguous files can still be misclassified. The format editor on the Mac saves a correction without modifying the original.

| Example filename | Intended view |
| --- | --- |
| `Harbour_2D.mp4` | Flat, single view |
| `Train_Flat_SBS.mov` | Flat 3D, left and right side by side |
| `Dive_HSBS.mp4` | Flat 3D, each eye squeezed to half width |
| `Dunes_VR180_SBS.jpg` | 180° equirectangular stereo |
| `Island_360_mono.jpg` | 360° equirectangular panorama |
| `Glacier_360_TB.mp4` | 360° stereo, left eye on top |

The scanner recognizes MP4, M4V, MOV, WebM, JPEG, PNG, GIF, HEIC, HEIF, WebP and AVIF. The Mac serves originals with byte-range support for seeking. Actual playback depends on the headset’s codec, resolution and GPU support. WebM previews may be unavailable. Use equirectangular exports for panoramas. Raw dual-fisheye footage needs stitching first. The WebXR renderer uses packed stereo and does not extract both views from MV-HEVC or spatial HEIC. Ordinary 2D files stay 2D.

## Privacy and troubleshooting

- The server listens on the selected private IPv4 address on TCP port 8787. Anyone who can reach the server and has the session link can read the shared originals and their embedded metadata. HTTP is unencrypted. Use a trusted network and keep the link private.
- The catalog contains display titles, folder names, format details and opaque IDs. File paths stay on the Mac. Thumbnails and scan metadata are cached in `~/Library/Caches/com.stereoport.mac/Previews`. Removing a folder does not erase its disk cache.
- If the page cannot connect, check the selected address, macOS firewall, guest-network isolation and whether the Mac is awake. Reopen the full current link, including its random path.
- If you see two pictures in one view, check **View › 3D layout**. If depth looks inverted, enable **Swap eyes**. Change the format on the Mac to keep the correction.

## Verification

```sh
swift test
node --test Tests/Web/*.test.mjs
```

The Swift tests cover detection, scanning, access checks, range streaming, certificate creation and trust. The JavaScript tests use Node.js 22.7 or newer and include a simulated WebXR frame with separate eye viewports.

The screenshots show a local test library using [Unsplash photography](https://unsplash.com/license) and short test clips made from stills. Its loopback QR code has expired. Browser playback and HTTPS were tested on a Mac. Physical headset playback and profile installation on visionOS remain unverified.
