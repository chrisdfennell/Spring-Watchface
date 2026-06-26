# Changelog

All notable changes to Bloom are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project aims to
follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.2] - 2026-06-26

### Fixed
- **Garbled date on non-Latin locales (e.g. Chinese on Venu 4)**: the date line now builds the weekday and month from their numeric values and our own English abbreviations, instead of the device's localized `day_of_week`/`month` strings. The custom Exocet label font is Latin-only, so localized CJK names had no glyphs and rendered as garbled boxes.

## [1.0.1] - 2026-06-16

A performance and reliability release. No change to the visual design.

### Fixed
- **Freezing / stalled rendering**: rebuilt the render path to stay inside Garmin's per-frame execution and power budget, the most common cause of a watch face appearing to "freeze." `onPartialUpdate()` now repaints only the central time/date band (clipped) when the minute changes on AMOLED always-on, instead of clearing and re-rendering the whole screen.
- **MIP / Solar black band**: gated the clipped partial-update path to AMOLED burn-in always-on. MIP panels (whose sleep frame is the full colour scene) keep the original full redraw, so no black rectangle is painted across the middle.
- **Infinite-loop hardening**: `normDeg` / `normHour` now use a bounded modulo with a non-finite guard, so a NaN/Infinity out of the sun trig can never spin a `while` loop forever.
- **Cloud drift wrap**: drifting clouds now use a positive modulo so a position that goes negative wraps back on-screen instead of disappearing.
- **Bee seconds marker** is now gated on `mIsSleep` (not `mLowPower`), so it hides cleanly in low power on every device class instead of sitting frozen mid-orbit on MIP.

### Changed
- **Adaptive render quality**: `onUpdate()` measures its own render time and nudges a quality level (0–3) with hysteresis; text outline passes, grove trunk segments, drifting petals, and sun rays scale with it, so the scene keeps animating and only sheds detail on hardware that can't keep up.
- **AMOLED sky gradient** is rendered once into a buffered bitmap and blitted, repainting only when its colours change (allocated once to avoid graphics-pool churn).
- **Per-frame work cached/throttled**: device settings, clock, activity info, and the heart-rate read are gathered once per redraw; the sunrise/sunset solve is throttled to once per 60s while waiting for a location fix; the weather lookup is skipped in always-on.
- **Fewer heap allocations**: the star field, sky colour tables, and fallback keyframe hours are hoisted to constants, and the hill polygon buffer is reused instead of being reallocated every frame.

## [1.0.0] - 2026-06-15

### Added
- **Initial release of the Bloom watch face** — a fresh, pastel spring-meadow face, fully procedural and scaled to every Connect IQ 4.0+ round panel.
- **Living Sky Procedural Backdrop**: Smooth color gradient shifting through pastel dawn, soft midday blue, rose/marigold sunset, and a starry lavender night based on the current hour.
- **Real Sunrise/Sunset**: The sun, day/night swap, stars, and sky gradient track the actual sunrise/sunset computed from the watch's last-known location and today's date (NOAA almanac formula, cached per day), with a fixed spring-schedule fallback when no location fix is available.
- **Arcing Sun & Moon**: Day/night orbital progression of a bright spring sun (with rotating rays and bloom) and a pale crescent moon along the true day arc.
- **Drifting Clouds & Rolling Hills**: Soft white wind-drifting clouds and layered, gently rolling green hills.
- **Blossoming Grove**: A small grove of trees with green canopies speckled with pink-and-white blossoms rustles in the breeze above a wildflower meadow.
- **Drifting Petals**: Blossom petals spill out of each tree's canopy and flutter to the meadow — petals only ever fall from the trees.
- **Wandering Critters**: Every so often a single visitor crosses the screen — a rabbit hops, songbirds fly, and a butterfly flits by day; a hedgehog snuffles, a fox slinks, an owl glides, and a bat flutters by night. Never more than one at a time, with a **Show Critters** setting to turn them off.
- **Bee Seconds**: A black-outlined bumblebee orbits the outer perimeter as the seconds indicator, drawn last so it stays legible over the time, date, and complications.
- **Configurable Complications**: The bottom-left and bottom-right complications are each chosen in the app settings — Heart Rate, Body Battery, Device Battery, Steps, Calories, or Off — and the watch draws a matching icon (heart, bolt, battery, boot, flame). Each option shows an emoji in the Garmin Connect picker. Defaults: bottom-left = Heart Rate, bottom-right = Device Battery. A meadow-green steps bar with a live count sits below.
- **Heart Rate complication**: Live BPM from the optical HR sensor, cached and sampled at most once every ~10 seconds to stay within the watch-face power budget.
- **Broad device support**: Bloom targets every Connect IQ 4.0+ round watch that supports watch faces — Forerunner (incl. **965 / 970**), fenix 7/8 (incl. Solar) & fenix E, epix 2 / Pro, enduro 3, Venu 2/3 (& Venu 4), Vivoactive 5/6, Instinct 3 / E / Crossover, and the Approach (golf), Descent (dive), D2 (aviation), and MARQ specialty watches. Edge bike computers, handheld GPS units, and square/rectangular panels (Venu Sq 2, Venu X1) are excluded.
- **Per-resolution bitmap fonts for all panel sizes**: `tools/gen_fonts.py` bakes a correctly-sized font set for each distinct round resolution (454, 416, 390, 360, 280, 260, 240, 218, 176, 166), and `monkey.jungle` maps every product to its set.
- **High-Contrast Text Outlines**: Dynamic black text outlining on all elements (clock, date, steps, weather, and complication values) for legibility against moving backdrops.
- **Dimmed Low-Power Render Path**: Burn-in-safe always-on mode for AMOLED screens with per-minute coordinate shifting.
- **Custom Fonts**: *Arial Rounded MT Bold* clock font and *Segoe UI Light* labeling/date fonts.
