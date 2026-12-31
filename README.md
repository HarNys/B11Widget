# B11 Departures

A macOS desktop widget and Omarchy bar widget showing the next B11 boats from Lysaker brygge to Nesoddtangen, using live data from [Entur](https://developer.entur.org/).

- Countdown to each sailing, with live/scheduled status and delays
- Cancelled sailings are struck through, and the small widget skips them
- Ruter disruption messages appear as a yellow line under the header. Click it to read the full message, and click the message to go back
- If some departures can't be read, an orange symbol appears in the header. Click it to see the error
- If Entur can't be reached, the last departures stay up for an hour, with the same orange symbol
- Small, medium and large sizes on macOS. On Omarchy the next boat is in the bar, and clicking it opens the full list

## Install

Requires macOS 14 or later and Xcode, or [Omarchy](https://omarchy.org) and Rust. With mise, the right Rust version is installed for you.

```bash
git clone https://github.com/HarNys/B11Widget.git
cd B11Widget
bash install.sh
```

On Omarchy the widget appears in the bar. Move it with `omarchy bar move harnys.b11`, and remove it with `omarchy plugin remove harnys.b11`.

On macOS, right-click the desktop → **Edit Widgets…**, search for **B11** and add it.

To update later, `git pull` and run `bash install.sh` again. If the macOS widget still shows the old version, remove it and add it again.

## Notes for Omarchy

- `core/` is a Rust command, `b11`, that fetches the departures and prints what to show as JSON. `omarchy/` only draws it. The macOS widget will move to the same core, and has its own copy of the logic in Swift until then.
- The widget runs `b11` every minute, which asks Entur about every 10 minutes.
- Stop and line are fixed in `core/src/entur.rs`.
- The last departures and an error log are in `~/.cache/b11`.
- Run the tests with `cargo test` in `core/`.

## Notes for macOS

- The app is ad-hoc signed ("Sign to Run Locally"), so no Apple developer account is needed.
- macOS decides when widgets refresh. Departures are fetched about every 10 minutes, and the countdown updates every minute in between.
- Stop and line are fixed in `B11WidgetExtension/Entur.swift` (`stopPlaceId`, `lineId`). Per-widget configuration would need the app signed with a real Apple team, because macOS won't store widget settings for ad-hoc signed apps.
- Errors are logged to `~/Library/Containers/no.nystad.B11Departures.Widget/Data/tmp/B11Widget-errors.log`. The file never grows past 64 KB.
- Run the tests with Cmd+U in Xcode, or `xcodebuild -project B11Widget.xcodeproj -scheme B11Departures -destination platform=macOS test`.
