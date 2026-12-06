# Runex

Fitness tracker for iPhone (SwiftUI, iOS 17+). Written 24 Nov 2026. Not yet compiled: expect to fix a few build errors on the first run (see step 5).

## Install without a Mac

### 1. Put the project on GitHub
1. Create a free account at github.com, then a **new repository** called `runex` (private is fine).
2. Click **uploading an existing file**, drag in **everything inside this folder** (including the hidden `.github` folder: on Windows enable "Show hidden files"), commit to `main`.
   The `.github/workflows/build.yml` file must end up in the repo at exactly that path.

### 2. Build
1. Open the repo's **Actions** tab. The "Build Runex IPA" workflow starts by itself (or click **Run workflow**).
2. After 5-10 minutes a green check appears. Open the run and download the artifact **Runex-ipa** (a zip containing `Runex.ipa`). Unzip it.

### 3. Install on the iPhone (Windows)
1. Install **iTunes** and **iCloud** from apple.com (not the Microsoft Store versions), then **Sideloadly** from sideloadly.io.
2. Plug in the iPhone, trust the computer, open Sideloadly, drag in `Runex.ipa`, enter your Apple ID, press Start.
   If it complains the bundle ID is taken, open *Advanced Options* and change it to something unique, e.g. `com.yourname.runex`.
3. On the iPhone: **Settings > Privacy & Security > Developer Mode** on (restarts the phone), then **Settings > General > VPN & Device Management** and trust your Apple ID.
Linux: use Impactor (open source) the same way.

### 4. Every 7 days
A free Apple ID signature lasts 7 days. Re-run Sideloadly with the same `.ipa` (no rebuild needed). Do NOT delete the app, that erases your workouts. Settings > Data > Create backup file now and then.

### 5. If the build fails
Open the failed run, open the **Show compiler errors** step, copy the lines and send them to Claude. Fix, re-upload the changed file, build again.

## Features
Record (GPS, auto-pause, splits, spoken updates, background tracking), chest strap over Bluetooth (also cadence and power sensors), heart rate zones, three-range heart rate sounds, route coloured by pace or heart rate, linked graphs with smoothing sliders (global default per graph type plus per-graph override), progress by week/month/year, goals and streaks, fitness trend (pace at a fixed heart rate), personal records, compare two workouts, gear mileage, custom sports, notes and effort, GPX import/export, backup/restore.

Train tab (gym and calisthenics): log sets by tapping or typing (`pull-up 3x5 +10`), bodyweight and extra weight, timed holds, assisted moves, rest timer, last-time hints, routines, heart rate during the session, progress graphs per exercise (best weight at N reps, estimated 1RM, volume, hold times) and a skill tree with editable progressions.

Left out on the free route: iCloud sync, Apple Health export, Lock Screen live activity.
