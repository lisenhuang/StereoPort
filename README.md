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

1. Connect the Mac and headset to the same private Wi-Fi. Allow local network access and incoming connections for StereoPort if macOS asks.
2. Select **Add folder** or drop folders into the window. The app scans subfolders and generates thumbnails. Select a thumbnail to correct its format or swap eyes.
3. Select **Start sharing**. StereoPort starts HTTP on port 80 and HTTPS on port 443 together. It uses the Mac’s Wi-Fi IP and creates a temporary certificate automatically unless you have supplied one.
4. Scan the QR code or use **Copy link** to open the full HTTP address on the headset. Keep the random session path after the IP. To use immersive playback, choose **Open HTTPS** and follow the [certificate guidance](#immersive-3d-on-apple-vision-pro). The Mac also offers a direct HTTPS link under **Check HTTPS certificate**.
5. Keep the window open. **Stop sharing** ends the session. Starting again creates a new link.

![The Mac app showing a Wi-Fi session QR code, certificate controls and detected media formats](Documentation/mac.png)

The sidebar and search field filter what you see on the Mac. **All listed folders are shared**, including their subfolders. Control-click a folder to remove it from the library. Adding or removing a folder stops sharing. Rescan with **⌘R** to pick up file changes. While sharing, a rescan updates the live catalog. The headset refreshes it every 30 seconds while browsing, or when you select the connection indicator.

## Watching in the browser

Search titles and folders, filter by media type or format, and use the heart to save a favorite. The player remembers where you stopped. Favorites and playback positions stay in the browser for that Mac address, port and protocol.

![The HTTP player offering to reopen the same video over HTTPS for immersive playback](Documentation/player.jpg)

| Control | What it does |
| --- | --- |
| **View** | Change projection, packing, eye order or half-resolution settings for this viewing session. |
| **Pair** | Preview both eyes side by side in the browser window. There is no head tracking in this mode. |
| **Enter VR** | On HTTP, choose **Open HTTPS** to bring the current file and playback position with you. Tap **Enter VR** on the HTTPS page to request immersive WebXR. Each eye receives its corresponding view. |
| **Drag / Recenter** | Look around a panorama in the browser and reset its direction. Use the scroll wheel to zoom. |
| **Select in VR** | Select once to play or pause, twice to return from video, or once to return from a photo. A controller squeeze recenters the view where supported. |

## Immersive 3D on Apple Vision Pro

Safari on visionOS 2 and later supports [immersive WebXR](https://webkit.org/blog/15443/news-from-wwdc24-webkit-in-safari-18-beta/#webxr). A headset connecting to another device needs a [secure context](https://developer.mozilla.org/en-US/docs/Web/API/WebXR_Device_API/Startup_and_shutdown), WebGL 2 and permission to enter VR. A plain HTTP link on your LAN supports the library, the normal player, panoramic previews and Pair view.

1. Choose **Open HTTPS** in the HTTP library or the player. The HTTPS address uses the same Wi-Fi IP and random session path.
2. If a certificate warning appears, open **Check HTTPS certificate** on your Mac. Compare the IP and the website certificate’s SHA-256 fingerprint. Only if both match, choose **Proceed anyway** if the browser offers it. Some browsers put this under **Advanced**. If you cannot verify the certificate, use a trusted identity instead.
3. Tap **Enter VR** on the HTTPS page. A browser can still block WebXR after a certificate warning. If that happens, use the public profile below or an identity your headset already trusts.

### Optional certificate trust and reuse

The default certificate stays in memory while the app is running on the same Wi-Fi address. To reuse a certificate after quitting, stop sharing and open **Connection settings**. Select **Change certificate** if shown, then **Create local identity**. Set a strong password and save the encrypted `.p12` on the Mac. **Keep that file and password private.** Import it again before sharing on subsequent launches.

If you already have a trusted server identity for this **IP address**, import its password-protected `.p12` or `.pfx` instead. For PEM files, use `Scripts/make-identity.sh certificate.pem key.pem output.p12 [chain.pem]`.

For a certificate created by StereoPort, **Share public profile** is available on the Mac immediately after generation. Only install a root on a headset you manage. Trusting it affects the entire device. StereoPort never installs profiles or changes trust settings automatically.

1. Transfer the public `.mobileconfig` directly to your headset, for example via AirDrop. Verify the **root** fingerprint displayed alongside the share button. It differs from the **website** fingerprint above.
2. Install the verified profile on Vision Pro and follow [Apple’s certificate trust instructions](https://support.apple.com/en-us/102390) under **Settings › General › About › Certificate Trust Settings**.
3. Reopen the HTTPS link and confirm Safari accepts it without a warning. Remove the profile when you no longer need it or change certificates.

The local issuer signs one 90-day server certificate, then the app deletes its private signing key. A new Wi-Fi address or expired certificate requires a new identity.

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

- The app uses TCP ports **80** and **443**. To use these ports without administrator privileges, macOS opens wildcard listeners. StereoPort rejects requests addressed to any IP other than the selected private Wi-Fi IPv4 address. Both ports must be available.
- Anyone who can reach the server and has the session link can read the shared originals and their embedded metadata. HTTP is unencrypted and exposes the session path. Use trusted Wi-Fi, keep the link private and share the HTTPS link directly for sensitive media.
- The catalog contains display titles, folder names, format details and opaque IDs. File paths stay on the Mac. Thumbnails and scan metadata are cached in `~/Library/Caches/com.stereoport.mac/Previews`. Removing a folder does not erase its disk cache.
- If the page cannot connect, check the selected address, macOS firewall, guest-network isolation and whether the Mac is awake. Reopen the full current link, including its random path.
- If you see two pictures in one view, check **View › 3D layout**. If depth looks inverted, enable **Swap eyes**. Change the format on the Mac to keep the correction.

## Verification

```sh
swift test
node --test Tests/Web/*.test.mjs
```

The Swift tests cover detection, scanning, access checks, range streaming, certificate creation and trust. The JavaScript tests use Node.js 22.7 or newer and include a simulated WebXR frame with separate eye viewports.

The screenshots show a local test library using [Unsplash photography](https://unsplash.com/license) and short test clips made from stills. The pictured Wi-Fi session has ended. HTTP, HTTPS, certificate verification and playback handoff were tested on a Mac. Physical headset playback and profile installation on visionOS remain unverified.
