# AmpliFiMac

A native macOS app that shows the status of an AmpliFi mesh and the devices on it. It talks straight to the router on the local network, with no cloud account. It only reads: it cannot change any router setting.

## Build and run

Needs Xcode 27 (Swift 6), macOS 14 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you change `project.yml`.

```sh
xcodegen generate   # only after changing project.yml or adding files
xcodebuild -scheme AmpliFiMac -derivedDataPath build build
open build/Build/Products/Debug/AmpliFiMac.app
```

On first launch, allow Local Network access, then enter the router's admin password (the one set in the AmpliFi app). Debug builds accept `-demo` to show invented data instead of connecting.

## Test

```sh
cd AmpliFiKit
swift test
AMPLIFI_HOST=192.168.0.1 swift test --filter LiveTests   # real router; discovery and login challenge only
```

The tests play the router's side of the protocol in memory, using invented names and addresses.

## What it shows

- **Overview:** internet status, download and upload over the last 5 minutes, and each router and mesh point with its address, uptime, firmware and wireless link.
- **Devices:** name, IP, MAC, connection, unit, signal and usage. Search by any of them (a MAC works with or without colons), sort by any column, and double-click or press ⌘C to copy the IP.
- **Router > Export Diagnostics…:** the structure of the router's replies with names, addresses and other text removed. Numbers are kept.

## How it works

The app uses the protocol of the AmpliFi phone app: a WebSocket on port 9016, an SRP-6a login, then XChaCha20-Poly1305 encrypted messages. AmpliFi doesn't document it; the details come from [borud/amplifi](https://github.com/borud/amplifi), parts of which are ported here (see `LICENSE-borud-amplifi.txt`).

- The password is stored in the macOS Keychain and never sent. SRP proves both sides know it.
- The router's certificate is self-signed and is not checked. The SRP login authenticates the router instead.
- `ReadCall` in `RouterSession.swift` lists every call the app can make. A setter cannot be sent without adding it there.

The older web interface (`https://<router>/info.php`) was not used because it sends the password through an unverifiable TLS connection, and the one client found for it lists Alien support as limited.

## Known limits

- Checked on an AmpliFi Alien mesh with firmware 4.0.8: discovery, the connection and the login challenge. **Signing in and all data after it have not been checked on a real router yet.**
- The scale of the signal value is unconfirmed. Negative values are shown as dBm, others as a bare number.
- Usage is only for Wi-Fi devices, as counted by the unit they are connected to. When it resets is unconfirmed.
- The list shows connected devices, not past ones.
- A firmware update could change the protocol without notice.
- If the router rejects the password, the app stops and asks again rather than retrying.
