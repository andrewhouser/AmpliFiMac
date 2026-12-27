# AmpliFiMac

A native macOS app that shows the status of an AmpliFi mesh and the devices on it. It talks straight to the router on the local network, with no cloud account. It can rename a device, pause its internet access and run a speed test; it cannot change any other router setting.

## Build and run

Needs Xcode 27 (Swift 6), macOS 14 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you change `project.yml`.

```sh
xcodegen generate   # only after changing project.yml or adding files
xcodebuild -scheme AmpliFiMac -derivedDataPath build build
open build/Build/Products/Debug/AmpliFiMac.app
```

On first launch, allow Local Network access, then enter the router's admin password (the one set in the AmpliFi app). Debug builds accept `-demo` to show invented data instead of connecting (add `-light` or `-dark` to force an appearance), and `-signin` to open on the sign-in screen.

## Test

```sh
cd AmpliFiKit
swift test
AMPLIFI_HOST=192.168.0.1 swift test --filter LiveTests   # real router; discovery and login challenge only
```

The tests play the router's side of the protocol in memory, using invented names and addresses.

## What it shows

- **Overview:** a map from the internet through the router to each mesh point, with addresses, uptime, device counts and wireless links (point at a unit for its firmware), and download and upload over the last 5 minutes.
- **Traffic:** Wi-Fi download and upload for each unit, and the busiest devices right now or by total data. Click a unit on the Overview map to open it here.
- **Speed Test:** runs the router's own internet speed test and keeps past results on this Mac.
- **Devices:** name, IP, MAC, connection, unit, signal, and data down and up. Search by any of them (a MAC works with or without colons), sort by any column, and double-click or press ⌘C to copy the IP. The icons are guesses from each device's name. Select a device to see its traffic and details in the side panel.
- **Device menu, or right-click a device:** copy its details, rename it, or pause and resume its internet access. Paused devices have an orange pause icon.
- **Router > Show Diagnostics:** the structure of the router's replies with names, addresses and other text removed. Numbers are kept.

## How it works

The app uses the protocol of the AmpliFi phone app: a WebSocket on port 9016, an SRP-6a login, then XChaCha20-Poly1305 encrypted messages. AmpliFi doesn't document it; the details come from [borud/amplifi](https://github.com/borud/amplifi), parts of which are ported here (see `LICENSE-borud-amplifi.txt`).

- The password is stored in the macOS Keychain and never sent. SRP proves both sides know it.
- The router's certificate is self-signed and is not checked. The SRP login authenticates the router instead.
- `ReadCall` and `WriteCall` in `RouterSession.swift` list every call the app can make. `WriteCall` holds only the ones for renaming, pausing and starting a speed test.
- Names are kept in the router's access control device table. A rename sends the device's existing entry back with the new name, then reads it again to check it was stored.

The older web interface (`https://<router>/info.php`) was not used because it sends the password through an unverifiable TLS connection, and the one client found for it lists Alien support as limited.

## Known limits

- Checked only on an AmpliFi Alien mesh with firmware 4.0.8. Other models and versions may answer differently.
- Signal is the router's own 0–100 score for a device, not dBm. The links between units are in dBm.
- Usage is only for Wi-Fi devices, and one of the router's counters stops at 4.29 GB in each direction. The app uses the larger counter when the router sends one, and otherwise shows "≥ 4.29 GB". When the counts reset is unconfirmed.
- Renaming, pausing and resuming were each accepted by a real router, which then reported the new name and paused state. A paused phone lost internet access. A paused printer still reported its cloud connection as up after about 3 minutes, so connections that are already open may last a while.
- Traffic comes from the byte counts of Wi-Fi devices, which the router refreshes about every 5 seconds; the app averages over about 15. It covers no wired devices, includes traffic inside the home, and starts when the app opens.
- The list shows connected devices, not past ones.
- A firmware update could change the protocol without notice.
- If the router rejects the password, the app stops and asks again rather than retrying.
