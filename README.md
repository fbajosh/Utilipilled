# Utilipilled

Utilipilled is a macOS menu-bar app for small utilities. Its pills quiet alerts during calls, keep your Mac awake, manage the battery display, and customize Command-Tab. You can also measure the screen, process Finder files in batches, save your clipboard to a file, and show system metrics in the menu bar.

## What’s new in 2.5.0

- The [redesigned menu](#use-the-menu) gives each pill its own row, with status badges where useful. Use **Menu backrooms** to hide the pills you don’t use.
- [BatchPlease](#batchplease) renames files, compresses and converts media, and strips metadata.
- [Skibidi Clipboard](#skibidi-clipboard) detects clipboard formats and saves to a default folder, a location you choose, or the topmost Finder window.
- [StatisticsSeven](#statisticsseven) displays system metrics in the menu bar and can cycle through your choices. Weather distinguishes a missing location from unavailable data.
- [ScreenMogged](#screenmogged) measures screen areas and supports per-display calibration with dimensions and diagonal in millimeters and inches.
- [ClaudeMaxxing](#claudemaxxing) supports a configurable weekly reset schedule.

## Install

Requires macOS 13 or later and an Apple silicon Mac. SwitcherRizz is an opt-in preview for macOS 26 and 27.

```sh
brew install --cask fbajosh/tools/utilipilled
open -a Utilipilled
```

You can also download the ZIP, unzip it, and drag `Utilipilled.app` into Applications. [Download the latest release](https://github.com/fbajosh/Utilipilled/releases/latest).

The release isn't notarized by Apple. If macOS blocks it, try opening the app, then look for **Open Anyway** in **System Settings → Privacy & Security**.

## Use the menu

Click the Utilipilled menu-bar icon. The menu lists each pill on its own row, with its status or readout beside the arrow where applicable. Open a pill’s submenu for its controls and settings.

| Pill, in menu order | Work mode label | Main menu readout | Toggle |
| --- | --- | --- | --- |
| [NotificationRot](#notificationrot) | Mute notifications on video | Ready, Active, or Disabled | ⌘N |
| [Screenina Cappuccina](#screenina-cappuccina) | Keep screen awake | Active or Inactive | ⌘C |
| [PowerYeeted](#poweryeeted) | Hide battery info | Battery percentage and charging status when enabled | ⌘B |
| [SwitcherRizz](#switcherrizz-preview) | Organize switcher apps | Number of running apps marked hidden, or Inactive | ⌘S |
| [Skibidi Clipboard](#skibidi-clipboard) | Clipboard length | Character count or file size | |
| [ClaudeMaxxing](#claudemaxxing) | Claude usage target | Percentage of the weekly window elapsed | |
| [BatchPlease](#batchplease) | Batch tools | | |
| [StatisticsSeven](#statisticsseven) | Activity statistics | | |
| [ScreenMogged](#screenmogged) | Screen ruler | | |

Open **Menu backrooms**, above **Launch at login**, to choose which pills appear. All pills are checked by default. Uncheck a pill to hide its row and check it again to bring it back. Utilipilled remembers your selections across launches. Hiding a pill leaves its settings and shortcuts intact.

Use **Launch at login**, **Normie mode**, **About Utilipilled…**, and **Ohio** at the bottom of the menu. Turn on **Normie mode** for plain-language pill names. The toggle then reads **Work mode**, **Menu backrooms** becomes **Menu selection**, and **Ohio** becomes **Quit Utilipilled**. Utilipilled remembers your choice. The shortcuts in the table work while the menu is open, as do ⌘W for the mode toggle and ⌘Q to quit. The quit row shows ⌘Q in both modes.

The default icon switches to its active artwork when NotificationRot is suppressing alerts, Screenina Cappuccina or SwitcherRizz is enabled, or PowerYeeted is hiding a battery item. Hover over the icon or the selected StatisticsSeven display for details.

### NotificationRot

NotificationRot is enabled by default. It mutes **system alert volume** while a camera is active and restores your previous setting about two seconds after the last camera stops. Notification banners and badges stay visible. Call and media volume are unchanged.

- **Disable** restores sounds and turns off automatic quieting.
- **Restore sounds for this session** restores alert volume and pauses quieting until all cameras are idle. If you raise alert volume yourself during a session, Utilipilled keeps your new setting for that session.
- **Status** shows whether the camera is idle or in use and whether alerts are quiet.
- **Scope: all system alerts…** opens macOS Sound settings.

Camera detection depends on the driver, so external and virtual cameras may behave differently. Screen sharing alone doesn't trigger quieting. Apps that play alerts as media can still make sound.

#### About NotificationRot

Finally, you can text people while you're on a meeting without that annoying chime. No longer do your coworkers know that you're talking behind their backs about that ridiculous thing they just said. Your face probably gave it away anyhow, but at least we don't have audio evidence.

And sure, you could just set up a focus mode. But when you accidentally miss a notification because of an overaggressive focus mode and blind trust in Apple's "notification prioritization", this repo will still be up and will still love you. And you will love it, because it only mutes the sounds of system notifications when your camera is detected as on. It doesn't block the pop-up, so you can still read the notification quietly, and it's all automatic.

### Screenina Cappuccina

Choose **Enable** to prevent idle display and system sleep. Use **Duration** to choose **30 min**, **12 hours**, **Until restart**, or **Indefinitely**. **Disable** ends the session.

Quitting releases sleep prevention. Relaunching resumes an unexpired timed session with its original deadline. **Until restart** resumes only during the same Mac boot; **Indefinitely** also resumes when Utilipilled opens after a reboot. Closing the lid, choosing Sleep, low-battery sleep, and screen-lock policies still take precedence.

### PowerYeeted

PowerYeeted frees up space in the macOS menu bar by hiding the battery percentage, battery icon, or both when the battery is at or above a level you choose. It brings them back automatically when the battery drops below that level.

With the default settings, choosing **Enable** hides the percentage at **90% or higher**, leaves the battery icon visible, and brings the percentage back at **89%**. The main **PowerYeeted** row shows the live battery percentage while enabled. The badge shows a bolt while charging or **AC** when plugged in without charging.

Set three independent options under **PowerYeeted**:

| Option | Choices |
| --- | --- |
| Threshold | **100%**, **90%**, or **80%**. Hide at or above that level. |
| State | **When charging** applies the threshold during active charging. **Always** applies it regardless of charging state. |
| Display | **Battery**, **Percentage**, or **Both**. |

PowerYeeted starts disabled, with **90%**, **Always**, and **Percentage** selected. Changing what it hides restores the old target's setting. Disabling or quitting restores your original battery display settings.


On supported Apple silicon Macs running macOS 26.4 or later in the 26 series, or macOS 27, **PowerYeeted → Charge to Full Now** appears when macOS offers a temporary charging override. The saved charge limit stays in place.

### SwitcherRizz (preview)

SwitcherRizz replaces Command-Tab so you can hide or deprioritize apps. It's disabled by default and requires macOS 26 or 27 on Apple silicon. Choose **Enable**, grant Accessibility if prompted, then choose **Enable** again.

Check apps under **SwitcherRizz → Running** or **Not running**. Your choices persist across relaunches and while SwitcherRizz is disabled. The **SwitcherRizz** badge counts checked running apps while the pill is active.

**SwitcherRizz → Hide apps after** controls how long a checked app stays in the main switcher order after you switch away from it. Choose **0 seconds** (default), **10 seconds**, or **30 seconds**. With a delay set, the app stays in the main order while you use it, and each switch away starts a fresh countdown. When the timer expires, its usual hidden or deprioritized behavior resumes the next time you open the switcher.

Use **SwitcherRizz → Show hidden apps** to choose when checked apps appear:

| Setting | What happens |
| --- | --- |
| **Always** | Checked apps appear at the end from the start. Both groups keep their recent-use order. |
| **At end of first cycle** | Reveal checked apps when you finish cycling through the visible apps once. |
| **After start of second cycle** | Wrap back to the first group, then reveal checked apps on the next advance. |
| **At end of second cycle** | Reveal checked apps after two complete cycles. |
| **Never** (default) | Keep checked apps out of the switcher. |

Cycle counts reset when you release Command or cancel. Either direction counts, and reversing partway through a cycle backtracks. If every running app is checked, any mode that reveals them shows them immediately. If interception can't start or stops working, the native shortcut remains available. Some native behaviors are still being tested. [SwitcherRizz validation status](docs/SWITCHER_HIDER_VALIDATION.md).

### Skibidi Clipboard

Open the Utilipilled menu to see the character count of copied text, such as **152 char.** For images and other non-text contents, the row shows a size, such as **52.1 MB**. For copied files, it uses the file size when available.

Open **Skibidi Clipboard** above ClaudeMaxxing. **Quick save to default location** detects the format and saves a timestamped file such as `clipboard_260719140732.txt`. **Quick save to Finder location** saves in Finder’s topmost non-minimized window, including when another app is active or the window is on another display. If there’s no non-minimized Finder window, it saves to the Desktop. Use **Save as…** to change the filename, format, or destination. **Set default location…** changes your preferred folder, and **Open default location** opens it in Finder.

Supported content includes plain text, Markdown, common source code, CSV, TSV, JSON, YAML, XML, HTML, SVG, PNG, RTF, and PDF. An enclosing Markdown fence is removed when saving the contents as source code. The commands preserve the clipboard and use a different name if an automatic save would collide. macOS may ask for clipboard access or Finder Automation permission when you use the relevant command.

### ClaudeMaxxing

ClaudeMaxxing is a weekly clock for pacing Claude usage. It shows the percentage of time elapsed in the usage window, rounded to a whole percent. The default reset is Wednesday at **16:00 UTC**. Choose **Set reset schedule…** to pick a weekday and time in your local time zone. Utilipilled saves the schedule in UTC, so daylight saving changes the displayed local time while the UTC reset stays fixed.

### BatchPlease

Select files or folders in Finder, then choose **BatchPlease → Rename…**. Replace text with literal, wildcard, or regex matching, add a prefix or suffix, or format names with an index, counter, or date. Extensions are preserved by default. In wildcard patterns, `*` captures any text and `?` captures one character. Use `$1`, `$2`, and so on in wildcard or regex replacements.

Review the original and new names before applying. Turn on **Number duplicate names** to add suffixes like ` (1)` and ` (2)` when multiple items would get the same name in one folder. Numbering is off by default. The app blocks remaining conflicts and can undo the last successful batch until it quits.

**Compress…** reduces image, video, or audio file size. Set quality, an optional image or video size limit, a maximum video resolution from **480p** through **2160p**, or an audio bitrate. The H.264/AAC compatibility preset requires FFmpeg.

**Convert…** shows the formats available for the selected media. ImageIO and AVFoundation handle common raster, video, and audio formats. Optional FFmpeg encoders add formats such as WebM, MP3, and FLAC. SVG conversion to PNG or PDF uses librsvg. For PNG, set dimensions and choose 1×, 2×, or 3× scale.

**Strip…** removes selected metadata categories from JPEG, PNG, TIFF, and supported audio and video containers through image copying or stream remuxing. Format-required properties such as image orientation are preserved. Some formats require FFmpeg and ffprobe, and container remuxing may leave metadata embedded inside encoded streams.

The three media commands preview output paths and save copies alongside the originals or in a folder you choose. You can cancel during processing and review completed, failed, and skipped files afterward. macOS may ask for Finder Automation access the first time you use a BatchPlease command.

### StatisticsSeven

Choose **StatisticsSeven** to show Network, Signal strength, Network speed, Disk Activity, Compute, Memory, Device, Temperature, Weather, Air Quality, or Power in Utilipilled’s existing menu bar item. **Default** restores the pill icon. Open **Cycle** to choose participating displays or switch cycling on and off. Turning Cycle off restores your previous standalone display and keeps your rotation list. **Interval** controls how quickly the list rotates. Metrics refresh on their own schedules, independent of rotation.

Each readout puts labels on the left and values on the right. Network and disk rates show one decimal below 10 in the displayed unit and round to whole numbers from 10 up. An em dash indicates a missing value. Hardware availability varies by Mac.

**Signal strength** shows Wi-Fi RSSI and signal-to-noise ratio. **Network speed** shows the negotiated link rate in bits per second and pings the default gateway every five seconds while the display is active.

The **Conditions** section of **Weather** contains Fahrenheit, Celsius, and **Weather location…**. The location picker accepts latitude and longitude or uses Location Services with your permission. With neither option configured, the menu bar reads **WEATHER HAS** over **NO LOCATION**. When the forecast is unavailable and there’s no usable saved reading, it shows **NO DATA** on the second line. Hover over the readout for details. The temperature unit applies to both outdoor and hardware temperatures. Weather checks for updates every 15 minutes, and Air Quality every 30 minutes, while their displays are active. [Weather data by Open-Meteo](https://open-meteo.com/en/docs) and [air quality data by Open-Meteo](https://open-meteo.com/en/docs/air-quality-api).

The read-only hardware reporting paths use the SMC key references and GPU residency channel documented by [macos-smc](https://github.com/sebhildebrandt/macos-smc/blob/main/docs/smc-keys.md).

### ScreenMogged

Choose **ScreenMogged → Measure screen…**, then drag a rectangle on one display. The readout shows coordinates such as `1234, 1024 pt` before you drag and dimensions such as `400 × 300 pt` as you drag. Release the mouse to freeze the measurement. Press **Tab** to change units, **Return** to copy the dimensions, or **Escape** to dismiss. While dragging, hold **Space** to move the rectangle or **Shift** to lock movement to one axis.

Measurements default to logical points. Physical pixels use the display’s native pixel grid, including when macOS uses a scaled resolution. Metric measurements switch between millimeters and centimeters, and imperial measurements use inches. **Display calibration…** shows the display’s physical width, height, and diagonal in millimeters and inches. Use the reported size, enter the diagonal in inches, or match a reference line to an object of known length. Calibration is saved separately for each display. If the reported size is unavailable or unreliable, calibrate the display to use physical units.

Set an optional global shortcut under **Keyboard shortcut…**. ScreenMogged draws an overlay and copies dimension text to the clipboard, with no screenshot files.

## If alert sounds don't return

A separate helper attempts to restore alert volume if the app crashes. If alerts remain silent, reopen Utilipilled and choose **Ohio** (**Quit Utilipilled** in Work mode), or adjust **System Settings → Sound → Alert volume** manually.

You can also quit the app and retry recovery from Terminal:

```sh
/Applications/Utilipilled.app/Contents/MacOS/Utilipilled --recover
```

If both the app and helper are killed, reopening the app retries recovery.

## Privacy and permissions

The app does not capture camera frames, record audio, read Messages data, or collect usage information. SwitcherRizz requests Accessibility only when you explicitly enable it; unrelated keyboard input is not stored or logged. The other pills do not need Accessibility. The app does not request Camera, Microphone, Screen Recording, Full Disk Access, notification or administrator permissions. The optional Weather and Air Quality displays send approximate coordinates to Open-Meteo when enabled. Automatic location optionally uses macOS Location Services.

## Update or uninstall

To upgrade a Homebrew installation:

```sh
brew upgrade --cask fbajosh/tools/utilipilled
```

To uninstall, first disable **Launch at login**, then run:

```sh
brew uninstall --cask fbajosh/tools/utilipilled
```

Homebrew requests a normal quit for upgrades and removal so Utilipilled can restore the settings it manages. Recovery files are preserved. Resolve any reported recovery error before removing those files.

Existing `joshtools` installations migrate through the same Homebrew tap. Replace any old JoshTools Login Item with Utilipilled's login setting.

## Build from source

With full Xcode 26 or later installed and selected as the active developer tools:

```sh
./build.sh
./test.sh
open dist/Utilipilled.app
```

See [DEVELOPMENT.md](DEVELOPMENT.md) for diagnostics and integration tests, and [RELEASING.md](RELEASING.md) for packaging, release signing, and stable signing for local previews.
