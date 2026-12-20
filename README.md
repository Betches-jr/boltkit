# boltkit

A Windows toolkit: install apps, tweak Windows, tune performance, and fix common problems.

## Run

Open PowerShell and paste:

```powershell
iwr -useb https://raw.githubusercontent.com/Betches-jr/boltkit/main/toolkit.ps1 | iex
```

It asks for admin, then opens the window.

## Layout

- The pages are listed in the side menu on the left. The window has its own title bar: the page title on the left; the search box, light/dark button (sun or moon), language button (A), settings (gear) and the minimize, maximize and close buttons on the right. Drag an empty spot at the top to move the window.
- Each page has **one main hold button** at the bottom right. A hold button that can't run yet (nothing selected) is dimmed and shows why when you point at it; pressing it anyway shakes it and shows the reason on the button. A quick click shows "keep holding 2 sec". The page's other buttons (selection, undo, extra actions) are in a toolbar row at the top of the page, under the title.
- The text is a size larger and bolder, so it is easier to read.

## Pages

- **Install**: about 200 apps as tiles with icons, in categories, with search. The categories include **drivers** (NVIDIA, AMD, Intel), **brands** (ASUS, MSI, Gigabyte, HP, Lenovo, Dell, Samsung, Crucial, NZXT) and **peripherals** (Logitech, Razer, Corsair, SteelSeries, HyperX, Elgato, Wacom and more).
  - Every app comes from its maker: winget packages download from the maker's own site or official GitHub repository, some come from the Microsoft Store, and apps with no package (AMD Adrenalin, Ryzen Master, Intel Driver & Support Assistant, Wootility, MSI Afterburner) open the official download page instead (marked **website**).
  - **category** (dropdown in the toolbar) shows one category, and has collapse / expand all groups. **quick picks** (dropdown) selects a ready-made set of apps: basics, gaming, developer, creator or privacy.
  - **Hold to install** (bottom right) installs the selected apps, or updates them if they are already installed.
  - In the toolbar at the top: **hold to uninstall selected** removes the selected apps.
  - In the toolbar at the top: **hold to run** installs the selected apps you don't have and updates the selected apps you have.
  - **Installer** (on the settings page, the gear at the top right): winget or Chocolatey. If you pick Chocolatey and it is not installed, the toolkit offers to install it. Apps that are not on Chocolatey install with winget.
  - **Selected apps: N** (bottom bar) shows only the apps you picked. The toolbar at the top has clear selection and show installed apps (marked **installed**). Click a group name to fold it.
- **Tweaks**: three panels.
  - *Tweaks* and *advanced - caution*: checkboxes that run when you press and hold **hold to run tweaks** for 2 seconds (a blue fill sweeps across; letting go early cancels). **Select recommended** (toolbar at the top) picks the safe ones.
    - Groups: safety, privacy (telemetry, activity history, error reporting, inking and typing data, online speech, wi-fi sense and more), ads and ai (suggestions, search highlights, start badges, copilot, recall, edge debloat), updates, system (fast startup, hibernation, device maker apps, folder type detection, explorer home, temp files).
    - *Advanced - caution* also has: disable ipv6, set about 20 background services to manual, and Intel LMS (vPro, Intel PCs only). Each changed service is saved so undo puts it back.
  - *Preferences*: switches that show your current settings and change them right away (theme, file explorer, taskbar, start, keyboard and mouse, and more).
- **Debloat**: preinstalled apps in groups (Microsoft apps, ecosystem, developer, utilities, sponsored, Bing and web, Xbox and gaming, OneDrive). "Sponsored" covers the third-party apps Windows adds by itself, such as Candy Crush, TikTok and Instagram. Pick a preset (**minimal**, **recommended**, **full**) or tick apps yourself, then hold **hold to remove**. **clear** unticks everything. Apps that are not installed are gray, and the list updates when a task ends. By default the toolkit creates a restore point first (the **restore point** box at the bottom right).
  - **hold to reinstall selected** (toolbar at the top) puts selected apps back from the Microsoft Store (OneDrive comes from winget). Apps Microsoft no longer offers, such as Paint 3D or Cortana, are skipped with a note.
  - **hold to remove all junk** (toolbar at the top) removes every recommended and sponsored app that is installed (the console lists them), and turns off the settings that let Windows install them again. Useful apps (Calculator, Photos, Notepad, Store) stay.
