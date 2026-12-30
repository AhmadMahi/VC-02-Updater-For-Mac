<img src="docs/icon.png" width="128" alt="VC02 Updater icon">

# VC02 Updater

A small Mac app that updates firmware on VC02 voice boards (Unisound Hummingbird-M) over a
USB serial adapter. It does the same job as the Windows tool `UniOneUpdateTool.exe`.

| Ready | Press BOOT, then RESET |
| ----- | ---------------------- |
| ![Ready](docs/ready.png) | ![Waiting for the board](docs/waiting.png) |
| **Writing** | **Complete** |
| ![Writing firmware](docs/writing.png) | ![Update complete](docs/complete.png) |

*Images are design previews. The app may look slightly different on your Mac.*

## Build

Requires macOS 13 or later and Apple's command line tools (`xcode-select --install`).

    bash build.sh

This creates `VC02Updater.dmg` and opens it. Drag the app onto Applications.
Run the same command again to rebuild after any change.

To work on the code, open `Package.swift` in Xcode.

## Wiring

| Board | USB serial adapter |
| ----- | ------------------ |
| B7    | RXD                |
| B6    | TXD                |
| GND   | GND                |

## Update a board

1. Connect the board and open the app.
2. Choose or drop in the firmware file ending in `_update.bin`.
3. Select the serial port and click **Update**.
4. Press the **BOOT** button, then the **RESET** button. Writing starts automatically.
5. Keep the board connected until the app shows **Update complete**.

The board must already run firmware that supports serial updates. A new board needs the
full image written once with the debugger or production tool.

## Troubleshooting

- **No adapter found:** install the Mac driver for your adapter's chip.
- **Stays on "Waiting for the board":** press RESET again, or switch the board's power off
  and on. If it still waits, swap RXD and TXD.
- **An update failed midway:** run it again. The board's bootloader is not overwritten.
- **"Full factory image" message:** choose the file ending in `_update.bin`.

## How it works

The link runs at 921600 baud, 8N1. The app repeats `2` until the board replies `CCC`, then
sends the file as XMODEM-1K blocks with CRC-16. The board listens for only about 50 ms
after a reset, so the app starts sending before you press the buttons.

| Folder | Contents |
| ------ | -------- |
| `Sources/VC02Updater` | The app window |
| `Sources/UpdaterCore` | Serial port, file checks and transfer protocol |
| `Sources/SelfTest`    | Tests against a simulated board |
| `Resources`           | App icon |

Run the tests with:

    swift run SelfTest path/to/uni_app_release_update.bin