- **Performance**: nothing changes until you hold **hold to apply**. The switches show the current settings.
  - Presets: **best looks**, **balanced**, **performance**, **gaming**.
  - Visual effects: the 17 effects from `SystemPropertiesPerformance.exe`.
  - Display and games: windowed game optimizations, variable refresh rate, fullscreen optimizations, transparency.
  - CPU and power: processor scheduling, power plan, power throttling, USB selective suspend, full CPU speed when plugged in (minimum processor state 100%), CPU core parking, PCI Express power saving, sleep when plugged in. Core parking and PCIe show on desktops only.
  - Gaming: game mode, GPU scheduling, game priority, background recording.
  - Network: network throttling, Nagle (packet bundling) for lower ping in online games.
  - Memory: memory compression (needs a restart).
  - **Caution - less security**: memory integrity (core isolation). Off often gives more FPS but removes a Windows security layer. Needs a restart.
  - Startup and services: startup delay, SysMain, search indexing, print spooler.
  - Storage: last-access timestamps.
  - **Startup apps** (second tab of the right panel): every app that starts when you sign in, from the Run keys, the startup folders and Store apps, with an on/off switch each. It uses the same switch as Task Manager's startup tab, so nothing is deleted. Changes save when you hold **hold to apply**, and undo puts them back.
- **Fixes**:
  - **Windows tools**: open Control Panel, Device Manager, Services, Task Manager, startup apps, Disk Management, Event Viewer and more.
  - **Info and safety**: PC info (CPU, graphics, memory, drives), battery report, restore point.
  - **Repair**: DISM + SFC, disk check, repair winget, rebuild icon cache, reset Microsoft Store, restart Explorer.
  - **Network and updates**: flush DNS, reset network, reset Windows Update.
  - **Clean up** (near the top): Windows disk cleanup (everything safe; your Downloads folder and the files "reset this PC" needs are kept), temp files and recycle bin, update leftovers, downloaded updates, delivery optimization, shader caches (NVIDIA, AMD, Intel, DirectX), crash dumps, browser caches (Chrome, Edge, Brave, Firefox; open browsers are skipped; passwords and history are kept), and **remove old windows** (Windows.old; asks first). Each one says in the console how much space it freed.
  - **Disk**: show what uses space (free space per drive and the usual space hogs; changes nothing), optimize drives (TRIM for SSDs, defrag for hard drives), check disk health, and fix disk errors at restart (asks first).
  - *Windows tools* also has disk cleanup, optimize drives and storage settings.

## This PC

The toolkit detects whether this PC is a desktop or a laptop, the CPU and GPU makers, the PC brand, the SSD brand and connected USB devices. The settings button (the gear at the bottom of the side menu) lets you choose **auto**, **desktop** or **laptop**, and shows what was found. With **only what fits** on, apps for hardware you don't have and settings that don't fit (for example, the power plan on a laptop or the battery report on a desktop) are hidden. Peripheral apps are always shown; the ones for devices plugged in now are marked **connected**.

## Undo

Before the toolkit changes a setting (registry values, services, visual effects, power plan and other system settings), it saves how the setting was, the first time only. The list is kept in `HKLM\SOFTWARE\win-toolkit`, where only admins can write. In the toolbar at the top of the fixes page:
- **Show what changed** lists the saved settings in the console.
- **Hold to undo all changes** puts them back. Press and hold it (mouse, Space or Enter) for 2 seconds: a red fill sweeps across, and the undo runs when it is full. Letting go early, moving off the button or switching windows cancels it.

The toolbars on the tweaks and performance pages have the same hold button (**hold to undo my changes**). It always puts back everything the toolkit changed, from every page. The saved list stays in the registry, so undo still works after you close the toolkit or restart the PC.

Removed apps can't come back this way. Use **hold to reinstall selected** on the debloat page.

## Cancel

The bar at the bottom of the window shows what is running, a progress bar with a step count (for example 3 / 8), and a **cancel** button. Cancel stops the task and the programs it started (winget, DISM, and so on). Steps that already finished stay done.

## Console

The full log is hidden behind the **>_ console** button at the bottom left. A blue dot on the button means there are new lines. **bigger** makes the console fill the window; **hide** closes it. Lines are colored: red = failed, green = done, orange = needs your attention (restart, wait, hold the button), blue = a step or a heading.

Every tweak, switch and performance setting has a small **i** next to its name. Point at it (or the name) to see what it does and when it takes effect.

## Startup

The slow Windows lookups (hardware for **only what fits**, and the installed Store apps for the debloat page) run in the background while the window is built, and the rich tooltips are only built when you first point at them. When the one-line command relaunches the toolkit as admin, it downloads the script without PowerShell's progress bar, which makes that step much faster in Windows PowerShell 5.1.

## Drivers (fixes page)

- **Install missing drivers**: searches Windows Update (Microsoft's official source) for missing and newer drivers and installs them one by one, with progress.
- **Fix problem devices**: lists devices with a problem (the yellow mark in Device Manager) in plain words, rescans and restarts them, then checks again. It leaves devices you turned off alone.
- **Back up drivers**: copies every driver you installed to `driver-backup-<date>` on the desktop. Keep it for after a Windows reset.
- **Restore drivers**: installs drivers back from a backup folder you pick.

## Enterprise page

For Windows Enterprise, Education and LTSC. The tab only shows on these editions.
- **Edition**: shows your edition and activation, and opens the group policy editor.
- **Store and apps**: **install microsoft store** (`wsreset -i`, and removes policies that block it), **install winget** (from github.com/microsoft/winget-cli), and **install basic apps** (Calculator, Photos, Notepad, Terminal, Media Player, Snipping Tool, Camera, Sticky Notes and Paint from the Store, skipping the ones you have). LTSC has none of these.
- **Windows features**: turn on Windows Sandbox, Hyper-V, Linux (WSL) or .NET Framework 3.5.
- **Enterprise policies**: telemetry off completely, and Spotlight and tips off. Only Enterprise, Education and LTSC follow these. Undo puts them back.

## Layout rules

- The row under the page title only selects or filters. Every hold button of a page is in the bottom bar; the main one is on the far right.
- **Your changes** (settings page, the gear): how many settings the toolkit saved, **show** to list them, and **hold to undo all**.
- Each tweak, switch and performance setting has a colored dot that says when it takes effect: green = instant, orange = after explorer restarts, red = after a PC restart or sign-out. The legend is at the top of the tweaks and performance pages.

## Windows 10 and 11

The toolkit reads the Windows build and hides settings the PC's Windows can't do. On Windows 10, for example: classic right-click menu, centered taskbar, widgets button, start recommendations, compact view, snap suggestions, explorer home and gallery, end task, recall and windowed-game optimizations. The settings page (gear) shows the Windows version found. Windows 10 22H2 and every Windows 11 version are supported.

The new Windows 11 start menu (pinned, recent and all apps on one page) ignores **start recommendations** and **more pins in start**, so those two are hidden when it is found. boltkit recognises it by the `Start\Companions` registry key, which only the new start menu creates.

## Customize page

All the switches live on their own page, **customize** (side menu). Each switch shows how the PC is set now and changes it right away; undo puts it back.

- **taskbar**: centered icons, search, task view, widgets, seconds on the clock, never combine, end task on right-click, show desktop button, taskbar on second screens.
- **start menu**: web results in search, recommendations, recent files, more pins.
- **appearance**: dark theme, dark taskbar and start, transparency, accent colors, desktop icons, blur on the sign-in screen.
- **file explorer**: extensions, hidden files, checkboxes on files, open to this PC, compact view, full path, recent files, classic right-click menu, no "- shortcut" on new shortcuts.
- **windows and keyboard**: snapping, snap suggestions, snap layouts, clipboard history, print screen opens the snipping tool, num lock, sticky keys, mouse acceleration, faster menus.
- **system**: hibernate in the power menu, long file paths, developer mode, sudo, Terminal as the default console, detailed sign-in messages.

The tweaks page now has only the checkbox tweaks (run once with the hold button).

## Account (customize page)

- Local account: type a name in the **name** box and press **set** (or Enter). It sets the name Windows shows on the sign-in screen, start and settings. The user folder and the sign-in stay the same; it shows after signing out and back in.
- Microsoft account: the name comes from the Microsoft account, so **change name online** opens that page. The **email on sign-in screen** switch hides the email address on the sign-in and lock screen.
- **change picture** opens Settings > Accounts > Your info.

## Tooltip pictures

- A tooltip can show a picture of what the switch or tweak does: a GIF that flips between "on" and "off" every 1.3 seconds, or a still PNG. The picture goes between the description and the "takes effect" line.
- The file is named after the item: lowercase, spaces and symbols become `-`. For example, **taskbar on second screens** is `taskbar-on-second-screens.gif`. A GIF is used before a PNG with the same name. [tips/names.txt](tips/names.txt) lists all 137 names.
- boltkit looks in a `tips` folder next to the script first. Run with `iwr ... | iex`, it loads `tips/<name>.gif` (or `.png`) from GitHub next to toolkit.ps1. When there is no picture, or no internet, the tooltip stays text only.
- Keep the screenshots about 640 px wide. A tooltip with a picture gets wider to fit it (up to 640 x 240), and its text keeps its usual width.

## Page buttons and search

- Each page has one hold button at the top right. On **install** and **debloat** it is a split button: the small arrow on its right end switches what it does (run / uninstall, or remove / reinstall). On install, **hold to run** installs the apps you don't have and updates the ones you do; the **selected** button at the bottom right says how many of each ("3 selected: install 1 · update 1 · portable 1"). On debloat, the presets tick installed apps: **minimal** (only ads and nags: sponsored apps, tips, get help, feedback hub, Cortana, Solitaire), **recommended** (minimal plus apps most people never use, like Outlook, Teams, Bing news and weather, Clipchamp, Maps) and **full** (everything except Calculator, Camera, Notepad, Paint, Photos, Snipping Tool, Media Player, Quick Assist and Xbox sign-in). Removing junk apps also stops Windows installing them again. When the toolkit opens it checks what is installed in the background, with one `winget list` call (about a second); the buttons stay usable. In uninstall mode, installed apps get an **installed** tag with their version under the name (green **update** and "old -> new" when winget has a newer version; the tags show in uninstall mode), and the others are dimmed and can't be picked. Back on install, the tags hide. Tweaks and performance have a plain **hold to run tweaks** / **hold to apply**.
- The search box (top right) finds things on every page: apps, tweaks, customize switches, performance settings, startup apps, Windows apps and fixes, by name or by what they do. Results open under the box. Click a result (or press Enter for the first one) to go to it; it blinks so you can see it. Esc clears the search.

## Settings

The gear at the top right opens the settings page. Press the gear again to go back.
- **This pc**: what the toolkit found: type, processor, graphics, memory, board, Windows version.
- **Pc type**: auto (what was found), desktop or laptop.
- **What to show**: *only what fits this pc* hides apps and settings for hardware the PC doesn't have. Settings that need a newer Windows are always hidden.
- **Look**: dark (black), light (white) or windows (follows the Windows app theme).
- **Language**: English, Español, Français or Arabic (right to left). Every menu, button, tweak and description is translated.
- **Installer**: winget or Chocolatey.
- **Your changes**: how many settings the toolkit saved, **show** to list them under the card, grouped by the tweak, switch or setting that made them, and **hold to undo all**.
- **About**: the version and the start command, with a copy button.

Pc type, what to show, installer, look and language are saved per user in `HKCU\Software\win-toolkit` and come back the next time the toolkit starts. The look and the language change right away, with no restart: the sun/moon button switches dark and light, the A button picks the language.

## Languages

The translations are in `lang.txt`, which must sit next to `toolkit.ps1` in the repo. The toolkit reads it from the same folder, or downloads it from the same place as the script and keeps a copy in `%TEMP%\boltkit-lang.txt`. Each entry is a block of `en:`, `es:`, `fr:` and `ar:` lines; `{0}` stands for a value filled in at run time. Text with no entry shows in English. If the file can't be loaded, the toolkit runs in English.

## Speed

- Hardware, installed apps, the account and the power settings are read on background threads while the window is built.
- Registry reads go straight through .NET instead of PowerShell cmdlets.
- App icons load after the window shows. Downloaded icons are kept in `%LOCALAPPDATA%\boltkit\icons`, so later starts load them from disk; an app with no icon shows its letter. Delete the folder to download them again.

## Testing

- `TOOLKIT_THEME` (dark, light, windows) and `TOOLKIT_LANG` (en, es, fr, ar) override the saved look and language.
- `TOOLKIT_LANGFILE`: path of a `lang.txt` to use.
- `TOOLKIT_LANGMISS`: with `TOOLKIT_SNAPSHOT`, writes the texts that had no translation to this file.

## Portable versions

Apps with an official portable download have **portable** as a choice in their version list (the arrow next to the name), for example Telegram: installer or portable; VS Code: stable, insiders or portable. The tile then says "telegram portable". The apps: Telegram, VS Code, Process Explorer, Autoruns, KeePassXC, ShareX, Notepad++, OBS Studio, yt-dlp, Flow Launcher, LocalSend, Ditto, Fan Control, Libre Hardware Monitor, Rufus, Ventoy, G-Helper, NVIDIA Profile Inspector, Neovim, DBeaver, HandBrake, MPC-HC, Prism Launcher, Moonlight, Heroic and Vesktop.

**Hold to run** installs the other picked apps as usual and downloads the newest portable version from the official site or the project's GitHub releases into `%USERPROFILE%\Portable\<app>`, and adds a shortcut in Start menu > Portable (not for command-line tools like yt-dlp and Neovim). Nothing is installed. Running it again updates the app and keeps the settings it stores in its folder. VS Code and OBS are set to their own portable mode. To remove a portable app, delete its folder and shortcut.

## Versions

Apps that come in more than one version or channel have a small arrow on their tile. Click it to pick which one **hold to run** installs (apps with a portable version also list **portable**); the tile shows the choice, and the toolkit remembers it next time.
- Python 3.14, 3.13, 3.12, 3.11, 3.10
- Java (Temurin JDK) 25, 21, 17, 11, 8
- Node.js LTS or current, .NET SDK 10, 9 or 8, PowerShell stable or preview
- Visual Studio 2026 Community, or 2022 Community, Professional or Enterprise
- Firefox stable, ESR or Developer Edition; Chrome stable, beta, dev or canary; Brave stable, beta or nightly; Edge stable, beta or dev
- VS Code stable or Insiders, Discord stable, PTB or Canary, Thunderbird stable or ESR, Blender newest, 4.5 LTS or 4.2 LTS

A version other than the default always installs with winget (Chocolatey only has the default ones).